
import 'package:blue_sky/core/session_serveur.dart';
import 'package:blue_sky/data/database.dart';
import 'package:blue_sky/data/repos.dart';
import 'package:blue_sky/data/schema.dart';
import 'package:blue_sky/features/rooms/arrivee_reservation.dart';
import 'package:blue_sky/services/connexion_service.dart';
import 'package:blue_sky/services/operations_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

// L'arrivée d'un client qui a réservé : une seule logique, pour le plan
// des chambres et pour l'onglet Réservations.

/// Serveur simulé : réservations acceptées, chambres occupées refusées.
class ServeurHotel {
  final occupees = <String>{};
  final recues = <String>[];

  Future<Map<String, dynamic>> appel(
      String type, Map<String, dynamic> p, String opId, String session) async {
    recues.add(type);
    if (type != 'chambres:arrivee') return {'status': 'ok'};
    final numeros = [
      for (final c in (p['chambres'] as List).cast<Map>())
        c['number'] as String
    ];
    for (final n in numeros) {
      if (occupees.contains(n)) {
        return {'status': 'refuse', 'motif': 'CHAMBRE_OCCUPEE', 'chambre': n};
      }
    }
    occupees.addAll(numeros);
    return {'status': 'ok'};
  }
}

void main() {
  late AppDatabase db;
  late ServeurHotel serveur;
  late OperationsService ops;

  setUp(() async {
    db = newTestDb();
    serveur = ServeurHotel();
    final cx = ConnexionService(db: db, envoyer: (_) async {});
    ops = OperationsService(db, appel: serveur.appel, connexion: cx);
    for (final n in ['04', '05']) {
      await db.into(db.rooms).insert(RoomsCompanion.insert(
          number: n,
          type: 'Standard',
          pricePerNightCents: 230000,
          status: DbRoomStatus.libre));
    }
    await SessionServeur.ouvrir(db, 'recep', 'jeton');
  });
  tearDown(() async {
    SessionServeur.quitter();
    await db.close();
  });

  Future<ReservationWithRooms> reserver(List<String> chambres) async {
    final repo = ReservationsRepo(db, operations: ops);
    final id = await repo.create(
      rooms: [
        for (final n in chambres) (number: n, pricePerNightCents: 230000)
      ],
      guestFullName: 'KABILA',
      guestPhone: '0990000000',
      checkinDate: DateTime.now(),
      checkoutDate: DateTime.now().add(const Duration(days: 3)),
    );
    return (await repo.byId(id))!;
  }

  Future<int> installer(ReservationWithRooms resa) => installerReservation(
        chambres: RoomsRepo(db, operations: ops),
        clients: ClientsRepo(db),
        reservations: ReservationsRepo(db, operations: ops),
        resa: resa,
      );

  Future<Room> chambre(String n) =>
      (db.select(db.rooms)..where((r) => r.number.equals(n))).getSingle();
  Future<Reservation> relire(int id) =>
      (db.select(db.reservations)..where((r) => r.id.equals(id))).getSingle();

  test('installe une réservation d\'une chambre', () async {
    final resa = await reserver(['04']);
    final sejour = await installer(resa);
    final c = await chambre('04');
    expect(c.status, DbRoomStatus.occupee);
    expect(c.currentGuest, 'KABILA');
    expect(c.checkoutDate, resa.reservation.checkoutDate);
    final r = await relire(resa.reservation.id);
    expect(r.status, DbReservationStatus.checkedIn);
    expect(r.stayId, sejour);
  });

  test('installe une réservation de deux chambres, en groupe', () async {
    final resa = await reserver(['04', '05']);
    await installer(resa);
    final a = await chambre('04');
    final b = await chambre('05');
    expect(b.status, DbRoomStatus.occupee);
    expect(a.stayGroup, isNotNull);
    expect(a.stayGroup, b.stayGroup);
  });

  test('chambre occupée sur ce poste (hors ligne) : refusé, rien écrasé',
      () async {
    final resa = await reserver(['04', '05']);
    await (db.update(db.rooms)..where((r) => r.number.equals('05'))).write(
        const RoomsCompanion(
            status: Value(DbRoomStatus.occupee),
            currentGuest: Value('ILUNGA')));
    await expectLater(
        installer(resa),
        throwsA(isA<OperationRefusee>()
            .having((e) => e.chambre, 'chambre', '05')
            .having((e) => e.occupant, 'occupant', 'ILUNGA')));
    expect((await chambre('05')).currentGuest, 'ILUNGA');
    expect((await chambre('04')).status, DbRoomStatus.libre);
    expect(serveur.recues, isNot(contains('chambres:arrivee')));
  });

  test('refus du serveur : rien n\'est installé', () async {
    final resa = await reserver(['04', '05']);
    serveur.occupees.add('05');
    await expectLater(installer(resa), throwsA(isA<OperationRefusee>()));
    expect((await chambre('04')).status, DbRoomStatus.libre);
    expect((await relire(resa.reservation.id)).status,
        isNot(DbReservationStatus.checkedIn));
    expect(await db.select(db.clients).get(), isEmpty,
        reason: 'pas de visite comptée pour une arrivée refusée');
  });
}
