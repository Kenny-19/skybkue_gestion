import 'dart:async';

import 'package:blue_sky/core/session_serveur.dart';
import 'package:blue_sky/data/database.dart';
import 'package:blue_sky/data/repos.dart';
import 'package:blue_sky/data/schema.dart';
import 'package:blue_sky/services/connexion_service.dart';
import 'package:blue_sky/services/operations_service.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

// Prolonger un séjour, changer de chambre (décembre 2026) : deux
// opérations validées par le serveur, comme l'arrivée et le départ.

/// Serveur simulé : occupation des chambres, comme le vrai.
class _Serveur {
  final occupees = <String, String>{}; // chambre → heure d'arrivée
  final occupants = <String, String>{};
  final recues = <String>[];
  var coupe = false;
  var ancien = false;

  Future<Map<String, dynamic>> appel(
      String type, Map<String, dynamic> p, String opId, String session) async {
    if (coupe) throw TimeoutException('coupure');
    if (ancien && (type == 'chambres:prolonger' || type == 'chambres:changer')) {
      throw Exception('PostgrestException(message: OPERATION_INCONNUE)');
    }
    recues.add(type);
    final c = (p['chambres'] as List).cast<Map>().single;
    final n = c['number'] as String;
    switch (type) {
      case 'chambres:arrivee':
        if (occupees.containsKey(n)) {
          return {'status': 'refuse', 'motif': 'CHAMBRE_OCCUPEE', 'chambre': n};
        }
        occupees[n] = c['checkin_at'] as String;
        occupants[n] = c['current_guest'] as String;
      case 'chambres:prolonger':
        if (occupees[n] != c['checkin_at']) {
          return {'status': 'refuse', 'motif': 'PAS_OCCUPEE', 'chambre': n};
        }
      case 'chambres:changer':
        final vers = c['vers'] as String;
        if (occupees[n] != c['checkin_at']) {
          return {'status': 'refuse', 'motif': 'PAS_OCCUPEE', 'chambre': n};
        }
        if (occupees.containsKey(vers)) {
          return {
            'status': 'refuse',
            'motif': 'CHAMBRE_PAS_LIBRE',
            'chambre': vers,
            'occupant': occupants[vers],
          };
        }
        occupees[vers] = occupees.remove(n)!;
        occupants[vers] = occupants.remove(n)!;
    }
    return {'status': 'ok'};
  }
}

