import 'package:blue_sky/core/session_serveur.dart';
import 'package:blue_sky/data/repos.dart';
import 'package:blue_sky/services/session_en_tete.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

// Les tables du serveur exigent une session (sql/2026_12_tables_fermees.sql).
// Chaque requête la présente dans l'en-tête x-bs-session — y compris la
// synchro qui tourne quand personne n'est connecté.

void main() {
  late List<String?> poses;

  setUp(() {
    SessionServeur.reinitialiser();
    poses = [];
    SessionServeur.brancher(poses.add);
  });
  tearDown(SessionServeur.reinitialiser);

  test('la connexion en ligne pose sa session sur les requêtes', () async {
    final db = newTestDb();
    await SessionServeur.ouvrir(db, 'recep', 'jeton-recep');
    expect(poses.last, 'jeton-recep');
    await db.close();
  });

  test('après la déconnexion, la synchro garde la session du poste',
      () async {
    final db = newTestDb();
    await SessionServeur.ouvrir(db, 'recep', 'jeton-recep');
    SessionServeur.quitter();
    expect(SessionServeur.jeton, isNull);
    expect(poses.last, 'jeton-recep',
        reason: "l'écran de connexion synchronise encore");
    await db.close();
  });

  test('au redémarrage, la session du poste est rechargée', () async {
    final db = newTestDb();
    await SessionServeur.ouvrir(db, 'recep', 'jeton-recep');
    SessionServeur.reinitialiser();
    SessionServeur.brancher(poses.add);
    expect(poses.last, isNull);

    await SessionServeur.chargerPoste(db);
    expect(poses.last, 'jeton-recep');
    await db.close();
  });

  test("poste mis à jour : reprend une session déjà gardée pour un compte",
      () async {
    final db = newTestDb();
    // Ce que la 0.0.38 laissait en base : une session par compte, pas
    // encore de session de poste.
    await SettingsRepo(db).ecrireBrut('session_serveur_benita', 'jeton-b');
    await SettingsRepo(db).ecrireBrut('session_serveur_robin', '');

    await SessionServeur.chargerPoste(db);
    expect(SessionServeur.jetonRequetes, 'jeton-b');
    expect(await SettingsRepo(db).lireBrut('session_serveur_poste'),
        'jeton-b');
    await db.close();
  });

  test('poste neuf, personne connecté en ligne : aucune session', () async {
    final db = newTestDb();
    await SessionServeur.chargerPoste(db);
    expect(SessionServeur.jetonRequetes, isNull);
    expect(poses.last, isNull);
    await db.close();
  });

  test('session refusée par le serveur : elle ne sert plus au poste',
      () async {
    final db = newTestDb();
    await SessionServeur.ouvrir(db, 'recep', 'perimee');
    await SessionServeur.oublier(db);
    expect(SessionServeur.jetonRequetes, isNull);
    expect(poses.last, isNull);
    expect(await SettingsRepo(db).lireBrut('session_serveur_poste'), '');
    await db.close();
  });

  test("la personne connectée passe avant le poste", () async {
    final db = newTestDb();
    await SessionServeur.ouvrir(db, 'gerant', 'jeton-gerant');
    SessionServeur.quitter();
    await SettingsRepo(db).ecrireBrut('session_serveur_recep', 'jeton-recep');
    await SessionServeur.reprendre(db, 'recep');
    expect(poses.last, 'jeton-recep');
    SessionServeur.quitter();
    expect(poses.last, 'jeton-gerant');
    await db.close();
  });

  group('en-têtes du client', () {
    test('ajoute la session sans toucher aux autres en-têtes', () {
      final h = enTetesAvecSession({'X-Client-Info': 'x'}, 'abc');
      expect(h, {'X-Client-Info': 'x', kEnTeteSession: 'abc'});
    });

    test('remplace une ancienne session', () {
      final h = enTetesAvecSession({kEnTeteSession: 'vieille'}, 'neuve');
      expect(h[kEnTeteSession], 'neuve');
    });

    test('sans session : en-tête retiré', () {
      expect(enTetesAvecSession({kEnTeteSession: 'vieille'}, null),
          isEmpty);
      expect(enTetesAvecSession({kEnTeteSession: 'vieille'}, ''), isEmpty);
    });
  });
}
