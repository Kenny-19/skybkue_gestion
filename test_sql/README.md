# Tests des scripts SQL

Les fonctions SQL de Supabase portent une bonne part de la logique
(chambres, stock, droits). Ces tests les exécutent dans un **vrai
PostgreSQL** (PGlite, qui tourne dans Node), avec des données fabriquées,
**sans jamais toucher au serveur de production**.

```powershell
cd test_sql
npm install   # une seule fois
npm test
```

À lancer avant d'exécuter un nouveau script dans Supabase. Chaque test
crée seulement les tables et colonnes que le script lit.

- `fermees.test.mjs` : `sql/2026_12_tables_fermees.sql` (session exigée)
- `bilan.test.mjs` : `sql/2026_12_bilan_du_matin.sql` (e-mail de 7 h 05)

Limite : pas de pgcrypto ni de pg_cron dans PGlite. `digest()` est imité
avec `sha256()`, et la planification n'est pas testée.
