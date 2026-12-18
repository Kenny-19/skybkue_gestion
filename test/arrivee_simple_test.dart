import 'package:blue_sky/core/auth.dart';
import 'package:blue_sky/data/database.dart';
import 'package:blue_sky/data/schema.dart';
import 'package:blue_sky/features/rooms/checkin_dialogs.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'helpers.dart';

// L'arrivée simplifiée (décembre 2026) : le nom, les nuits, un bouton.

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  late AppDatabase db;

  Future<void> attendre(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> ouvrir(WidgetTester t, {bool deuxChambres = false}) async {
    t.view.physicalSize = const Size(1366, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    db = newTestDb();
    await t.runAsync(() => db.into(db.rooms).insert(RoomsCompanion.insert(
        number: '02',
        type: 'Standard',
        pricePerNightCents: 82800,
        priceUsdCents: const Value(3600),
        status: DbRoomStatus.libre)));
    if (deuxChambres) {
      await t.runAsync(() => db.into(db.rooms).insert(RoomsCompanion.insert(
          number: '03',
          type: 'Suite',
          pricePerNightCents: 120000,
          priceUsdCents: const Value(5200),
          status: DbRoomStatus.libre)));
    }
    final chambres = (await t.runAsync(() => db.select(db.rooms).get()))!;
    final room = chambres.firstWhere((r) => r.number == '02');
    final autres = chambres.where((r) => r.number != '02').toList();
    await t.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showCheckIn(context, ref, room, autresLibres: autres),
              child: const Text('ouvrir'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('ouvrir'));
    await attendre(t);
  }

  Future<void> fermer(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await attendre(t);
    await t.runAsync(db.close);
  }

  FilledButton bouton(WidgetTester t) =>
      t.widget<FilledButton>(find.byKey(const Key('arrivee-enregistrer')));

  testWidgets('le bouton s\'active dès que le nom est tapé', (t) async {
    await ouvrir(t);
    expect(bouton(t).onPressed, isNull, reason: 'pas de nom : grisé');
    await t.enterText(find.byType(TextField).first, 'MUFUNGWA');
    await attendre(t);
    expect(bouton(t).onPressed, isNotNull,
        reason: 'avant : restait grisé jusqu\'à une autre action');
    await fermer(t);
  });

  testWidgets('3 nuits avec + : la chambre est occupée jusqu\'à J+3',
      (t) async {
    await ouvrir(t);
    await t.enterText(find.byType(TextField).first, 'MUFUNGWA');
    await t.tap(find.byKey(const Key('arrivee-plus')));
    await t.tap(find.byKey(const Key('arrivee-plus')));
    await attendre(t);
    expect(find.text('3'), findsOneWidget);
    expect(
        find.textContaining("Enregistrer l'arrivée · 3 nuits"), findsOneWidget);
    await t.tap(find.byKey(const Key('arrivee-enregistrer')));
    await attendre(t);
    final ch = (await t.runAsync(() => db.select(db.rooms).getSingle()))!;
    expect(ch.status, DbRoomStatus.occupee);
    expect(ch.currentGuest, 'MUFUNGWA');
    final j3 = DateTime.now().add(const Duration(days: 3));
    expect(
        (ch.checkoutDate!.year, ch.checkoutDate!.month, ch.checkoutDate!.day),
        (j3.year, j3.month, j3.day));
    expect(find.byKey(const Key('arrivee-enregistrer')), findsNothing,
        reason: 'la fenêtre se ferme');
    await fermer(t);
  });

  testWidgets('sans chambre ajoutée : arrivée simple, hors groupe',
      (t) async {
    await ouvrir(t, deuxChambres: true);
    await t.enterText(find.byType(TextField).first, 'MUFUNGWA');
    await attendre(t);
    await t.tap(find.byKey(const Key('arrivee-enregistrer')));
    await attendre(t);
    final ch = (await t.runAsync(() => db.select(db.rooms).get()))!;
    final c02 = ch.firstWhere((r) => r.number == '02');
    expect(c02.status, DbRoomStatus.occupee);
    expect(c02.stayGroup, isNull);
    expect(ch.firstWhere((r) => r.number == '03').status, DbRoomStatus.libre);
    await fermer(t);
  });

  testWidgets('ajouter une chambre fait une arrivée groupée', (t) async {
    await ouvrir(t, deuxChambres: true);
    await t.enterText(find.byType(TextField).first, 'SOCIETE KAT');
    await t.tap(find.byKey(const Key('arrivee-ajouter-chambre')));
    await attendre(t);
    await t.tap(find.byKey(const Key('arrivee-chambre-03')));
    await attendre(t);
    expect(find.textContaining("Enregistrer l'arrivée · 2 chambres"),
        findsOneWidget);
    await t.tap(find.byKey(const Key('arrivee-enregistrer')));
    await attendre(t);
    final ch = (await t.runAsync(() => db.select(db.rooms).get()))!;
    final c02 = ch.firstWhere((r) => r.number == '02');
    final c03 = ch.firstWhere((r) => r.number == '03');
    expect(c02.currentGuest, 'SOCIETE KAT');
    expect(c03.currentGuest, 'SOCIETE KAT');
    expect(c02.stayGroup, isNotNull);
    expect(c02.stayGroup, c03.stayGroup);
    expect(find.byKey(const Key('arrivee-enregistrer')), findsNothing);
    await fermer(t);
  });
}
