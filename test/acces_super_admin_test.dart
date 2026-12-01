import 'package:blue_sky/core/app_version.dart';
import 'package:blue_sky/core/auth.dart';
import 'package:blue_sky/data/database.dart';
import 'package:blue_sky/features/auth/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'helpers.dart';

// L'accès super admin ne se voit plus : Ctrl + Maj + A sur l'écran de
// connexion. La mention « © Skyblue Guest House » affiche la vraie version
// et n'ouvre plus rien.

late AppDatabase _db;

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  // Pas de pumpAndSettle : l'indicateur de chargement de la liste des
  // comptes tourne sans fin dans l'environnement de test.
  Future<void> attendre(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> ouvrir(WidgetTester t) async {
    t.view.physicalSize = const Size(1366, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final db = newTestDb();
    _db = db;
    await t.pumpWidget(ProviderScope(
      overrides: [dbProvider.overrideWithValue(db)],
      child: const MaterialApp(home: LoginScreen()),
    ));
    await t.pump();
  }

  // Fermeture propre : l'écran d'abord (il écoute la base), puis la base.
  Future<void> fermer(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
    await t.runAsync(_db.close);
  }

  Future<void> raccourci(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await attendre(t);
  }

  testWidgets('la mention montre la version du build, et ne s\'ouvre plus',
      (t) async {
    await ouvrir(t);
    final mention = find.text('© Skyblue Guest House — v$kAppVersion');
    expect(mention, findsOneWidget);
    expect(find.textContaining('v0.1 '), findsNothing);
    await t.tap(mention, warnIfMissed: false);
    await attendre(t);
    expect(find.text('Passphrase super admin'), findsNothing,
        reason: 'un clic sur la mention ne doit plus rien ouvrir');
    await fermer(t);
  });

  testWidgets('Ctrl + Maj + A ouvre la passphrase, une seule fois', (t) async {
    await ouvrir(t);
    await raccourci(t);
    expect(find.text('Passphrase super admin'), findsOneWidget);
    await raccourci(t);
    expect(find.text('Passphrase super admin'), findsOneWidget,
        reason: 'répéter le raccourci n\'empile pas les dialogues');
    await fermer(t);
  });

  testWidgets('Ctrl + A seul (tout sélectionner) n\'ouvre rien', (t) async {
    await ouvrir(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await attendre(t);
    expect(find.text('Passphrase super admin'), findsNothing);
    await fermer(t);
  });
}
