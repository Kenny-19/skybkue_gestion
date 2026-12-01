import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import '../core/cloud_config.dart';
import '../core/identite.dart';
import '../core/session_serveur.dart';
import '../data/database.dart';
import 'error_reporter.dart';
import 'heartbeat_service.dart';
import 'mirror_service.dart';
import '../core/horloge.dart';

// Mouvements de stock en deltas.
//
// Le poste ne déclare plus un résultat (« stock = 7 ») mais une
// intention (« −3 »). Pourquoi c'est la seule façon correcte :
//
//   Il reste 10 Primus. Le bar en vend 3, la terrasse 4, pendant la même
//   coupure. En absolu, le dernier poste à se reconnecter écrase l'autre
//   et la base annonce 6 alors qu'il en reste 3. En deltas, Postgres
//   applique les deux et arrive à 3 — quel que soit l'ordre d'arrivée.
//
// Contrat serveur : sql/2026_09_stock_deltas.sql.

/// Modification du stock refusée : le serveur n'est pas joignable.
class StockHorsLigne implements Exception {
  const StockHorsLigne();
  @override
  String toString() =>
      "Pas de connexion au serveur : le stock se modifie en ligne "
      "uniquement. Rien n'a été changé.";
}

/// Modification du stock refusée par le serveur : session ou droits.
class StockRefus implements Exception {
  final String message;
  const StockRefus(this.message);
  factory StockRefus.sessionAbsente() => const StockRefus(
      "Ta session serveur n'est pas ouverte sur ce poste : déconnecte-toi "
      "puis reconnecte-toi avec internet pour gérer le stock. Rien n'a été "
      'changé.');
  factory StockRefus.droits() => const StockRefus(
      "Seuls les gérants peuvent modifier le stock. Rien n'a été changé.");
  @override
  String toString() => message;
}

/// Correction refusée : des ventes de cet article n'ont pas encore
/// atteint le serveur. La quantité comptée les inclut déjà (les bouteilles
/// sont sorties) ; les envoyer APRÈS la correction les compterait deux fois.
class StockEnAttente implements Exception {
  const StockEnAttente();
  @override
  String toString() =>
      "Des ventes de cet article n'ont pas encore atteint le serveur. "
      "Réessaie dans un instant, quand la connexion les aura envoyées. "
      "Rien n'a été changé.";
}

/// Envoi d'un mouvement au serveur (remplaçable dans les tests). Peut
/// rendre la réponse du serveur ({stock_qty, …}).
typedef EnvoiMouvement = Future<dynamic> Function(
    StockMove m, String articleUid);

/// Envoi d'une quantité COMPTÉE au serveur (remplaçable dans les tests).
/// Rend la réponse du serveur : {status, stock_qty, delta}.
typedef FixerQuantite = Future<dynamic> Function(
    String opId, String articleUid, int quantite, String reason);

/// Envoi d'une fiche article au serveur, en levant si ça échoue.
typedef PousserArticle = Future<void> Function(int articleId);

class StockService {
  /// La base est INJECTÉE plutôt que prise sur le singleton : sans ça,
  /// un test qui travaille sur une base en mémoire verrait ses
  /// mouvements partir dans la vraie base du poste.
  StockService(this._db,
      {EnvoiMouvement? envoyer,
      PousserArticle? pousserArticle,
      FixerQuantite? fixer})
      : _envoyerTest = envoyer,
        _pousserArticleTest = pousserArticle,
        _fixerTest = fixer;

  /// Pour les tests : remplacent l'appel au serveur.
  final EnvoiMouvement? _envoyerTest;
  final PousserArticle? _pousserArticleTest;
  final FixerQuantite? _fixerTest;

  /// Les modifications de gestion d'un MÊME article passent une par une.
  ///
  /// Le 24 novembre, 22 appuis rapides sur « − » partaient en même temps :
  /// chacun lisait la même quantité locale et écrivait la sienne, si bien
  /// que le poste affichait 0 quand le serveur était à −14. Statique : le
  /// dépôt crée un StockService à chaque appel.
  static final Map<int, Future<void>> _fileParArticle = {};

  static Future<T> _unParUn<T>(int articleId, Future<T> Function() f) {
    final precedent = _fileParArticle[articleId] ?? Future<void>.value();
    final suivant = precedent.catchError((_) {}).then((_) => f());
    final fin = suivant.then<void>((_) {}, onError: (_) {});
    _fileParArticle[articleId] = fin;
    fin.whenComplete(() {
      if (identical(_fileParArticle[articleId], fin)) {
        _fileParArticle.remove(articleId);
      }
    });
    return suivant;
  }

