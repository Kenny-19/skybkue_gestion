import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../data/repos.dart';

/// La session SERVEUR de la personne connectée.
///
/// Remise par le serveur à chaque connexion en ligne
/// (`bs_app_connexion`), elle accompagne chaque opération sensible : le
/// serveur vérifie lui-même qui agit et avec quel rôle. La clé publique de
/// l'application ne suffit plus pour gérer le stock.
///
/// Gardée en base, par compte : une personne qui s'est connectée en ligne
/// sur ce poste la retrouve même si sa connexion suivante se fait hors
/// ligne (mot de passe vérifié localement). Elle reste valable trente jours
/// après son dernier usage, et un compte désactivé la perd aussitôt.
///
/// Session du POSTE
/// ----------------
/// Depuis que les tables du serveur sont fermées
/// (sql/2026_12_tables_fermees.sql), CHAQUE requête doit présenter une
/// session (en-tête `x-bs-session`), y compris la synchro qui tourne
/// quand personne n'est connecté (écran de connexion, nuit). Le poste
/// garde donc la dernière session ouverte en ligne ici : c'est elle qui
/// accompagne les requêtes tant que personne n'a la sienne.
class SessionServeur {
  SessionServeur._();

  static String? _login;
  static String? _jeton;
  static String? _jetonPoste;
  static void Function(String? jeton)? _surChangement;

  static const String _clePoste = 'session_serveur_poste';
  static const String _prefixe = 'session_serveur_';

  /// Le jeton de la personne connectée, null si elle n'en a pas sur ce
  /// poste (jamais connectée en ligne ici, ou session expirée).
  static String? get jeton => _jeton;
  static String? get login => _login;

  /// Le jeton présenté avec chaque requête : celui de la personne
  /// connectée, sinon celui du poste.
  static String? get jetonRequetes => _jeton ?? _jetonPoste;

  static String _cle(String login) => '$_prefixe${login.toLowerCase()}';

  /// [appliquer] reçoit le jeton des requêtes à chaque changement (et tout
  /// de suite). Branché au démarrage sur le client Supabase.
  static void brancher(void Function(String? jeton) appliquer) {
    _surChangement = appliquer;
    _signaler();
  }

  static void _signaler() {
    final f = _surChangement;
    if (f == null) return;
    try {
      f(jetonRequetes);
    } catch (e) {
      debugPrint('SessionServeur : en-tête non appliqué ($e)');
    }
  }

  /// Au démarrage : la session du poste. Un poste qui vient d'être mis à
  /// jour n'en a pas encore : il reprend une des sessions déjà gardées
  /// pour un compte. Si elle a expiré, la prochaine connexion en ligne en
  /// apporte une neuve.
  static Future<void> chargerPoste(AppDatabase db) async {
    final repo = SettingsRepo(db);
    var j = await repo.lireBrut(_clePoste) ?? '';
    if (j.isEmpty) {
      final gardees = await (db.select(db.settings)
            ..where((s) => s.key.like('$_prefixe%')))
          .get();
      for (final r in gardees) {
        if (r.key != _clePoste && r.value.isNotEmpty) {
          j = r.value;
          await repo.ecrireBrut(_clePoste, j);
          break;
        }
      }
    }
    _jetonPoste = j.isEmpty ? null : j;
    _signaler();
  }

  /// Connexion en ligne : nouvelle session, gardée pour ce compte et
  /// pour le poste.
  static Future<void> ouvrir(
      AppDatabase db, String login, String? jeton) async {
    _login = login;
    _jeton = jeton;
    if (jeton != null) {
      final repo = SettingsRepo(db);
      await repo.ecrireBrut(_cle(login), jeton);
      await repo.ecrireBrut(_clePoste, jeton);
      _jetonPoste = jeton;
    }
    _signaler();
  }

  /// Connexion hors ligne : on reprend la session gardée pour ce compte.
  static Future<void> reprendre(AppDatabase db, String login) async {
    _login = login;
    final j = await SettingsRepo(db).lireBrut(_cle(login));
    _jeton = (j == null || j.isEmpty) ? null : j;
    _signaler();
  }

  /// Le serveur a refusé la session (expirée, compte désactivé) : on
  /// l'oublie, il faudra se reconnecter en ligne.
  static Future<void> oublier(AppDatabase db) async {
    final l = _login;
    final refuse = _jeton;
    _jeton = null;
    final repo = SettingsRepo(db);
    if (l != null) await repo.ecrireBrut(_cle(l), '');
    if (refuse != null && refuse == _jetonPoste) {
      _jetonPoste = null;
      await repo.ecrireBrut(_clePoste, '');
    }
    _signaler();
  }

  /// Déconnexion de l'application : rien en mémoire pour la personne. La
  /// session gardée en base reste, pour sa prochaine connexion sur ce
  /// poste ; les requêtes continuent avec la session du poste.
  static void quitter() {
    _login = null;
    _jeton = null;
    _signaler();
  }

  /// Tests uniquement : tout oublier, session du poste comprise.
  @visibleForTesting
  static void reinitialiser() {
    _login = null;
    _jeton = null;
    _jetonPoste = null;
    _surChangement = null;
  }
}
