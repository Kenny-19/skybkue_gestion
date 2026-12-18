import '../../data/repos.dart';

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
  final client =
      await clients.findOrCreate(fullName: r.guestFullName, phone: r.guestPhone);
  for (var i = 0; i < numeros.length; i++) {
    await clients.recordVisit(client.id);
  }
  await reservations.markCheckedIn(r.id, stayId: sejour);
  return sejour;
}
