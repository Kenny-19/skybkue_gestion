import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/repos.dart';
import '../theme/tokens.dart';

/// Le thème choisi sur CE poste (chaque poste garde le sien : la caisse
/// du bar le soir n'a pas les besoins de la réception en journée).
final themeProvider = StateProvider<BsTheme>((_) => ThemeController.initial);

class ThemeController {
  ThemeController._();

  static const _cle = 'theme_affichage';

  /// Thème lu au démarrage, avant le premier écran (cf. main.dart).
  static BsTheme initial = BsTheme.clair;

  /// Lit le thème enregistré et l'active. À appeler avant `runApp` :
  /// le premier écran s'affiche directement dans le bon thème.
  static Future<void> charger(AppDatabase db) async {
    try {
      initial = BsTheme.depuis(await SettingsRepo(db).lireBrut(_cle));
    } catch (_) {
      initial = BsTheme.clair;
    }
    BsColors.palette = initial.palette;
  }

  /// Change de thème tout de suite, et le retient pour le prochain
  /// démarrage.
  static Future<void> choisir(WidgetRef ref, BsTheme t,
      {AppDatabase? db}) async {
    BsColors.palette = t.palette;
    ref.read(themeProvider.notifier).state = t;
    _toutReconstruire();
    try {
      await SettingsRepo(db ?? AppDatabase.instance).ecrireBrut(_cle, t.name);
    } catch (_) {
      // Le thème s'applique quand même ; il ne sera juste pas retenu.
    }
  }

  /// Les couleurs sont lues au moment de construire chaque écran : un
  /// changement de thème doit donc tout reconstruire. C'est ce que fait un
  /// rechargement à chaud, SANS perdre l'état (ticket en cours, saisie,
  /// défilement).
  static void _toutReconstruire() {
    void marquer(Element e) {
      e.markNeedsBuild();
      e.visitChildren(marquer);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(marquer);
  }
}
