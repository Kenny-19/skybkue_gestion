# Hôtel fluide Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Toute la gestion de l'hôtel depuis le plan des chambres : arrivée d'une réservation en un toucher, une seule fenêtre d'arrivée, prolonger et changer de chambre.

**Architecture:** Deux nouvelles opérations serveur (`prolonger`, `changer`) dans `bs_chambres_operer`, appelées par `RoomsRepo` via `OperationsService.executer`, comme l'arrivée et le départ. L'arrivée d'une réservation est mise en commun dans une fonction de repo-niveau utilisée par le plan et par l'onglet Réservations. L'interface reste dans `lib/features/rooms/`.

**Tech Stack:** Flutter 3.47 desktop, Drift, Riverpod, Supabase (PL/pgSQL).

**Spec:** `docs/superpowers/specs/2026-12-18-hotel-fluide-design.md`

## Global Constraints

- Tout texte d'interface en français, ton de l'app (« Arrivée », « Départ », « Prolonger », « Changer de chambre »).
- En ligne d'abord : aucune modification de chambre hors `OperationsService.executer`.
- Serveur pas à jour (`OPERATION_INCONNUE`, ou fonction absente) : l'opération est faite sur le poste (`Passage.ancienServeur`), jamais une erreur.
- Une opération refusée montre le motif en clair (`signalerRefus`), rien n'est changé sur le poste.
- Boutons verrouillés pendant l'enregistrement (double clic = une seule opération).
- Commits en français, sans accents dans le titre (style du dépôt), terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. Réservation sur 2 chambres dont une occupée : refus serveur, aucune chambre installée, réservation toujours « attendue ». → test Task 2.
2. Changer vers une chambre qui vient d'être prise sur un autre poste : refus `CHAMBRE_PAS_LIBRE`, le client reste dans sa chambre. → test Task 1.
3. Prolonger hors ligne puis retour réseau : l'opération est rejouée, la chambre sort de « en attente ». → test Task 1.
4. Consommations mises sur la note avant un changement de chambre : toujours sur la facture de départ (liées au séjour). → test Task 1.
5. Toucher deux fois « Installer » : une seule arrivée. → test Task 3.

---

### Task 1: Prolonger et changer de chambre (serveur + repo)

**Files:**
- Create: `sql/2026_12_prolonger_changer_chambre.sql`
- Modify: `lib/services/operations_service.dart` (routage `chambres:prolonger` / `chambres:changer` vers `bs_chambres_operer` ; `_estFonctionAbsente` vrai aussi si le message contient `OPERATION_INCONNUE` ; `chambresDe` inclut aussi `vers` ; `decrireRefus` : `CHAMBRE_PAS_LIBRE` → « La chambre X n'est plus libre (prise sur un autre poste). », `PAS_OCCUPEE` → « La chambre X n'est plus occupée par ce client. »)
- Modify: `lib/data/repos.dart` (`RoomsRepo`)
- Test: `test/prolonger_changer_chambre_test.dart`

**Interfaces:**
- Produces: `Future<void> RoomsRepo.prolonger(String number, DateTime nouveauDepart)` ; `Future<void> RoomsRepo.changerDeChambre(String depuis, String vers)`. Les deux lèvent `OperationRefusee`.
- Payload prolonger : `{'chambres': [{'number', 'checkin_at', 'checkout_date'}]}`. Payload changer : `{'chambres': [{'number': depuis, 'checkin_at', 'vers': vers}]}` ; `executer(chambres: [depuis, vers])`.

SQL (`create or replace` de toute la fonction, recopiée de `sql/2026_11_en_ligne_d_abord.sql` puis étendue) :
- `p_type in ('arrivee','depart','statut','prolonger','changer')`.
- Verrou : `numeros` inclut aussi les `x->>'vers'` non nuls.
- prolonger : chambre `status = 1` et même `checkin_at`, sinon refus `PAS_OCCUPEE` ; applique `checkout_date`.
- changer : source comme prolonger ; cible inconnue → `CHAMBRE_INCONNUE`, cible `status <> 0` → `CHAMBRE_PAS_LIBRE` (avec `chambre` = cible, `occupant`) ; applique : copie `current_guest, checkout_date, checkin_note, checkin_at, stay_group, payer_id, payer_uid, negotiated_price_cents`, cible `status = 1`, source `status = 2` et champs vidés comme un départ.
- Garder `revoke/grant` à l'identique. En-tête : « À exécuter APRÈS sql/2026_11_en_ligne_d_abord.sql ».

