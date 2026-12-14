import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/cloud_config.dart';

/// Nom de l'en-tête lu par `bs_requete_autorisee()` côté serveur
/// (sql/2026_12_tables_fermees.sql).
const String kEnTeteSession = 'x-bs-session';

/// Les en-têtes du client avec la session [jeton] (ou sans, si null).
/// Pure, pour être testée sans Supabase.
Map<String, String> enTetesAvecSession(
    Map<String, String> actuels, String? jeton) {
  final h = Map<String, String>.from(actuels)..remove(kEnTeteSession);
  if (jeton != null && jeton.isNotEmpty) h[kEnTeteSession] = jeton;
  return h;
}

/// Pose la session sur le client Supabase : toutes les requêtes suivantes
/// (tables, fonctions, fichiers) la présentent au serveur.
void appliquerSessionAuClient(String? jeton) {
  if (!CloudConfig.isConfigured) return;
  final c = Supabase.instance.client;
  c.headers = enTetesAvecSession(c.headers, jeton);
}
