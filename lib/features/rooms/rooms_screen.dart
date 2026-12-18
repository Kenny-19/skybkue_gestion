import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../widgets/refus.dart';
import '../../services/operations_service.dart';

import '../../core/user_error.dart';
import '../../widgets/bs_widgets.dart';
import '../../core/auth.dart';
import '../../core/temps.dart';
import '../../data/database.dart';
import '../../data/providers.dart';
import '../../data/schema.dart';
import 'today_board.dart';
import '../../shell/app_shell.dart';
import '../../theme/tokens.dart';
import 'arrivee_reservation.dart';
import 'checkin_dialogs.dart';
import 'checkout_flow.dart';
import 'hotel_supply_dialog.dart';
import 'room_card.dart';
import 'room_edit_dialog.dart';
import 'sejour_actions_dialogs.dart';
import 'today_band.dart';

/// Catégorie sélectionnée dans le bandeau du jour. `null` = tout voir.
///
/// Un provider plutôt qu'un état de widget : la sélection survit à un
/// rafraîchissement du flux des chambres, qui arrive à chaque check-in.
final _taskFilterProvider = StateProvider.autoDispose<RoomTask?>((ref) => null);

class RoomsScreen extends ConsumerWidget {
  const RoomsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(roomsStreamProvider);
    final perms = ref.watch(permsProvider);

    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, st) =>
          BsErrorView(error: handleError(e, st, context: 'rooms_screen')),
      data: (rooms) {
        final counts = {
          for (final s in DbRoomStatus.values)
            s: rooms.where((r) => r.status == s).length,
        };

        // Les réservations alimentent les arrivées du jour. On ne bloque
        // JAMAIS le plan des chambres dessus : si le flux n'est pas
        // encore arrivé, la journée s'affiche sans les arrivées plutôt
        // que de laisser la réception devant un écran vide.
        final board = TodayBoard.from(
          rooms: rooms,
          reservations:
              ref.watch(upcomingReservationsProvider).valueOrNull ?? const [],
          now: DateTime.now(),
        );
        // Les chambres libres À L'INSTANT du toucher, hors réservations du
        // jour. Relues ici et non prises dans `rooms` : une tuile inchangée
        // est gardée en cache, avec la liste du moment où elle a été faite.
        // Même raison pour la journée : une réservation modifiée (une
        // chambre de plus, d'autres dates) sans changer de nom laisse la
        // tuile identique, donc gardée — avec l'ancienne réservation.
        List<Room> chambresMaintenant() =>
            ref.read(roomsStreamProvider).valueOrNull ?? rooms;
        TodayBoard journeeMaintenant() => TodayBoard.from(
              rooms: chambresMaintenant(),
              reservations:
                  ref.read(upcomingReservationsProvider).valueOrNull ??
                      const [],
              now: DateTime.now(),
            );
        List<Room> libresMaintenant({String? sauf}) {
          final jour = journeeMaintenant();
          return [
            for (final r in chambresMaintenant())
              if (r.status == DbRoomStatus.libre &&
                  r.number != sauf &&
                  jour.arriveePour(r.number) == null)
                r,
          ];
        }
        final selected = ref.watch(_taskFilterProvider);
        final visible = selected == null
            ? rooms
            : rooms
                .where((r) => board.roomNumbersFor(selected).contains(r.number))
                .toList();

        // Un seul défilement en slivers : la grille ne construit que les
        // cartes à l'écran. Avant, `GridView(shrinkWrap: true)` dans un
        // `SingleChildScrollView` les construisait toutes, à chaque
        // mise à jour des chambres.
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: PageHeader(
                eyebrow: 'Chambres',
                title: "Plan d'occupation",
                subtitle:
                    '${counts[DbRoomStatus.occupee]} occupées · ${counts[DbRoomStatus.libre]} libres · ${counts[DbRoomStatus.nettoyage]} en nettoyage',
                // Aucun bouton en tête : tout part des tuiles (l'arrivée
                // groupée est dans l'arrivée, « + Ajouter une chambre »).
                // Les actions rares (ravitaillement, nouvelle chambre)
                // sont dans ⋯.
                actions: [
                  if (perms.canRooms || perms.canEditRooms) ...[
                    PopupMenuButton<String>(
                      key: const Key('chambres-plus'),
                      tooltip: "Plus d'actions",
                      icon: Icon(Icons.more_horiz, color: BsColors.slate),
                      onSelected: (v) {
                        if (v == 'ravitaillement') {
                          showHotelSupplyRequest(context, ref);
                        } else if (v == 'nouvelle') {
                          showRoomDialog(context, ref, existing: null);
                        }
                      },
                      itemBuilder: (_) => [
                        if (perms.canRooms)
                          const PopupMenuItem(
                              value: 'ravitaillement',
                              child: Row(children: [
                                Icon(Icons.forward_to_inbox, size: 16),
                                SizedBox(width: 8),
                                Flexible(
                                    child: Text('Demander un ravitaillement')),
                              ])),
                        if (perms.canEditRooms)
                          const PopupMenuItem(
                              value: 'nouvelle',
                              child: Row(children: [
                                Icon(Icons.add, size: 16),
                                SizedBox(width: 8),
                                Flexible(child: Text('Nouvelle chambre')),
                              ])),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    BsSpace.xl, 0, BsSpace.xl, BsSpace.md),
                child: TodayBand(
                  board: board,
                  selected: selected,
                  onSelect: (t) =>
                      ref.read(_taskFilterProvider.notifier).state = t,
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: BsSpace.md)),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: BsSpace.xl),
              sliver: _GrilleChambres(
                chambres: visible,
                canManage: perms.canEditRooms,
                attendus: {
                  for (final r in board.arrivees)
                    for (final c in r.rooms)
                      c.roomNumber: r.reservation.guestFullName,
                },
                carte: (room) => RoomCard(
                  room: room,
                  canManage: perms.canEditRooms,
                  attendu:
                      board.arriveePour(room.number)?.reservation.guestFullName,
                  // Un client attendu sur cette chambre : on l'installe, sans
                  // rien ressaisir. Sinon, l'arrivée simple.
                  onCheckIn: () {
                    final resa =
                        journeeMaintenant().arriveePour(room.number);
                    if (resa != null) {
                      showArriveeReservation(context, ref, resa);
                    } else {
                      showCheckIn(context, ref, room,
                          autresLibres: libresMaintenant(sauf: room.number));
                    }
                  },
                  onProlonger: perms.canRooms
                      ? () => showProlonger(context, ref, room)
                      : null,
                  onChanger: perms.canRooms
                      ? () => showChangerChambre(
                          context, ref, room, libresMaintenant())
                      : null,
                  onCheckOut: () =>
                      confirmCheckOutWithInvoice(context, ref, room),
                  onSetStatus: (s) async {
                    try {
                      await ref
                          .read(roomsRepoProvider)
                          .setStatus(room.number, s);
                    } on OperationRefusee catch (e) {
                      if (context.mounted) signalerRefus(context, e);
                    }
                  },
                  onEdit: () => showRoomDialog(context, ref, existing: room),
                  onDelete: () => confirmDeleteRoom(context, ref, room),
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: BsSpace.xxl)),
          ],
        );
      },
    );
  }
}