  /// La quantité rendue par le serveur, s'il en a rendu une.
  static int? _qteServeur(dynamic reponse) {
    if (reponse is Map && reponse['stock_qty'] is num) {
      return (reponse['stock_qty'] as num).toInt();
    }
    return null;
  }

  /// Somme des mouvements de cet article pas encore envoyés.
  Future<int> _enAttentePour(int articleId) async {
    final q = _db.selectOnly(_db.stockMoves)
      ..addColumns([_db.stockMoves.delta.sum()])
      ..where(_db.stockMoves.sentAt.isNull() &
          _db.stockMoves.articleId.equals(articleId));
    final r = await q.getSingle();
    return r.read(_db.stockMoves.delta.sum()) ?? 0;
  }

  /// Traduit une erreur d'envoi de gestion en message pour l'écran.
  Future<Never> _echec(Object e) async {
    if (e is StockRefus || e is StockEnAttente) throw e;
    final t = e.toString();
    if (t.contains('SESSION_INVALIDE')) {
      await SessionServeur.oublier(_db);
      throw StockRefus.sessionAbsente();
    }
    if (t.contains('DROITS_INSUFFISANTS')) throw StockRefus.droits();
    if (t.contains('STOCK_NEGATIF')) {
      final m = RegExp(r'il en reste (-?\d+)').firstMatch(t);
      throw StockRefus(m == null
          ? "Le stock ne peut pas passer sous zéro. Rien n'a été changé."
          : "Il n'en reste que ${m.group(1)} sur le serveur : le stock ne "
              "peut pas passer sous zéro. Rien n'a été changé.");
    }
    if (_ressembleAUneCoupure(e) || e is StateError) {
      throw const StockHorsLigne();
    }
    throw e;
  }

  /// Instance de l'application. Les tests construisent la leur.
  static StockService get instance =>
      _instance ??= StockService(AppDatabase.instance);
  static StockService? _instance;

  final AppDatabase _db;