void main() {
  late AppDatabase db;
  late _Serveur serveur;
  late ConnexionService cx;
  late RoomsRepo chambres;

  setUp(() async {
    db = newTestDb();
    serveur = _Serveur();
    cx = ConnexionService(db: db, envoyer: (_) async {});
    chambres = RoomsRepo(db,
        operations: OperationsService(db, appel: serveur.appel, connexion: cx));
    await db.into(db.rooms).insert(RoomsCompanion.insert(
        number: '15',
        type: 'Standard',
        pricePerNightCents: 230000,
        status: DbRoomStatus.libre));
    await db.into(db.rooms).insert(RoomsCompanion.insert(
        number: '16',
        type: 'Suite',
        pricePerNightCents: 460000,
        status: DbRoomStatus.libre));
    await SessionServeur.ouvrir(db, 'recep', 'jeton');
  });
  tearDown(() async {
    SessionServeur.quitter();
    await db.close();
  });

  Future<Room> chambre(String n) =>
      (db.select(db.rooms)..where((r) => r.number.equals(n))).getSingle();
  final depart = DateTime(2026, 12, 20, 12);
  final plusTard = DateTime(2026, 12, 23, 12);

  test('prolonger met à jour la chambre et le séjour', () async {
    final sejour = await chambres.checkIn('15', 'MUFUNGWA', depart);
    await chambres.prolonger('15', plusTard);
    expect((await chambre('15')).checkoutDate, plusTard);
    final s = await (db.select(db.stays)..where((x) => x.id.equals(sejour)))
        .getSingle();
    expect(s.checkoutAt, plusTard);
    expect(serveur.recues.last, 'chambres:prolonger');
  });

  test('changer de chambre déplace le client et garde le séjour', () async {
    final sejour = await chambres.checkIn('15', 'MUFUNGWA', depart);
    final avant = await chambre('15');
    await chambres.changerDeChambre('15', '16');
    final c16 = await chambre('16');
    final c15 = await chambre('15');
    expect(serveur.recues.last, 'chambres:changer');
    expect(c16.status, DbRoomStatus.occupee);
    expect(c16.currentGuest, 'MUFUNGWA');
    expect(c16.checkinAt, avant.checkinAt);
    expect(c16.checkoutDate, depart);
    expect(c16.currentStayId, sejour);
    expect(c15.status, DbRoomStatus.nettoyage);
    expect(c15.currentGuest, isNull);
    expect(c15.currentStayId, isNull);
    final lignes = await (db.select(db.stayRooms)
          ..where((r) => r.stayId.equals(sejour)))
        .get();
    expect(lignes.single.roomNumber, '16');
    expect(lignes.single.roomType, 'Suite');
  });

  test('changer vers une chambre prise est refusé, rien ne bouge', () async {
    await chambres.checkIn('15', 'MUFUNGWA', depart);
    serveur.occupees['16'] = 'autre';
    serveur.occupants['16'] = 'ILUNGA';
    await expectLater(
        chambres.changerDeChambre('15', '16'),
        throwsA(isA<OperationRefusee>()
            .having((e) => e.motif, 'motif', 'CHAMBRE_PAS_LIBRE')
            .having((e) => e.message, 'message', contains("n'est plus libre"))));
    expect((await chambre('15')).currentGuest, 'MUFUNGWA');
    expect((await chambre('16')).status, DbRoomStatus.libre);
  });

  test('hors ligne, vers une chambre occupée ici : refusé sur le poste',
      () async {
    await chambres.checkIn('15', 'MUFUNGWA', depart);
    await chambres.checkIn('16', 'ILUNGA', depart);
    serveur.coupe = true;
    await expectLater(
        chambres.changerDeChambre('15', '16'),
        throwsA(isA<OperationRefusee>()
            .having((e) => e.motif, 'motif', 'CHAMBRE_PAS_LIBRE')));
    expect((await chambre('16')).currentGuest, 'ILUNGA');
    expect((await chambre('15')).currentGuest, 'MUFUNGWA');
  });

  test('les consommations mises sur la note suivent le client', () async {
    final sejour = await chambres.checkIn('15', 'MUFUNGWA', depart);
    await db.into(db.sales).insert(SalesCompanion.insert(
          soldAt: DateTime.now(),
          payment: DbPayment.values.first,
          onCredit: const Value(true),
          roomNumber: const Value('15'),
          stayId: Value(sejour),
        ));
    await chambres.changerDeChambre('15', '16');
    final dues = await SalesRepo(db).unpaidForStay(
        sejourId: sejour,
        roomNumbers: ['16'],
        since: (await chambre('16')).checkinAt!);
    expect(dues, hasLength(1));
  });

  test('les consommations d\'un autre poste (sans séjour) suivent aussi',
      () async {
    final sejour = await chambres.checkIn('15', 'MUFUNGWA', depart);
    final arrivee = (await chambre('15')).checkinAt!;
    Future<int> vente(DateTime quand, {bool reglee = false}) =>
        db.into(db.sales).insert(SalesCompanion.insert(
              soldAt: quand,
              payment: DbPayment.values.first,
              onCredit: const Value(true),
              settledAt: Value(reglee ? quand : null),
              roomNumber: const Value('15'),
            ));
    // Bar, autre poste : sur la note de la 15, sans lien au séjour.
    final bar = await vente(arrivee.add(const Duration(hours: 1)));
    // Déjà réglée, et une dette d'un client d'avant : elles restent.
    final reglee =
        await vente(arrivee.add(const Duration(hours: 2)), reglee: true);
    final avant = await vente(arrivee.subtract(const Duration(days: 3)));
    await chambres.changerDeChambre('15', '16');
    final dues = await SalesRepo(db).unpaidForStay(
        sejourId: sejour, roomNumbers: ['16'], since: arrivee);
    expect(dues.map((v) => v.sale.id), [bar]);
    Future<String?> chambreDe(int id) async =>
        (await (db.select(db.sales)..where((s) => s.id.equals(id)))
                .getSingle())
            .roomNumber;
    expect(await chambreDe(reglee), '15');
    expect(await chambreDe(avant), '15');
  });

  test('serveur pas à jour : fait sur le poste, sans erreur', () async {
    await chambres.checkIn('15', 'MUFUNGWA', depart);
    serveur.ancien = true;
    await chambres.prolonger('15', plusTard);
    expect((await chambre('15')).checkoutDate, plusTard);
    await chambres.changerDeChambre('15', '16');
    expect((await chambre('16')).currentGuest, 'MUFUNGWA');
    expect(await db.select(db.operations).get(), isEmpty);
  });

  test('hors ligne puis rejeu : les deux chambres sortent de l\'attente',
      () async {
    await chambres.checkIn('15', 'MUFUNGWA', depart);
    serveur.coupe = true;
    await chambres.prolonger('15', plusTard);
    await chambres.changerDeChambre('15', '16');
    expect((await chambre('16')).pendingSince, isNotNull);
    expect((await chambre('15')).pendingSince, isNotNull);
    serveur.coupe = false;
    await cx.signalerEnLigne();
    await OperationsService(db, appel: serveur.appel, connexion: cx).rejouer();
    expect(serveur.recues,
        ['chambres:arrivee', 'chambres:prolonger', 'chambres:changer']);
    expect((await chambre('15')).pendingSince, isNull);
    expect((await chambre('16')).pendingSince, isNull);
  });

  test('hors ligne puis serveur pas à jour : la file ne reste pas bloquée',
      () async {
    serveur.coupe = true;
    await chambres.checkIn('15', 'MUFUNGWA', depart);
    await chambres.prolonger('15', plusTard);
    await chambres.checkIn('16', 'ILUNGA', depart);
    serveur
      ..coupe = false
      ..ancien = true;
    await cx.signalerEnLigne();
    await OperationsService(db, appel: serveur.appel, connexion: cx).rejouer();
    expect(serveur.recues, ['chambres:arrivee', 'chambres:arrivee'],
        reason: "l'arrivée derrière la prolongation part quand même");
    final restantes = await (db.select(db.operations)
          ..where((o) => o.envoyeeLe.isNull()))
        .get();
    expect(restantes, isEmpty);
    expect((await chambre('15')).pendingSince, isNull);
  });
}
