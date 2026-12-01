import 'package:flutter/material.dart';

/// Les thèmes proposés dans les Réglages.
enum BsTheme {
  clair('Clair', 'Le thème d\'origine, crème et bleu canard'),
  sombre('Sombre', 'Fond bleu canard profond, pour le soir'),
  skyblue('Bleu nuit', 'Aux couleurs de Skyblue : nuit et ciel'),
  sable('Sable', 'Crème et terracotta, doux en journée'),
  foret('Forêt', 'Vert profond et or, ambiance lounge');

  const BsTheme(this.libelle, this.description);
  final String libelle;
  final String description;

  BsPalette get palette => switch (this) {
        BsTheme.clair => BsPalette.clair,
        BsTheme.sombre => BsPalette.sombre,
        BsTheme.skyblue => BsPalette.skyblue,
        BsTheme.sable => BsPalette.sable,
        BsTheme.foret => BsPalette.foret,
      };

  static BsTheme depuis(String? nom) => BsTheme.values
      .firstWhere((t) => t.name == nom, orElse: () => BsTheme.clair);
}

/// Une palette complète. Chaque couleur a un RÔLE, pas une teinte :
/// `ink` est « le texte fort / la sélection », clair sur un thème sombre ;
/// `rail` est « le fond de la barre de navigation », toujours sombre.
class BsPalette {
  const BsPalette({
    required this.dark,
    required this.sky,
    required this.skyDeep,
    required this.sunrise,
    required this.success,
    required this.danger,
    required this.warning,
    required this.ink,
    required this.onInk,
    required this.inkSoft,
    required this.papyrus,
    required this.paper,
    required this.slate,
    required this.slateSoft,
    required this.line,
    required this.rail,
    required this.railSoft,
  });

  final bool dark;

  /// Couleur principale (boutons, liens, sélection). Texte blanc dessus.
  final Color sky;
  final Color skyDeep;

  /// Accent chaud (prix, badges, icône du thème).
  final Color sunrise;
  final Color success;
  final Color danger;
  final Color warning;

  /// Texte fort, titres, éléments sélectionnés.
  final Color ink;

  /// Texte posé SUR `ink` (pastille sélectionnée…).
  final Color onInk;
  final Color inkSoft;

  /// Fond des écrans.
  final Color papyrus;

  /// Cartes, champs, panneaux.
  final Color paper;

  /// Texte secondaire.
  final Color slate;
  final Color slateSoft;
  final Color line;

  /// Barre de navigation et écran de connexion (texte blanc dessus).
  final Color rail;
  final Color railSoft;

  static const clair = BsPalette(
    dark: false,
    sky: Color(0xFF2E7FA1),
    skyDeep: Color(0xFF1D6180),
    sunrise: Color(0xFFF4A261),
    success: Color(0xFF2E8B57),
    danger: Color(0xFFC0392B),
    warning: Color(0xFFE0A800),
    ink: Color(0xFF0E3A47),
    onInk: Colors.white,
    inkSoft: Color(0xFF164A5A),
    papyrus: Color(0xFFF5F1E8),
    paper: Color(0xFFFBF9F3),
    slate: Color(0xFF5E6A78),
    slateSoft: Color(0xFF9AA5B1),
    line: Color(0xFFE5DFD1),
    rail: Color(0xFF0E3A47),
    railSoft: Color(0xFF164A5A),
  );

  static const sombre = BsPalette(
    dark: true,
    sky: Color(0xFF2E8FB8),
    skyDeep: Color(0xFF1D6180),
    sunrise: Color(0xFFF4A261),
    success: Color(0xFF3DBA75),
    danger: Color(0xFFE5534B),
    warning: Color(0xFFF0B429),
    ink: Color(0xFFE6EEF1),
    onInk: Color(0xFF0A2029),
    inkSoft: Color(0xFF9FB8C2),
    papyrus: Color(0xFF0A2029),
    paper: Color(0xFF102F3A),
    slate: Color(0xFFA9B8C4),
    slateSoft: Color(0xFF6B7B87),
    line: Color(0xFF1E4655),
    rail: Color(0xFF071B22),
    railSoft: Color(0xFF0E2E38),
  );

  static const skyblue = BsPalette(
    dark: true,
    sky: Color(0xFF2E8BD8),
    skyDeep: Color(0xFF1F6FB5),
    sunrise: Color(0xFFFFB454),
    success: Color(0xFF3DCB8C),
    danger: Color(0xFFF2626B),
    warning: Color(0xFFF5C04A),
    ink: Color(0xFFEAF2FF),
    onInk: Color(0xFF0B1526),
    inkSoft: Color(0xFFA8C1E8),
    papyrus: Color(0xFF0B1526),
    paper: Color(0xFF13213A),
    slate: Color(0xFFA9B6CC),
    slateSoft: Color(0xFF6D7E99),
    line: Color(0xFF233556),
    rail: Color(0xFF070E1A),
    railSoft: Color(0xFF112240),
  );

  static const sable = BsPalette(
    dark: false,
    sky: Color(0xFFC2603A),
    skyDeep: Color(0xFF9E4528),
    sunrise: Color(0xFFD99A2B),
    success: Color(0xFF4F8A3C),
    danger: Color(0xFFB3392F),
    warning: Color(0xFFC98A0B),
    ink: Color(0xFF4A2C1D),
    onInk: Colors.white,
    inkSoft: Color(0xFF6B4330),
    papyrus: Color(0xFFF3EADB),
    paper: Color(0xFFFCF7EE),
    slate: Color(0xFF7A6555),
    slateSoft: Color(0xFFA8968A),
    line: Color(0xFFE3D5BE),
    rail: Color(0xFF4A2C1D),
    railSoft: Color(0xFF6B4330),
  );

