import 'package:blue_sky/core/auth.dart';
import 'package:blue_sky/data/database.dart';
import 'package:blue_sky/data/schema.dart';
import 'package:blue_sky/features/rooms/rooms_screen.dart';
import 'package:blue_sky/theme/app_theme.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'helpers.dart';

// Prolonger un séjour, changer de chambre : depuis le menu ⋮ de la tuile.

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  late AppDatabase db;
  final depart = DateTime(2026, 12, 20, 12);

  Future<void> laisserVenir(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> ouvrirPlan(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    db = newTestDb();
    await t.runAsync(() async {
      await db.into(db.rooms).insert(RoomsCompanion.insert(
          number: '15',
          type: 'Standard',
          pricePerNightCents: 60000,
          status: DbRoomStatus.occupee,
          currentGuest: const Value('MUFUNGWA'),
          checkoutDate: Value(depart),
          checkinAt: Value(DateTime(2026, 12, 17, 14))));
      await db.into(db.rooms).insert(RoomsCompanion.insert(
          number: '16',
          type: 'Suite',
          pricePerNightCents: 120000,
          status: DbRoomStatus.libre));
    });
    await t.pumpWidget(ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        permsProvider.overrideWithValue(const Perms(DbUserRole.superAdmin)),
      ],
      child: MaterialApp(
        theme: buildBlueSkyTheme(),
        home: const Scaffold(body: RoomsScreen()),
      ),
    ));
    await laisserVenir(t);
  }

  Future<void> fermer(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await laisserVenir(t);
    await t.runAsync(db.close);
  }

  Future<void> menu(WidgetTester t, String chambre) async {
    await t.tap(find.descendant(
        of: find.byKey(Key('tuile-$chambre')),
        matching: find.byIcon(Icons.more_vert)));
    await laisserVenir(t);
  }

  Future<Room> chambre(WidgetTester t, String n) async =>
      (await t.runAsync(() =>
          (db.select(db.rooms)..where((r) => r.number.equals(n))).getSingle()))!;

  testWidgets('prolonger de deux nuits', (t) async {
    await ouvrirPlan(t);
    await menu(t, '15');
    await t.tap(find.text('Prolonger le séjour'));
    await laisserVenir(t);
    await t.tap(find.byKey(const Key('prolonger-plus')));
    await laisserVenir(t);
    expect(find.textContaining('nouveau départ le 22/12'), findsOneWidget);
    await t.tap(find.byKey(const Key('prolonger-ok')));
    await laisserVenir(t);
    expect((await chambre(t, '15')).checkoutDate, DateTime(2026, 12, 22, 12));
    expect(find.byKey(const Key('prolonger-ok')), findsNothing);
    await fermer(t);
  });

  testWidgets('changer vers la 16', (t) async {
    await ouvrirPlan(t);
    await menu(t, '15');
    await t.tap(find.text('Changer de chambre'));
    await laisserVenir(t);
    expect(find.textContaining('tout le séjour'), findsOneWidget);
    await t.tap(find.byKey(const Key('changer-vers-16')));
    await laisserVenir(t);
    await t.tap(find.byKey(const Key('changer-ok')));
    await laisserVenir(t);
    expect((await chambre(t, '16')).currentGuest, 'MUFUNGWA');
    expect((await chambre(t, '15')).status, DbRoomStatus.nettoyage);
    await fermer(t);
  });

  testWidgets('une chambre libre n\'a ni « Prolonger » ni « Changer »',
      (t) async {
    await ouvrirPlan(t);
    await menu(t, '16');
    expect(find.text('Prolonger le séjour'), findsNothing);
    expect(find.text('Changer de chambre'), findsNothing);
    await t.tapAt(const Offset(5, 5));
    await laisserVenir(t);
    await fermer(t);
  });
}
