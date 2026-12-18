import { PGlite } from '@electric-sql/pglite';
import { readFileSync } from 'node:fs';

const sqlFile = new URL('../sql/2026_12_bilan_du_matin.sql', import.meta.url);
const db = new PGlite();

// Schéma minimal : seulement les colonnes lues par le bilan.
await db.exec(`
  create role anon; create role authenticated;
  create table public.mirror_sales (id bigint primary key, sold_at timestamptz not null,
    location smallint not null default 0, on_credit boolean not null default false);
  create table public.mirror_stays (id bigint primary key, checkout_at timestamptz not null,
    doublon_de bigint);
  create table public.app_operations (op_id text primary key, type text not null,
    login text, poste text, resultat jsonb not null, recu_le timestamptz not null default now());
  create table public.mirror_rooms (number text primary key, status smallint not null default 0,
    current_guest text, checkout_date timestamptz);
  create table public.app_postes (nom text primary key, version text,
    derniere_vue timestamptz not null default now(), ventes_en_attente int not null default 0,
    stock_en_attente int not null default 0);
  create table public.error_logs (id bigserial primary key, message text not null, stack text,
    context text, app_version text, platform text, occurred_at timestamptz not null default now(),
    poste text);
  create table public.app_coupures (id bigserial primary key, poste text not null,
    debut timestamptz not null, fin timestamptz not null,
    duree_s integer generated always as (extract(epoch from (fin - debut))::integer) stored);
  create table public.app_controles_stock (id bigserial primary key,
    fait_le timestamptz not null default now(), nb int not null, anomalies jsonb not null,
    resume text not null);
`);

await db.exec(readFileSync(sqlFile, 'utf8'));

const bilan = async (envoyer = false) =>
  (await db.query(`select public.bs_bilan_du_matin($1) as b`, [envoyer])).rows[0].b;
const types = (b) => b.alertes.map((a) => a.type).sort();
let echecs = 0;
const verifier = (nom, ok, detail) => {
  console.log(`${ok ? 'OK  ' : 'ÉCHEC'} ${nom}${ok ? '' : '\n      ' + JSON.stringify(detail)}`);
  if (!ok) echecs++;
};

// 1. Base vide.
let b = await bilan();
verifier('base vide : aucune vente + contrôle stock absent',
  JSON.stringify(types(b)) === JSON.stringify(['aucune_vente', 'controle_stock_absent']), types(b));

// 2. Une journée chargée.
const H = `(date_trunc('day', now() at time zone 'Africa/Lubumbashi') at time zone 'Africa/Lubumbashi' - interval '12 hours')`;
await db.exec(`
  insert into mirror_sales values (1, ${H}, 0, false), (2, ${H}, 0, false), (3, ${H}, 2, true),
    (4, now() - interval '3 days', 1, false);
  insert into app_operations (op_id, type, resultat, recu_le) values
    ('a1', 'arrivee', '{"status":"ok"}', ${H}),
    ('d1', 'depart',  '{"status":"ok"}', ${H}),
    ('d2', 'depart',  '{"status":"ok"}', ${H}),
    ('d3', 'depart',  '{"status":"ok"}', ${H}),
    ('r1', 'arrivee', '{"status":"refuse","motif":"CHAMBRE_OCCUPEE"}', ${H});
  insert into mirror_stays values (10, ${H}, null), (11, ${H}, 10);
  insert into mirror_rooms values ('101', 1, 'Jean K.', now() - interval '2 days'),
    ('102', 1, 'Marie T.', now() + interval '1 day'), ('103', 0, null, null);
  insert into app_postes values ('DESKTOP-A', '0.0.39', now() - interval '1 hour', 2, 0),
    ('LAPTOP-B', '0.0.38', now() - interval '2 days', 0, 0),
    ('VIEUX-C', '0.0.30', now() - interval '30 days', 0, 0);
  insert into error_logs (message, context, poste, occurred_at) values
    (E'Exception: réseau\\nstack', 'synchro', 'DESKTOP-A', ${H}),
    (E'Exception: réseau\\nstack', 'synchro', 'DESKTOP-A', ${H}),
    ('Autre', 'caisse', 'DESKTOP-A', ${H}),
    ('Bilan ancien', 'x', 'SERVEUR', ${H});
  insert into app_coupures (poste, debut, fin) values
    ('DESKTOP-A', ${H}, ${H} + interval '5 minutes'),
    ('DESKTOP-A', ${H} + interval '1 hour', ${H} + interval '1 hour 20 minutes');
  insert into app_controles_stock (nb, anomalies, resume) values (0, '[]', 'Stock : tout est en ordre.');
`);
b = await bilan();
const attendu = ['depart_depasse', 'departs_sans_facture', 'envois_en_attente',
  'operations_refusees', 'poste_en_retard', 'poste_muet'];
