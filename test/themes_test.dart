import 'package:blue_sky/core/theme_mode.dart';
import 'package:blue_sky/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

// Cinq thèmes, choisis par poste : le changement s'applique à tout
// l'écran tout de suite, sans perdre ce qui est en cours, et revient au
// démarrage suivant.

/// Un écran qui garde un état (comme un ticket en cours) et lit une
/// couleur de la palette, sans dépendre du Theme Material.
class _Ecran extends StatefulWidget {
  const _Ecran();
  @override
  State<_Ecran> createState() => _EcranState();
}

class _EcranState extends State<_Ecran> {
  var articles = 0;
  @override
  Widget build(BuildContext context) => Container(
        key: const Key('fond'),
        color: BsColors.paper,
        child: TextButton(
          onPressed: () => setState(() => articles++),
          child: Text('$articles articles'),
        ),
      );
}

void main() {
  tearDown(() => BsColors.palette = BsPalette.clair);

  test('chaque thème a toutes ses couleurs, et un texte lisible sur ink', () {
    for (final t in BsTheme.values) {
      final p = t.palette;
      // Le contraste texte/fond doit rester franc dans chaque thème.
      double lum(Color c) => c.computeLuminance();
      double contraste(Color a, Color b) {
        final (x, y) = (lum(a), lum(b));
        return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
      }

      expect(contraste(p.ink, p.paper), greaterThan(7),
          reason: '${t.name} ink/paper');
      expect(contraste(p.onInk, p.ink), greaterThan(7),
          reason: '${t.name} onInk/ink');
      expect(contraste(p.slate, p.paper), greaterThan(3),
          reason: '${t.name} slate/paper');
      expect(contraste(Colors.white, p.rail), greaterThan(7),
          reason: '${t.name} rail');
      expect(contraste(Colors.white, p.sky), greaterThan(3),
          reason: '${t.name} bouton');
      expect(p.dark, lum(p.papyrus) < 0.2, reason: '${t.name} dark cohérent');
    }
  });

  testWidgets('changer de thème : tout l\'écran suit, rien n\'est perdu',
      (t) async {
    final db = newTestDb();
    late WidgetRef refExterne;
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Consumer(builder: (context, ref, _) {
          refExterne = ref;
          return const Scaffold(body: _Ecran());
        }),
      ),
    ));
    await t.tap(find.text('0 articles'));
    await t.pump();
    await t.tap(find.text('1 articles'));
    await t.pump();
    Color fond() => (t.widget<Container>(find.byKey(const Key('fond')))).color!;
    expect(fond(), BsPalette.clair.paper);

    await t.runAsync(
        () => ThemeController.choisir(refExterne, BsTheme.foret, db: db));
    await t.pump();
    expect(fond(), BsPalette.foret.paper, reason: 'reconstruit sans Theme.of');
    expect(find.text('2 articles'), findsOneWidget, reason: 'état conservé');

    // Redémarrage : le thème enregistré revient.
    BsColors.palette = BsPalette.clair;
    await t.runAsync(() => ThemeController.charger(db));
    expect(ThemeController.initial, BsTheme.foret);
    expect(BsColors.paper, BsPalette.foret.paper);
    await t.runAsync(db.close);
  });

  test('valeur enregistrée inconnue : thème clair', () {
    expect(BsTheme.depuis('violet'), BsTheme.clair);
    expect(BsTheme.depuis(null), BsTheme.clair);
  });
}