- [ ] **Step 1: Write the failing tests** (serveur simulé copié de `test/chambres_en_ligne_test.dart`, étendu aux deux types)
  - `prolonger met a jour la chambre et le sejour` : arrivée ch. 15 au 20/12, `prolonger('15', 23/12)` → `rooms.checkoutDate` = 23/12, `stays.checkoutAt` (séjour `currentStayId`) = 23/12, serveur a reçu `chambres:prolonger`.
  - `changer de chambre deplace le client et garde le sejour` : arrivée ch. 15 « MUFUNGWA », `changerDeChambre('15','16')` → 16 occupée par MUFUNGWA, même `checkinAt` et `currentStayId` qu'avant ; 15 en `nettoyage`, `currentStayId` null ; la ligne `stayRooms` du séjour a `roomNumber == '16'` et `roomType` de la 16.
  - `changer vers une chambre prise est refuse` : serveur dit 16 occupée → `OperationRefusee` motif `CHAMBRE_PAS_LIBRE`, 15 inchangée.
  - `consommations suivent le client` : vente `onCredit` liée au séjour (`stayId`) avant le changement → `SalesRepo.unpaidForStay(sejourId:, roomNumbers: ['16'], since:)` la renvoie.
  - `serveur ancien : fait sur le poste` : appel qui lève une exception contenant `OPERATION_INCONNUE` → prolongation appliquée, aucune opération au journal.
  - `hors ligne puis rejeu` : `serveur.coupe = true`, prolonger → appliqué + `pendingSince` non nul ; `coupe = false`, `rejouer()` → `pendingSince` null sur 15 (et sur 16 pour un changement).
- [ ] **Step 2: Run** `flutter test test/prolonger_changer_chambre_test.dart` — Expected: FAIL (méthodes absentes).
- [ ] **Step 3: Implement** le SQL, puis `operations_service.dart`, puis les deux méthodes de `RoomsRepo`. `appliquer` dans une transaction : chambres + `stays.checkoutAt` (prolonger) ou `stayRooms.roomNumber/roomType` du séjour courant (changer). Après coup, `_ancienEnvoi(passage, [...])`.
- [ ] **Step 4: Run** `flutter test test/prolonger_changer_chambre_test.dart test/chambres_en_ligne_test.dart test/mode_hors_ligne_test.dart` — Expected: PASS.
- [ ] **Step 5: Commit** `Hotel : prolonger un sejour et changer de chambre (serveur + poste)`.

### Task 2: Arrivée d'une réservation, mise en commun

**Files:**
- Create: `lib/features/rooms/arrivee_reservation.dart`
- Modify: `lib/features/rooms/today_board.dart`, `lib/features/reservations/reservations_screen.dart` (`_markArrival` appelle la fonction commune, garde son SnackBar)
- Test: `test/arrivee_reservation_test.dart`, `test/today_board_test.dart`

**Interfaces:**
- Produces: `Future<int> installerReservation({required RoomsRepo chambres, required ClientsRepo clients, required ReservationsRepo reservations, required ReservationWithRooms resa})` — renvoie l'id du séjour ; ordre : arrivée (simple ou groupée) D'ABORD, puis client/visites, puis `markCheckedIn(stayId:)`. Lève `OperationRefusee` sans rien d'autre.
- Produces: `ReservationWithRooms? TodayBoard.arriveePour(String roomNumber)` — la réservation de `arrivees` qui contient cette chambre, sinon null.

- [ ] **Step 1: Write the failing tests**
  - `today_board_test` : `arriveePour('04')` renvoie la résa du jour sur 04 ; null pour 05 ; null si la résa est `checkedIn`.
  - `installe une reservation d une chambre` : résa « KABILA », ch. 04 → 04 occupée par KABILA, départ = `checkoutDate` de la résa, résa `checkedIn` avec `stayId` = valeur renvoyée.
  - `installe une reservation de deux chambres en groupe` : 04 et 05 occupées, même `stayGroup` non nul.
  - `refus serveur : rien n est installe` : 05 déjà occupée côté serveur → `OperationRefusee`, 04 libre, résa toujours `confirmed`.
- [ ] **Step 2: Run** `flutter test test/arrivee_reservation_test.dart test/today_board_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement** `installerReservation` (logique déplacée de `_markArrival`) et `arriveePour`.
- [ ] **Step 4: Run** `flutter test test/arrivee_reservation_test.dart test/today_board_test.dart test/reservations_en_ligne_test.dart test/arrivees_du_jour_test.dart` — Expected: PASS.
- [ ] **Step 5: Commit** `Hotel : arrivee d'une reservation mise en commun`.

### Task 3: Le plan installe les réservations du jour

**Files:**
- Modify: `lib/features/rooms/room_card.dart` (paramètre `String? attendu` : nom affiché en ligne 1 « Attendu : NOM », barre de couleur `BsColors.sunrise`, action « Installer »)
- Modify: `lib/features/rooms/rooms_screen.dart` (calcule `board.arriveePour` ; tuile libre réservée → `showArriveeReservation` ; clé du cache de `_GrilleChambres` inclut `attendu`)
- Modify: `lib/features/rooms/arrivee_reservation.dart` (dialogue)
- Test: `test/chambres_grille_test.dart`

**Interfaces:**
- Consumes: `installerReservation`, `TodayBoard.arriveePour`.
- Produces: `void showArriveeReservation(BuildContext ctx, WidgetRef ref, ReservationWithRooms resa)` — rappel : nom, téléphone, chambres, dates, nuits, société, note ; bouton `Key('resa-installer')` « Installer · N nuit(s) » verrouillé pendant l'envoi ; « Annuler ». Refus → `signalerRefus`, la fenêtre reste ouverte.

