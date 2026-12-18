import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/user_error.dart';
import '../../core/temps.dart';
import '../../data/providers.dart';
import '../../data/repos.dart';
import '../../services/operations_service.dart';
import '../../theme/tokens.dart';
import '../../theme/typography.dart';
import '../../widgets/refus.dart';

// L'arrivée d'un client qui a réservé.
//
// Jusqu'en décembre 2026, elle ne se faisait que depuis l'onglet
// Réservations. Toucher la chambre réservée dans le plan créait un séjour
// neuf, sans lien avec la réservation : nom ressaisi, réservation restée
// « attendue ». Une seule logique désormais, pour les deux écrans.

/// Installe le client de [resa] dans toutes ses chambres et renvoie l'id
/// du séjour ouvert.
///
/// L'arrivée D'ABORD : si le serveur la refuse (une chambre prise sur un
/// autre poste), [OperationRefusee] est levée et rien d'autre ne change —
/// ni visite comptée, ni réservation marquée.
Future<int> installerReservation({
  required RoomsRepo chambres,
  required ClientsRepo clients,
  required ReservationsRepo reservations,
  required ReservationWithRooms resa,
}) async {
  final r = resa.reservation;
  final numeros = resa.rooms.map((x) => x.roomNumber).toList();
  await chambres.exigerLibres(numeros);
  final sejour = numeros.length > 1
      ? await chambres.groupCheckIn(
          numbers: numeros,
          guest: r.guestFullName,
          checkout: r.checkoutDate,
          note: r.note,
          payerId: r.payerId,
        )
      : await chambres.checkIn(
          numeros.single,
          r.guestFullName,
          r.checkoutDate,
          note: r.note,
          payerId: r.payerId,
        );
  // Fidélité : une visite par chambre, comme l'arrivée groupée.
  final client = await clients.findOrCreate(
      fullName: r.guestFullName, phone: r.guestPhone);
  for (var i = 0; i < numeros.length; i++) {
    await clients.recordVisit(client.id);
  }
  await reservations.markCheckedIn(r.id, stayId: sejour);
  return sejour;
}

/// Installer un client qui a réservé : un rappel de sa réservation et un
/// seul bouton. Ouvert en touchant sa chambre dans le plan.
void showArriveeReservation(
    BuildContext ctx, WidgetRef ref, ReservationWithRooms resa) {
  final r = resa.reservation;
  final numeros = resa.rooms.map((x) => x.roomNumber).join(', ');
  final nuits = resa.nights();
  final jour = DateFormat('EEEE d MMMM', 'fr_FR');
  // Verrouillé pendant l'envoi : un double clic installait deux fois.
  bool busy = false;

  showDialog(
    context: ctx,
    builder: (_) => StatefulBuilder(builder: (context, setSt) {
      Future<void> installer() async {
        if (busy) return;
        setSt(() => busy = true);
        try {
          await installerReservation(
            chambres: ref.read(roomsRepoProvider),
            clients: ref.read(clientsRepoProvider),
            reservations: ref.read(reservationsRepoProvider),
            resa: resa,
          );
        } on OperationRefusee catch (e) {
          if (context.mounted) signalerRefus(context, e);
          setSt(() => busy = false);
          return;
        } catch (e, st) {
          signalerErreur(e, st, 'arrivée réservée ${r.guestFullName}');
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                backgroundColor: BsColors.danger,
                content: Text("L'arrivée n'a pas pu être enregistrée : $e",
                    style: BsType.body(13,
                        w: FontWeight.w600, color: Colors.white))));
          }
          setSt(() => busy = false);
          return;
        }
        if (context.mounted) Navigator.of(context).pop();
      }

      Widget ligne(IconData icone, String texte) => Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              Icon(icone, size: 16, color: BsColors.slate),
              const SizedBox(width: 8),
              Expanded(child: Text(texte, style: BsType.body(14))),
            ]),
          );

      return Dialog(
        backgroundColor: BsColors.paper,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BsRadius.md)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                    'ARRIVÉE RÉSERVÉE · CHAMBRE${resa.rooms.length > 1 ? 'S' : ''} $numeros',
                    style: BsType.eyebrow(color: BsColors.sky)),
                const SizedBox(height: 8),
                Text(r.guestFullName,
                    style: BsType.display(22, w: FontWeight.w700)),
                const SizedBox(height: 12),
                if (r.guestPhone != null && r.guestPhone!.isNotEmpty)
                  ligne(Icons.phone_outlined, r.guestPhone!),
                ligne(
                    Icons.calendar_today,
                    'Départ ${jour.format(aLubumbashi(r.checkoutDate))} · '
                    '$nuits nuit${nuits > 1 ? 's' : ''}'),
                if (r.payerId != null)
                  ligne(Icons.business_outlined,
                      'Pris en charge par une société'),
                if (r.note != null && r.note!.isNotEmpty)
                  ligne(Icons.sticky_note_2_outlined, r.note!),
                const SizedBox(height: 16),
                SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    key: const Key('resa-installer'),
                    onPressed: busy ? null : installer,
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.login, size: 18),
                    label: Text(
                        busy
                            ? 'Enregistrement…'
                            : 'Installer · $nuits nuit${nuits > 1 ? 's' : ''}',
                        style: BsType.body(15,
                            w: FontWeight.w700, color: Colors.white)),
                  ),
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Annuler'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }),
  );
}