  static const foret = BsPalette(
    dark: true,
    sky: Color(0xFF2F8F68),
    skyDeep: Color(0xFF22704F),
    sunrise: Color(0xFFD4AF37),
    success: Color(0xFF4CC38A),
    danger: Color(0xFFE0605A),
    warning: Color(0xFFE3B341),
    ink: Color(0xFFE9F1EC),
    onInk: Color(0xFF0F1F19),
    inkSoft: Color(0xFFA9C7B6),
    papyrus: Color(0xFF0F1F19),
    paper: Color(0xFF172B23),
    slate: Color(0xFFA7B9AE),
    slateSoft: Color(0xFF6E8579),
    line: Color(0xFF254237),
    rail: Color(0xFF0A1611),
    railSoft: Color(0xFF15291F),
  );
}

/// Les couleurs de l'interface : celles de la palette ACTIVE.
///
/// Des accesseurs plutôt que des constantes : les ~700 endroits qui
/// écrivent `BsColors.paper` suivent le thème choisi sans être réécrits
/// (avant, ils restaient clairs en mode sombre). Changer de thème
/// reconstruit tout l'écran (cf. `ThemeController`).
class BsColors {
  BsColors._();

  static BsPalette _p = BsPalette.clair;
  static BsPalette get palette => _p;
  static set palette(BsPalette p) => _p = p;

  static Color get sky => _p.sky;
  static Color get skyDeep => _p.skyDeep;
  static Color get sunrise => _p.sunrise;
  static Color get success => _p.success;
  static Color get danger => _p.danger;
  static Color get warning => _p.warning;

  static Color get ink => _p.ink;
  static Color get onInk => _p.onInk;
  static Color get inkSoft => _p.inkSoft;
  static Color get papyrus => _p.papyrus;
  static Color get paper => _p.paper;
  static Color get slate => _p.slate;
  static Color get slateSoft => _p.slateSoft;
  static Color get line => _p.line;
  static Color get rail => _p.rail;
  static Color get railSoft => _p.railSoft;

  // Anciens noms « sombres » : la palette active porte déjà la bonne
  // variante.
  static Color get inkDark => _p.rail;
  static Color get inkSoftDark => _p.railSoft;
  static Color get papyrusDark => _p.papyrus;
  static Color get paperDark => _p.paper;
  static Color get slateDark => _p.slate;
  static Color get slateSoftDark => _p.slateSoft;
  static Color get lineDark => _p.line;

  /// Voile sombre posé sur une photo pour que le texte blanc reste
  /// lisible quelle que soit l'image (cartes produits de la caisse).
  static const scrim = Color(0xCC000000);
}

/// Ancien accès contextuel (`context.bs.paper`) : même palette active.
class BsSurface {
  final bool dark;
  const BsSurface(this.dark);

  Color get papyrus => BsColors.papyrus;
  Color get paper => BsColors.paper;
  Color get ink => BsColors.ink;
  Color get inkSoft => BsColors.inkSoft;
  Color get slate => BsColors.slate;
  Color get slateSoft => BsColors.slateSoft;
  Color get line => BsColors.line;
}

extension BsContext on BuildContext {
  BsSurface get bs => BsSurface(Theme.of(this).brightness == Brightness.dark);
}

/// Échelle d'espacement.
///
/// Elle ne comptait que 4/8/16/24/32/48, alors que le code utilise
/// massivement 6, 10, 12 et 20 — 66 % des espacements tombaient donc
/// « hors échelle ». Le défaut n'était pas dans le code : une échelle
/// qui double à chaque cran est trop grossière pour de l'interface
/// dense. Elle décrit maintenant ce qui est réellement utilisé, ce qui
/// rend enfin l'écart détectable quand il y en a un.
///
/// Les paliers intermédiaires servent AU SEIN d'un composant (entre un
/// libellé et sa valeur) ; les grands paliers séparent les blocs.
class BsSpace {
  BsSpace._();

  /// 2 — filet entre deux lignes d'un même bloc de texte.
  static const double xxs = 2;

  /// 4
  static const double xs = 4;

  /// 6 — le plus courant : écart libellé ↔ valeur.
  static const double xs2 = 6;

  /// 8
  static const double sm = 8;

  /// 10
  static const double sm2 = 10;

  /// 12 — écart entre deux éléments d'une même carte.
  static const double smd = 12;

  /// 16
  static const double md = 16;

  /// 20
  static const double md2 = 20;

  /// 24
  static const double lg = 24;

  /// 32
  static const double xl = 32;

  /// 48
  static const double xxl = 48;
}

/// Hauteurs de contrôles.
///
/// Trois valeurs coexistaient pour le même objet — un bouton compact
/// faisait 30 px dans Stock et 32 px dans Historique. Personne ne nomme
/// ce genre d'écart, mais il se voit quand deux écrans se suivent.
///
/// Le seuil tactile de 44 px ne s'applique PAS ici : ce logiciel tourne
/// au clavier et à la souris sur un PC. Il vaut pour le tableau de bord
/// de Pamela, qui se consulte au téléphone.
class BsControl {
  BsControl._();

  /// Bouton secondaire dans une liste dense (« Détail », « Ravitailler »).
  static const double compact = 32;

  /// Bouton standard d'un formulaire ou d'un en-tête.
  static const double normal = 40;

  /// Action principale d'un écran (« Encaisser »).
  static const double primary = 52;
}

class BsRadius {
  BsRadius._();
  static const double sm = 6;
  static const double md = 10;
  static const double lg = 16;
}