  SupabaseClient? get _client {
    if (!CloudConfig.isConfigured) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  static final _alea = Random.secure();

  /// Identifiant de mouvement, généré AVANT tout envoi.
  ///
  /// C'est lui qui rend l'opération rejouable sans effet : une coupure
  /// juste après l'enregistrement serveur, mais avant l'accusé de
  /// réception, fait renvoyer le poste. Sans cette clé, le stock
  /// bougerait deux fois.
  static String _nouvelOpId() {
    final t = Horloge.maintenant().microsecondsSinceEpoch.toRadixString(36);
    final r = _alea.nextInt(1 << 32).toRadixString(36);
    return '$t-$r';
  }

  /// Enregistre un mouvement et tente de l'envoyer.
  ///
  /// L'écriture locale est TOUJOURS faite, envoi réussi ou non : les
  /// bouteilles sortent du frigo même sans réseau. La caisse n'attend
  /// jamais le serveur — l'envoi part en arrière-plan.
  Future<void> declarer({
    required int articleId,
    required int delta,
    String? reason,
  }) async {
    if (delta == 0) return;
    final opId = _nouvelOpId();

    await _db.transaction(() async {
      // 1. Le fait local : la quantité bouge ici, tout de suite.
      final art = await (_db.select(_db.articles)
            ..where((a) => a.id.equals(articleId)))
          .getSingleOrNull();
      if (art == null) return;
      await (_db.update(_db.articles)..where((a) => a.id.equals(articleId)))
          .write(ArticlesCompanion(stockQty: Value(art.stockQty + delta)));

      // 2. L'intention, mise en file pour le serveur.
      await _db.into(_db.stockMoves).insert(StockMovesCompanion.insert(
            opId: opId,
            articleId: articleId,
            delta: delta,
            reason: Value(reason),
            // Explicite, et surtout PAS le défaut SQL : CURRENT_TIMESTAMP
            // vient de l'horloge du système, celle-là même qui avançait
            // de deux heures. L'heure de référence est la seule à faire
            // foi pour un mouvement qui remonte au serveur.
            occurredAt: Value(Horloge.maintenant()),
          ));
    });

    unawaited(viderLaFile());
  }

  /// Modifie le stock EN LIGNE : le serveur l'applique tout de suite, ou
  /// rien ne change.
  ///
  /// Pour la gestion du stock (ravitaillement, correction, stock initial)
  /// faite par un gérant. Contrairement à une vente, elle n'est jamais
  /// mise en file : une correction d'inventaire faite hors ligne sur un
  /// poste, et envoyée des heures plus tard, est exactement ce qui donnait
  /// « chaque poste avec son stock ». Sans connexion, elle est refusée et
  /// la personne le sait.
  ///
  /// LÈVE [StockHorsLigne] si le serveur n'est pas joignable.
  Future<void> ajusterEnLigne({
    required int articleId,
    required int delta,
    required String reason,
  }) {
    if (delta == 0) return Future.value();
    return _unParUn(
        articleId,
        () => _ajusterEnLigne(
            articleId: articleId, delta: delta, reason: reason));
  }

  Future<void> _ajusterEnLigne({
    required int articleId,
    required int delta,
    required String reason,
  }) async {
    final envoyer = _envoyerTest ?? _gestionServeur();
    if (envoyer == null) throw const StockHorsLigne();
    final article = await (_db.select(_db.articles)
          ..where((a) => a.id.equals(articleId)))
        .getSingleOrNull();
    if (article == null) {
      throw StateError('Article $articleId introuvable sur ce poste');
    }
    final uid = article.uid ?? uidArticle(article.name);
    final opId = _nouvelOpId();
    final mouvement = StockMove(
      opId: opId,
      articleId: articleId,
      delta: delta,
      reason: reason,
      occurredAt: Horloge.maintenant(),
      sentAt: null,
      attempts: 0,
      lastError: null,
    );
    dynamic reponse;
    try {
      try {
        reponse = await envoyer(mouvement, uid);
      } catch (e) {
        if (!e.toString().contains('ARTICLE_INCONNU')) rethrow;
        // Produit encore inconnu du serveur (tout juste créé) : sa fiche
        // d'abord, puis le mouvement.
        await (_pousserArticleTest ??
            MirrorService.pushArticleOrThrow)(articleId);
        reponse = await envoyer(mouvement, uid);
      }
    } catch (e) {
      await _echec(e);
    }
    // Confirmé par le serveur : on l'applique ici, et on le garde au
    // journal comme déjà envoyé. La quantité est celle que le SERVEUR
    // annonce (plus nos ventes pas encore parties) : le poste ne peut plus
    // dériver. Sans réponse chiffrée, on relit la quantité locale dans la
    // transaction — jamais la valeur lue avant l'envoi.
    final serveur = _qteServeur(reponse);
    await _db.transaction(() async {
      final frais = await (_db.select(_db.articles)
            ..where((a) => a.id.equals(articleId)))
          .getSingle();
      final qte = serveur != null
          ? serveur + await _enAttentePour(articleId)
          : frais.stockQty + delta;
      await (_db.update(_db.articles)..where((a) => a.id.equals(articleId)))
          .write(ArticlesCompanion(stockQty: Value(qte)));
      await _db.into(_db.stockMoves).insert(StockMovesCompanion.insert(
            opId: opId,
            articleId: articleId,
            delta: delta,
            reason: Value(reason),
            occurredAt: Value(mouvement.occurredAt),
            sentAt: Value(Horloge.maintenant()),
          ));
    });
  }

  /// Pose la quantité COMPTÉE (inventaire), en ligne uniquement.
  ///
  /// Le poste n'envoie plus d'écart calculé sur SA quantité : il envoie ce
  /// qu'on a compté, et le serveur calcule l'écart contre la sienne. Un
  /// poste en retard sur le serveur ne peut donc plus fausser le stock
  /// (Sprite, 24 novembre : saisi 14, enregistré 0).
  ///
  /// LÈVE [StockHorsLigne] sans connexion, [StockEnAttente] si des ventes
  /// de l'article n'ont pas encore atteint le serveur.
  Future<void> corrigerEnLigne({
    required int articleId,
    required int quantite,
    String reason = 'correction inventaire',
  }) =>
      _unParUn(articleId, () => _corrigerEnLigne(articleId, quantite, reason));

  Future<void> _corrigerEnLigne(
      int articleId, int quantite, String reason) async {
    if (quantite < 0) {
      throw const StockRefus(
          "Une quantité comptée ne peut pas être négative. Rien n'a été "
          'changé.');
    }
    final fixer = _fixerTest ?? _fixerServeur();
    if (fixer == null) throw const StockHorsLigne();
    final article = await (_db.select(_db.articles)
          ..where((a) => a.id.equals(articleId)))
        .getSingleOrNull();
    if (article == null) {
      throw StateError('Article $articleId introuvable sur ce poste');
    }
    // Les ventes déjà faites ici doivent arriver AVANT la correction.
    await viderLaFile();
    if (await _enAttentePour(articleId) != 0) throw const StockEnAttente();

    final uid = article.uid ?? uidArticle(article.name);
    final opId = _nouvelOpId();
    final quand = Horloge.maintenant();
    dynamic reponse;
    try {
      try {
        reponse = await fixer(opId, uid, quantite, reason);
      } catch (e) {
        if (!e.toString().contains('ARTICLE_INCONNU')) rethrow;
        await (_pousserArticleTest ??
            MirrorService.pushArticleOrThrow)(articleId);
        reponse = await fixer(opId, uid, quantite, reason);
      }
    } catch (e) {
      await _echec(e);
    }
    final serveur = _qteServeur(reponse) ?? quantite;
    await _db.transaction(() async {
      final frais = await (_db.select(_db.articles)
            ..where((a) => a.id.equals(articleId)))
          .getSingle();
      final ecart = reponse is Map && reponse['delta'] is num
          ? (reponse['delta'] as num).toInt()
          : serveur - frais.stockQty;
      await (_db.update(_db.articles)..where((a) => a.id.equals(articleId)))
          .write(ArticlesCompanion(stockQty: Value(serveur)));
      if (ecart != 0) {
        await _db.into(_db.stockMoves).insert(StockMovesCompanion.insert(
              opId: opId,
              articleId: articleId,
              delta: ecart,
              reason: Value(reason),
              occurredAt: Value(quand),
              sentAt: Value(Horloge.maintenant()),
            ));
      }
    });
  }

  /// Nombre de mouvements qui n'ont pas encore atteint le serveur.
  Future<int> enAttente() async {
    final q = _db.selectOnly(_db.stockMoves)
      ..addColumns([_db.stockMoves.opId.count()])
      ..where(_db.stockMoves.sentAt.isNull());
    final r = await q.getSingle();
    return r.read(_db.stockMoves.opId.count()) ?? 0;
  }

  bool _occupe = false;

  /// Prochain essai permis, par mouvement qui a déjà échoué plusieurs
  /// fois. En mémoire : un redémarrage retente tout, et c'est voulu.
  final Map<String, DateTime> _prochainEssai = {};

  /// Après [kEchecsAvantEspacement] échecs, un mouvement n'est plus
  /// retenté qu'une fois par [kEspacement].
  static const kEchecsAvantEspacement = 5;
  static const kEspacement = Duration(minutes: 10);

  /// Envoie les mouvements en attente.
  ///
  /// Avant, un mouvement qui avait échoué six fois n'était PLUS JAMAIS
  /// retenté, et la raison restait sur le poste. Or tant qu'un article a
  /// un mouvement en attente, le poste garde sa propre quantité au lieu
  /// de celle du serveur : le 21 novembre 2026, la caisse avait 41
  /// mouvements bloqués, et donc son propre stock. Désormais :
  ///   * aucun mouvement n'est abandonné : espacé, jamais oublié ;
  ///   * les plus récents passent d'abord : un mouvement bloqué ne retarde
  ///     plus les autres ;
  ///   * « article inconnu » : la fiche est envoyée au serveur, puis le
  ///     mouvement est retenté aussitôt ;
  ///   * un blocage durable est SIGNALÉ, avec sa raison.
  ///
  /// Un seul vidangeur à la fois : deux envois concurrents pourraient
  /// rejouer le même mouvement (sans effet grâce à l'op_id, mais inutile).
  Future<void> viderLaFile({DateTime? maintenant}) async {
    if (_occupe) return;
    final envoyer = _envoyerTest ?? _envoiServeur();
    if (envoyer == null) return;
    _occupe = true;
    final now = maintenant ?? Horloge.maintenant();
    try {
      final enAttente = await (_db.select(_db.stockMoves)
            ..where((m) => m.sentAt.isNull())
            ..orderBy([
              (m) => OrderingTerm.asc(m.attempts),
              (m) => OrderingTerm.asc(m.occurredAt),
            ])
            ..limit(200))
          .get();
      for (final m in enAttente) {
        if (m.attempts >= kEchecsAvantEspacement) {
          final prochain = _prochainEssai[m.opId];
          if (prochain != null && now.isBefore(prochain)) continue;
        }
        try {
          final article = await (_db.select(_db.articles)
                ..where((a) => a.id.equals(m.articleId)))
              .getSingleOrNull();
          if (article == null) {
            throw StateError('Article ${m.articleId} introuvable sur ce poste');
          }
          final uid = article.uid ?? uidArticle(article.name);
          try {
            await envoyer(m, uid);
          } catch (e) {
            if (!e.toString().contains('ARTICLE_INCONNU')) rethrow;
            // Le serveur ne connaît pas encore ce produit (créé ici hors
            // ligne, ou renommé) : on lui envoie la fiche, puis on retente.
            await (_pousserArticleTest ??
                MirrorService.pushArticleOrThrow)(article.id);
            await envoyer(m, uid);
          }
          _prochainEssai.remove(m.opId);
          await (_db.update(_db.stockMoves)
                ..where((x) => x.opId.equals(m.opId)))
              .write(StockMovesCompanion(
                  sentAt: Value(Horloge.maintenant()),
                  lastError: const Value(null)));
        } catch (e, st) {
          // Échec : on garde le mouvement et on note pourquoi. Il ne
          // disparaît jamais en silence — c'est du stock réel.
          final tentatives = m.attempts + 1;
          await (_db.update(_db.stockMoves)
                ..where((x) => x.opId.equals(m.opId)))
              .write(StockMovesCompanion(
                  attempts: Value(tentatives), lastError: Value(e.toString())));
          if (tentatives >= kEchecsAvantEspacement) {
            _prochainEssai[m.opId] = now.add(kEspacement);
          }
          // Réseau coupé : rien d'anormal, et inutile d'essayer les
          // suivants maintenant.
          if (_ressembleAUneCoupure(e)) break;
          // Blocage durable : le signaler, avec sa raison. Avant, elle
          // restait sur le poste et personne ne la voyait.
          if (tentatives == kEchecsAvantEspacement || tentatives % 50 == 0) {
            unawaited(ErrorReporter.report(e, st,
                context: 'stock/mouvement bloqué ($tentatives essais)'));
          }
        }
      }
    } catch (e, st) {
      unawaited(ErrorReporter.report(e, st, context: 'stockQueue'));
    } finally {
      _occupe = false;
    }
  }

  /// L'envoi d'un mouvement de GESTION : il présente la session de la
  /// personne connectée, et le serveur vérifie qu'elle est gérant.
  EnvoiMouvement? _gestionServeur() {
    final c = _client;
    if (c == null) return null;
    return (m, uid) async {
      final jeton = SessionServeur.jeton;
      if (jeton == null) throw StockRefus.sessionAbsente();
      return await c.rpc('bs_stock_gerer', params: {
        'p_session': jeton,
        'p_op_id': m.opId,
        'p_article_uid': uid,
        'p_delta': m.delta,
        'p_reason': m.reason,
        'p_poste': HeartbeatService.nomDuPoste,
      }).timeout(const Duration(seconds: 8));
    };
  }

  /// L'envoi d'une quantité comptée : le serveur calcule l'écart.
  FixerQuantite? _fixerServeur() {
    final c = _client;
    if (c == null) return null;
    return (opId, uid, quantite, reason) async {
      final jeton = SessionServeur.jeton;
      if (jeton == null) throw StockRefus.sessionAbsente();
      return await c.rpc('bs_stock_fixer', params: {
        'p_session': jeton,
        'p_op_id': opId,
        'p_article_uid': uid,
        'p_quantite': quantite,
        'p_reason': reason,
        'p_poste': HeartbeatService.nomDuPoste,
      }).timeout(const Duration(seconds: 8));
    };
  }

  /// L'envoi réel d'un mouvement au serveur. Null hors cloud.
  EnvoiMouvement? _envoiServeur() {
    final c = _client;
    if (c == null) return null;
    return (m, uid) => c.rpc('bs_adjust_stock_uid', params: {
          'p_op_id': m.opId,
          'p_article_uid': uid,
          'p_delta': m.delta,
          'p_reason': m.reason,
          // Le poste d'origine : le journal serveur ne le portait pas,
          // impossible de savoir qui avait sorti quoi.
          'p_poste': HeartbeatService.nomDuPoste,
        }).timeout(const Duration(seconds: 8));
  }

  static bool _ressembleAUneCoupure(Object e) {
    final t = e.toString().toLowerCase();
    return t.contains('socket') ||
        t.contains('timeout') ||
        t.contains('timed out') ||
        t.contains('failed host lookup') ||
        t.contains('connection');
  }

  /// Purge les mouvements confirmés depuis plus de trente jours.
  ///
  /// Le journal ne sert qu'à garantir l'envoi ; une fois confirmé, c'est
  /// le serveur qui fait foi. Le garder indéfiniment ferait grossir la
  /// base d'un poste pour rien.
  Future<int> purgerAnciens() async {
    final limite = Horloge.maintenant().subtract(const Duration(days: 30));
    return (_db.delete(_db.stockMoves)
          ..where((m) =>
              m.sentAt.isNotNull() & m.sentAt.isSmallerThanValue(limite)))
        .go();
  }
}
