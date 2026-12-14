import 'package:blue_sky/core/session_serveur.dart';
import 'package:blue_sky/services/connexion_service.dart';
import 'package:blue_sky/services/fil_actions.dart';
import 'package:blue_sky/services/operations_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

// Chaque erreur envoyée porte les dernières actions du poste. Le
// 2 décembre 2026, une arrivée plantait après l'accord du serveur et
// l'erreur seule ne permettait pas d'en trouver la cause.

List<String> textes() => FilActions.etapes.map((e) => e.texte).toList();

void main() {
  setUp(FilActions.vider);
  tearDown(() {
    FilActions.vider();
    SessionServeur.reinitialiser();
  });

  test('garde seulement les dernières étapes, les plus anciennes partent', () {
    for (var i = 1; i <= FilActions.taille + 5; i++) {
      FilActions.noter('test', 'étape $i');
    }
    expect(FilActions.etapes.length, FilActions.taille);
    expect(textes().first, 'étape 6');
    expect(textes().last, 'étape ${FilActions.taille + 5}');
  });

  test('un texte trop long est coupé, les retours à la ligne aplatis', () {
    FilActions.noter('test', 'ligne 1\n\n   ligne 2');
    FilActions.noter('test', 'x' * 500);
    expect(textes().first, 'ligne 1 ligne 2');
    expect(textes().last.length, lessThanOrEqualTo(160));
    expect(textes().last, endsWith('…'));
  });

  test("le même écran deux fois de suite ne compte qu'une", () {
    FilActions.ecranOuvert('/rooms');
    FilActions.ecranOuvert('/rooms');
    FilActions.ecranOuvert('/pos');
    expect(textes(), ['/rooms', '/pos']);
    expect(FilActions.ecran, '/pos');
  });

  test('connexion et déconnexion notées une seule fois', () {
    FilActions.utilisateur('recep', 'Réception');
    FilActions.utilisateur('recep', 'Réception');
    FilActions.utilisateur(null, null);
    expect(textes(), ['connexion de recep (Réception)', 'déconnexion']);
  });

  test('le résumé dit qui, où, l\'état du poste, puis les actions dans l\'ordre',
      () {
    FilActions.sonde('Réseau', () => 'hors ligne depuis 3 min');
    FilActions.sonde('Panne', () => throw StateError('sonde cassée'));
    FilActions.utilisateur('recep', 'Réception');
    FilActions.ecranOuvert('/rooms');
    FilActions.noter('opération', 'arrivee chambre(s) 15 : demandée');
    final r = FilActions.resume();
    expect(r, contains('Utilisateur : recep (Réception)'));
    expect(r, contains('Écran : /rooms'));
    expect(r, contains('Réseau : hors ligne depuis 3 min'));
    expect(r, contains('Panne : ?'), reason: 'une sonde cassée ne casse rien');
    final actions = r.substring(r.indexOf('── Dernières actions'));
    final i1 = actions.indexOf('connexion de recep');
    final i2 = actions.indexOf('/rooms');
    final i3 = actions.indexOf('chambre(s) 15');
    expect(i1, greaterThan(0));
    expect(i1 < i2 && i2 < i3, isTrue, reason: 'de la plus ancienne à la plus récente');
  });

  test('fil vide : le résumé le dit', () {
    expect(FilActions.resume(), contains('(aucune)'));
    expect(FilActions.resume(), contains('Utilisateur : personne'));
  });

  group('opérations de chambre', () {
    late ConnexionService cx;
    setUp(() => cx = ConnexionService(envoyer: (_) async {}));

    test("accord du serveur puis échec ici : le fil montre où ça s'arrête",
        () async {
      final db = newTestDb();
      await SessionServeur.ouvrir(db, 'recep', 'jeton');
      final ops = OperationsService(db,
          appel: (type, payload, opId, jeton) async => {'status': 'ok'},
          connexion: cx);
      await expectLater(
          ops.executer<void>(
            type: 'arrivee',
            payload: const {},
            libelle: 'Arrivée 15',
            chambres: const ['15'],
            appliquer: () async =>
                throw StateError('Chambre 15 introuvable sur ce poste'),
          ),
          throwsStateError);
      expect(textes(), [
        'arrivee chambre(s) 15 : demandée au serveur',
        'arrivee chambre(s) 15 : accord du serveur, application ici…',
        'arrivee chambre(s) 15 : échec (Bad state: Chambre 15 introuvable sur ce poste)',
      ]);
      await db.close();
    });

    test('refus du serveur noté avec son motif', () async {
      final db = newTestDb();
      await SessionServeur.ouvrir(db, 'recep', 'jeton');
      final ops = OperationsService(db,
          appel: (type, payload, opId, jeton) async =>
              {'status': 'refuse', 'motif': 'CHAMBRE_OCCUPEE', 'chambre': '15'},
          connexion: cx);
      await expectLater(
          ops.executer<void>(
              type: 'arrivee',
              payload: const {},
              libelle: 'Arrivée 15',
              chambres: const ['15'],
              appliquer: () async {}),
          throwsA(isA<OperationRefusee>()));
      expect(textes().last, startsWith('arrivee chambre(s) 15 : refusée ('));
      await db.close();
    });

    test('coupure : le relais hors ligne est noté', () async {
      final db = newTestDb();
      await SessionServeur.ouvrir(db, 'recep', 'jeton');
      final ops = OperationsService(db,
          appel: (type, payload, opId, jeton) async =>
              throw Exception('SocketException: Failed host lookup'),
          connexion: cx);
      await ops.executer<void>(
          type: 'statut',
          payload: const {},
          libelle: 'Nettoyage 15',
          appliquer: () async {});
      expect(
          textes(),
          containsAllInOrder([
            'statut : demandée au serveur',
            'coupure : le serveur ne répond plus',
            'statut : hors ligne, appliquée ici et notée au journal',
          ]));
      await db.close();
    });
  });
}