verifier('journée chargée : les 6 alertes attendues',
  JSON.stringify(types(b)) === JSON.stringify(attendu), types(b));
verifier('départs : 3 pour 1 facture (doublon ignoré)',
  b.alertes.some((a) => a.type === 'departs_sans_facture' && a.departs === 3 && a.factures === 1), b.alertes);
verifier('le vieux poste (30 jours) est ignoré', !b.texte.includes('VIEUX-C'), b.texte);
verifier('la chambre au départ dépassé est nommée', b.texte.includes('chambre 101, Jean K.'), b.texte);
verifier('la chambre 102 (départ demain) n\'est pas citée', !b.texte.includes('102'), b.texte);
verifier('ventes comptées par lieu', b.texte.includes('2 au restaurant, 0 en terrasse, 1 à l\'hôtel (dont 1 à crédit)'), b.texte);
verifier('erreurs du serveur exclues', b.texte.includes('Erreurs remontées par les postes : 3'), b.texte);
verifier('erreurs regroupées par première ligne', b.texte.includes('2 × DESKTOP-A (synchro) : Exception: réseau'), b.texte);
verifier('coupures résumées', b.texte.includes('Coupures internet DESKTOP-A : 2, 25 min au total (la plus longue : 20 min)'), b.texte);
verifier('contrôle stock OK repris en info', b.texte.includes('Stock : tout est en ordre.'), b.texte);
verifier('titre avec le nombre de points', /⚠ Bilan du \d\d\/\d\d\/\d{4} : 6 point\(s\)/.test(b.titre), b.titre);

// 3. Envoi : une ligne error_logs « bilan », gardée dans app_bilans.
const avant = (await db.query(`select count(*)::int n from error_logs where platform = 'bilan'`)).rows[0].n;
await bilan(true);
const apres = (await db.query(`select count(*)::int n, max(context) c, max(poste) p from error_logs where platform = 'bilan'`)).rows[0];
verifier('envoi : une ligne error_logs plateforme bilan, poste SERVEUR',
  apres.n === avant + 1 && apres.p === 'SERVEUR' && apres.c.startsWith('⚠ Bilan'), apres);
const nbBilans = (await db.query(`select count(*)::int n from app_bilans`)).rows[0].n;
verifier('chaque bilan est gardé dans app_bilans', nbBilans === 3, nbBilans);

// 4. Hôtel silencieux.
await db.exec(`delete from mirror_stays;`);
b = await bilan();
verifier('hôtel silencieux détecté', types(b).includes('hotel_silencieux'), types(b));

// 5. Tout va bien.
await db.exec(`
  delete from app_operations; delete from mirror_rooms; delete from error_logs;
  update app_postes set version = '0.0.39', derniere_vue = now(), ventes_en_attente = 0;
`);
b = await bilan();
verifier('tout va bien : aucune alerte, titre ✅', b.nb === 0 && b.titre.startsWith('✅'), b);
console.log('\n--- Exemple de texte ---\n' + b.texte);

// 6. Rejouable.
await db.exec(readFileSync(sqlFile, 'utf8'));
verifier('script rejouable', true);

console.log(echecs ? `\n${echecs} échec(s)` : '\nTout passe.');
process.exit(echecs ? 1 : 0);