- [ ] **Step 1: Write the failing tests** (`chambres_grille_test.dart`)
  - `une chambre reservee aujourd hui montre le client attendu` : texte « Attendu : KABILA » sur la tuile 04.
  - `toucher la chambre reservee installe la reservation` : tap `tuile-04`, tap `resa-installer` → 04 occupée par KABILA, résa `checkedIn`.
  - `double clic sur Installer : une seule arrivee` : deux taps rapprochés → serveur simulé a reçu un seul `chambres:arrivee`.
  - `chambre libre sans reservation : arrivee simple` : tap `tuile-05` → `Key('arrivee-enregistrer')` présent.
- [ ] **Step 2: Run** `flutter test test/chambres_grille_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter test test/chambres_grille_test.dart test/arrivee_simple_test.dart` — Expected: PASS.
- [ ] **Step 5: Commit** `Hotel : le plan installe les reservations du jour`.

### Task 4: Une seule fenêtre d'arrivée

**Files:**
- Modify: `lib/features/rooms/checkin_dialogs.dart` (`showCheckIn(ctx, ref, room, {List<Room> autresLibres = const []})` ; lien `Key('arrivee-ajouter-chambre')` « + Ajouter une chambre » → puces `FilterChip` `Key('arrivee-chambre-<n>')` des chambres libres ; plus d'une chambre → `groupCheckIn`, le tarif négocié devient les puces de remise % de l'ancien groupé, une visite client par chambre ; libellé « Enregistrer l'arrivée · N chambres · M nuits ». Supprimer `showGroupCheckIn` ; garder `_remise`.)
- Modify: `lib/features/rooms/rooms_screen.dart` (retirer le bouton « Arrivée groupée » ; passer les chambres libres à `showCheckIn`)
- Test: `test/arrivee_simple_test.dart`

- [ ] **Step 1: Write the failing tests**
  - `ajouter une chambre fait une arrivee groupee` : ouvre sur 02, ajoute 03, nom, enregistrer → 02 et 03 occupées, même `stayGroup` non nul.
  - `sans chambre ajoutee : arrivee simple` : 02 occupée, `stayGroup` null (test existant, garder).
- [ ] **Step 2: Run** `flutter test test/arrivee_simple_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter test test/arrivee_simple_test.dart test/chambres_grille_test.dart` — Expected: PASS.
- [ ] **Step 5: Commit** `Hotel : une seule fenetre d'arrivee, une ou plusieurs chambres`.

### Task 5: Prolonger et changer depuis le menu de la chambre

**Files:**
- Create: `lib/features/rooms/sejour_actions_dialogs.dart`
- Modify: `lib/features/rooms/room_card.dart` (menu d'une chambre occupée, en tête : `prolonger` « Prolonger le séjour », `changer` « Changer de chambre » ; callbacks `onProlonger`, `onChanger`), `lib/features/rooms/rooms_screen.dart`
- Test: `test/sejour_actions_test.dart`

**Interfaces:**
- Consumes: `RoomsRepo.prolonger`, `RoomsRepo.changerDeChambre`.
- Produces: `void showProlonger(BuildContext ctx, WidgetRef ref, Room room)` — « + / − » nuits (défaut +1, `Key('prolonger-plus')`), lien calendrier, rappel « Départ le JJ/MM », bouton `Key('prolonger-ok')` « Prolonger · nouveau départ le JJ/MM ». `void showChangerChambre(BuildContext ctx, WidgetRef ref, Room room, List<Room> libres)` — liste des chambres libres (numéro, type, tarif/nuit), phrase « Le tarif de la nouvelle chambre s'applique à tout le séjour. », bouton `Key('changer-ok')`. Aucune libre → message « Aucune chambre libre ». Refus → `signalerRefus`.

- [ ] **Step 1: Write the failing tests**
  - `prolonger de deux nuits` : occupée jusqu'au 20/12, `prolonger-plus` ×1 (défaut +1 → +2), `prolonger-ok` → `checkoutDate` 22/12.
  - `changer vers la 16` : choisir 16, `changer-ok` → 16 occupée, 15 à nettoyer.
  - `menu d une chambre libre sans prolonger` : pas d'entrée « Prolonger le séjour ».
- [ ] **Step 2: Run** `flutter test test/sejour_actions_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter test test/sejour_actions_test.dart test/chambres_grille_test.dart` — Expected: PASS.
- [ ] **Step 5: Commit** `Hotel : prolonger et changer de chambre depuis le plan`.

### Task 6: Vérification d'ensemble

- [ ] **Step 1: Run** `flutter analyze` — Expected: `No issues found!`
- [ ] **Step 2: Run** `flutter test` — Expected: tous les tests passent.
- [ ] **Step 3:** Corriger, puis commit si besoin.
