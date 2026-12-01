import 'package:blue_sky/data/database.dart';
import 'package:blue_sky/services/stock_service.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

// Le défaut du 24 novembre (Sprite) : la gérante saisit 14 dans la fiche,
// le serveur enregistre 0, et à la relecture suivante le poste affiche 0 —
// « le serveur est vide ».
//
// Cause : le poste envoyait l'ÉCART contre SA quantité (14 − 0 = +14) à un
// serveur qui était à −14, après 22 appuis rapides sur « − » partis tous
// en même temps. Ces tests rejouent la scène contre un faux serveur qui
// se comporte comme les fonctions SQL (bs_stock_gerer / bs_stock_fixer).

/// Faux serveur : une quantité par article, un journal, des appels lents.
class _Serveur {
  final qte = <String, int>{};
  final journal = <String, int>{};
  var appels = 0;

  Future<dynamic> gerer(StockMove m, String uid) async {
    appels++;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (journal.containsKey(m.opId)) {
      return {'status': 'deja_applique', 'stock_qty': qte[uid]};
    }
    final q = qte[uid] ?? 0;
    if (m.delta < 0 && q + m.delta < 0) {
      throw Exception('STOCK_NEGATIF: il en reste $q sur le serveur');
    }
    journal[m.opId] = m.delta;
    qte[uid] = q + m.delta;
    return {'status': 'applique', 'stock_qty': qte[uid]};
  }

  Future<dynamic> fixer(
      String opId, String uid, int quantite, String reason) async {
    appels++;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final q = qte[uid] ?? 0;
    final ecart = quantite - q;
    if (ecart != 0) journal[opId] = ecart;
    qte[uid] = quantite;
    return {'status': 'applique', 'stock_qty': quantite, 'delta': ecart};
  }
}

void main() {
  late AppDatabase db;
  late Article sprite;
  late _Serveur serveur;
  late StockService svc;

  Future<int> local() async =>
      (await (db.select(db.articles)..where((a) => a.id.equals(sprite.id)))
              .getSingle())
          .stockQty;

  setUp(() async {
    db = newTestDb();
    await semerCatalogueDeTest(db);
    sprite = (await db.select(db.articles).get()).first;
    await (db.update(db.articles)..where((a) => a.id.equals(sprite.id))).write(
        const ArticlesCompanion(stockQty: Value(8), uid: Value('uid-sprite')));
    sprite = (await (db.select(db.articles)
          ..where((a) => a.id.equals(sprite.id)))
        .getSingle());
    serveur = _Serveur()..qte['uid-sprite'] = 8;
    svc = StockService(db,
        envoyer: serveur.gerer,
        fixer: serveur.fixer,
        pousserArticle: (_) async {});
  });
  tearDown(() => db.close());

  test('22 appuis rapides sur « − » : un par un, jamais sous zéro', () async {
    final appuis = [
      for (var i = 0; i < 22; i++)
        svc
            .ajusterEnLigne(
                articleId: sprite.id, delta: -1, reason: 'ajustement')
            .then((_) => true, onError: (_) => false),
    ];
    final ok = await Future.wait(appuis);
    expect(ok.where((x) => x).length, 8, reason: 'il n\'y en avait que 8');
    expect(serveur.qte['uid-sprite'], 0, reason: 'avant : −14');
    expect(await local(), 0, reason: 'le poste et le serveur disent pareil');
  });

  test('la scène du 24/11 : saisi 14, le serveur garde 14', () async {
    // Le serveur est en retard ou en avance sur le poste : peu importe.
    serveur.qte['uid-sprite'] = -14;
    await svc.corrigerEnLigne(articleId: sprite.id, quantite: 14);
    expect(serveur.qte['uid-sprite'], 14, reason: 'avant le correctif : 0');
    expect(await local(), 14);
    final mvt = (await db.select(db.stockMoves).get()).single;
    expect(mvt.delta, 28, reason: "l'écart calculé par le SERVEUR");
    expect(mvt.sentAt, isNotNull);
  });

  test('quantité déjà juste : rien au journal', () async {
    await svc.corrigerEnLigne(articleId: sprite.id, quantite: 8);
    expect(serveur.journal, isEmpty);
    expect(await db.select(db.stockMoves).get(), isEmpty);
  });

  test(
      'une vente pas encore partie bloque la correction (sinon comptée deux fois)',
      () async {
    final coupe = StockService(db,
        envoyer: (m, uid) async => throw Exception('SocketException: coupure'),
        fixer: serveur.fixer);
    await coupe.declarer(articleId: sprite.id, delta: -2, reason: 'vente');
    await expectLater(coupe.corrigerEnLigne(articleId: sprite.id, quantite: 5),
        throwsA(isA<StockEnAttente>()));
    expect(serveur.qte['uid-sprite'], 8, reason: 'rien envoyé');
  });

  test('la vente en attente part d\'abord, puis la correction', () async {
    final enPanne = StockService(db,
        envoyer: (m, uid) async => throw Exception('SocketException: coupure'));
    await enPanne.declarer(articleId: sprite.id, delta: -2, reason: 'vente');
    // Retour du réseau : la correction pousse d'abord la vente.
    await svc.corrigerEnLigne(articleId: sprite.id, quantite: 5);
    expect(serveur.qte['uid-sprite'], 5);
    expect(serveur.journal.values, containsAll([-2, -1]),
        reason: 'vente −2 (8→6), puis écart −1 (6→5)');
    expect(await local(), 5);
  });

  test('ravitaillement : la quantité locale vient de la réponse du serveur',
      () async {
    // Le poste croyait 8, le serveur avait 3 (ventes d'un autre poste).
    serveur.qte['uid-sprite'] = 3;
    await svc.ajusterEnLigne(
        articleId: sprite.id, delta: 24, reason: 'ravitaillement');
    expect(serveur.qte['uid-sprite'], 27);
    expect(await local(), 27, reason: 'avant : 8 + 24 = 32 sur le poste');
  });

  test('quantité comptée négative : refusée', () async {
    await expectLater(svc.corrigerEnLigne(articleId: sprite.id, quantite: -1),
        throwsA(isA<StockRefus>()));
    expect(serveur.appels, 0);
  });
}
