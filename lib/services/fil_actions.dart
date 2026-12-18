import 'dart:collection';

import 'package:intl/intl.dart';

import '../core/horloge.dart';
import '../core/temps.dart';

/// Une étape du fil : ce que le poste a fait, et quand.
class Etape {
  final DateTime quand;
  final String type;
  final String texte;
  const Etape(this.quand, this.type, this.texte);
}

/// Les dernières actions du poste, jointes à chaque erreur envoyée.
///
/// Pourquoi
/// --------
/// Le 2 décembre 2026, des arrivées plantaient à la réception juste après
/// l'accord du serveur. L'erreur seule ne disait ni quelle chambre, ni ce
/// qui précédait, ni si le poste était en ligne : la cause exacte n'a
/// jamais été trouvée. Avec ce fil, chaque e-mail d'erreur dit ce qui
/// s'est passé juste avant : écrans ouverts, opérations demandées et leur
/// réponse, coupures, connexions.
///
/// Ce qu'on y met — et ce qu'on n'y met pas
/// ----------------------------------------
/// Des faits techniques courts : chemin d'écran, type d'opération,
/// numéros de chambre, réponse du serveur, état du réseau. JAMAIS de mot
/// de passe, ni de jeton, ni de nom de client : ce texte part par e-mail.
///
/// En mémoire seulement, les [taille] dernières étapes : rien n'est écrit
/// sur le disque, rien n'est envoyé tant qu'il n'y a pas d'erreur.
class FilActions {
  FilActions._();

  static const int taille = 40;
  static const int _longueurMax = 160;

  static final ListQueue<Etape> _etapes = ListQueue<Etape>();
  static String? _utilisateur;
  static String? _ecran;

  /// L'état du poste au moment de l'erreur (réseau, session…), lu à la
  /// demande. Branché au démarrage : le fil ne dépend d'aucun service.
  static final Map<String, String Function()> _sondes = {};

  static List<Etape> get etapes => List.unmodifiable(_etapes);
  static String? get ecran => _ecran;

  static void noter(String type, String texte, {DateTime? quand}) {
    var t = texte.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length > _longueurMax) t = '${t.substring(0, _longueurMax - 1)}…';
    _etapes.addLast(Etape(quand ?? Horloge.maintenant(), type, t));
    while (_etapes.length > taille) {
      _etapes.removeFirst();
    }
  }

  /// Un écran ouvert. Le même écran deux fois de suite ne compte qu'une.
  static void ecranOuvert(String chemin) {
    if (chemin == _ecran) return;
    _ecran = chemin;
    noter('écran', chemin);
  }

  /// La personne connectée (null : déconnexion).
  static void utilisateur(String? login, String? role) {
    final nouveau = login == null ? null : '$login (${role ?? '?'})';
    if (nouveau == _utilisateur) return;
    _utilisateur = nouveau;
    noter('compte', nouveau == null ? 'déconnexion' : 'connexion de $nouveau');
  }

  static void sonde(String nom, String Function() lire) => _sondes[nom] = lire;

  /// Le bloc joint à l'erreur : l'état du poste, puis les étapes, de la
  /// plus ancienne à la plus récente.
  static String resume() {
    final b = StringBuffer()
      ..writeln('── Contexte ──')
      ..writeln('Utilisateur : ${_utilisateur ?? 'personne'}')
      ..writeln('Écran : ${_ecran ?? '?'}');
    for (final e in _sondes.entries) {
      String v;
      try {
        v = e.value();
      } catch (_) {
        v = '?';
      }
      b.writeln('${e.key} : $v');
    }
    b
      ..writeln()
      ..writeln('── Dernières actions (la plus récente en dernier) ──');
    if (_etapes.isEmpty) b.writeln('(aucune)');
    final heure = DateFormat('HH:mm:ss');
    for (final e in _etapes) {
      b.writeln('${heure.format(aLubumbashi(e.quand))}  '
          '${e.type.padRight(10)} ${e.texte}');
    }
    return b.toString();
  }

  /// Tests uniquement.
  static void vider() {
    _etapes.clear();
    _utilisateur = null;
    _ecran = null;
    _sondes.clear();
  }
}