/// La grille des chambres.
///
/// Chaque carte n'est reconstruite QUE si sa chambre a changé. Le flux des
/// chambres renvoie toute la liste à chaque check-in, check-out ou
/// changement de statut : sans ce cache, les vingt cartes se
/// redessinaient pour une seule chambre modifiée. Une carte dont la
/// chambre est identique (même numéro, même client, même statut…) est
/// rendue telle quelle, et Flutter n'y touche pas.
class _GrilleChambres extends StatefulWidget {
  final List<Room> chambres;
  final bool canManage;
  final Widget Function(Room) carte;

  /// Chambre → client attendu aujourd'hui. Fait partie de la clé du
  /// cache : une réservation qui arrive change la tuile sans que la
  /// chambre, elle, ait bougé.
  final Map<String, String> attendus;

  const _GrilleChambres({
    required this.chambres,
    required this.canManage,
    required this.carte,
    this.attendus = const {},
  });

  @override
  State<_GrilleChambres> createState() => _GrilleChambresState();
}

class _GrilleChambresState extends State<_GrilleChambres> {
  final _cartes = <String, (Room, bool, DateTime, String?, Widget)>{};

  Widget _carte(Room room, DateTime jour) {
    final deja = _cartes[room.number];
    // Le jour fait partie de la clé : une carte dit « en retard » ou
    // « départ aujourd'hui » selon la date. Passé minuit, elle doit être
    // refaite même si sa chambre n'a pas bougé.
    if (deja != null &&
        deja.$1 == room &&
        deja.$2 == widget.canManage &&
        deja.$3 == jour &&
        deja.$4 == widget.attendus[room.number]) {
      return deja.$5;
    }
    final carte = KeyedSubtree(
      key: ValueKey(room.number),
      child: widget.carte(room),
    );
    _cartes[room.number] =
        (room, widget.canManage, jour, widget.attendus[room.number], carte);
    return carte;
  }

  @override
  void didUpdateWidget(_GrilleChambres old) {
    super.didUpdateWidget(old);
    // Une chambre supprimée ne garde pas sa carte en mémoire.
    final numeros = {for (final r in widget.chambres) r.number};
    _cartes.removeWhere((n, _) => !numeros.contains(n));
  }

  @override
  Widget build(BuildContext context) {
    final jour = debutDeJourneeLubumbashi(DateTime.now());
    return SliverLayoutBuilder(builder: (context, c) {
      // Tuiles compactes de hauteur fixe : tout l'hôtel à l'écran (29
      // chambres en 1366 × 768, contre 8 avec les anciennes cartes).
      return SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 200,
          mainAxisExtent: 112,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
        ),
        itemCount: widget.chambres.length,
        itemBuilder: (_, i) => _carte(widget.chambres[i], jour),
      );
    });
  }
}
