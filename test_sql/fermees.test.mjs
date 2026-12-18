import { PGlite } from '@electric-sql/pglite';
import { readFileSync } from 'node:fs';

const db = new PGlite();
await db.exec(`
  create role anon; create role authenticated;
  grant usage on schema public to anon, authenticated;
  -- pgcrypto absent de PGlite : même empreinte avec sha256() intégré.
  create schema extensions;
  create function extensions.digest(t text, algo text) returns bytea
    language sql immutable as $$ select sha256(convert_to(t, 'UTF8')) $$;

  create table public.app_users (id serial primary key, login text, full_name text, role smallint,
    active boolean, created_at timestamptz default now(), last_login timestamptz, password_hash text);
  create table public.app_sessions (jeton_hash text primary key, login text not null, poste text,
    cree_le timestamptz default now(), expire_le timestamptz not null, dernier_usage timestamptz default now());
  create table public.app_portal_sessions (token text primary key, login text, role smallint,
    origine text, expire_le timestamptz not null);
  create view public.app_users_public as
    select id, login, full_name, role, active, created_at, last_login from public.app_users;

  create table public.mirror_sales (id bigint primary key, note text);
  create table public.mirror_articles (id bigint primary key, name text);
  create table public.sent_reports (id bigserial primary key, name text);
  create table public.error_logs (id bigserial primary key, message text not null, poste text);
  -- Comme Supabase : anon a tous les droits sur les tables, la RLS décide.
  grant all on all tables in schema public to anon, authenticated;
  grant all on all sequences in schema public to anon, authenticated;
  alter table public.mirror_sales disable row level security;
  -- Une ancienne politique « tout passe », à retirer.
  alter table public.sent_reports enable row level security;
  create policy vieux_tout on public.sent_reports for all to anon using (true) with check (true);

  insert into app_users (login, full_name, role, active) values ('recep', 'Réception', 3, true),
    ('parti', 'Ancien', 2, false);
  insert into app_sessions values
    (encode(sha256('jeton-ok'::bytea), 'hex'), 'recep', null, now(), now() + interval '1 day', now()),
    (encode(sha256('jeton-perime'::bytea), 'hex'), 'recep', null, now(), now() - interval '1 day', now()),
    (encode(sha256('jeton-parti'::bytea), 'hex'), 'parti', null, now(), now() + interval '1 day', now());
  insert into app_portal_sessions values ('portail-ok', 'pamela', 0, 'site', now() + interval '1 hour');
  insert into mirror_sales values (1, 'vente');
  insert into mirror_articles values (1, 'Sprite');
  insert into sent_reports (name) values ('rapport');
`);

await db.exec(readFileSync(new URL('../sql/2026_12_tables_fermees.sql', import.meta.url), 'utf8'));

let echecs = 0;
const verifier = (nom, ok, detail) => {
  console.log(`${ok ? 'OK  ' : 'ÉCHEC'} ${nom}${ok ? '' : '\n      ' + JSON.stringify(detail)}`);
  if (!ok) echecs++;
};
// Une requête « comme PostgREST » : rôle anon, en-têtes de la requête.
const enAnon = async (jeton, sql) => {
  const h = jeton ? JSON.stringify({ 'x-bs-session': jeton }) : '{}';
  try {
    await db.exec(`reset role; set request.headers = '${h}'; set role anon;`);
    const r = await db.query(sql);
    return { ok: true, n: r.rows.length, rows: r.rows, affected: r.affectedRows };
  } catch (e) {
    return { ok: false, err: e.message };
  } finally {
    await db.exec('reset role;');
  }
};

// Interrupteur à false : rien ne change.
let r = await enAnon(null, 'select * from mirror_sales');
verifier('exiger = false : lecture sans session toujours possible', r.ok && r.n === 1, r);
r = await enAnon(null, 'select * from app_users_public');
verifier('exiger = false : liste des comptes toujours lisible', r.ok && r.n === 2, r);
const pols = (await db.query(`select policyname from pg_policies where tablename = 'sent_reports'`)).rows;
verifier('ancienne politique « tout passe » retirée', pols.length === 1 && pols[0].policyname === 'bs_session', pols);

// Bascule.
await db.exec(`update app_reglages_securite set exiger = true`);

r = await enAnon(null, 'select * from mirror_sales');
verifier('sans session : la lecture ÉCHOUE (pas de liste vide)', !r.ok && /SESSION_REQUISE/.test(r.err), r);
r = await enAnon('jeton-ok', 'select * from mirror_sales');
verifier("session de l'app valide : lecture OK", r.ok && r.n === 1, r);
r = await enAnon('portail-ok', 'select * from mirror_articles');
verifier('session du site de Pamela : lecture OK', r.ok && r.n === 1, r);
r = await enAnon('jeton-perime', 'select * from mirror_sales');
verifier('session expirée : refusée', !r.ok && /SESSION_REQUISE/.test(r.err), r);
r = await enAnon('jeton-parti', 'select * from mirror_sales');
verifier('session d\'un compte désactivé : refusée', !r.ok && /SESSION_REQUISE/.test(r.err), r);
r = await enAnon('n-importe-quoi', 'select * from mirror_sales');
verifier('jeton inventé : refusé', !r.ok && /SESSION_REQUISE/.test(r.err), r);
r = await enAnon(null, `insert into mirror_sales values (2, 'pirate')`);
verifier('sans session : écriture refusée', !r.ok, r);
r = await enAnon(null, `delete from sent_reports`);
verifier('sans session : effacement des rapports refusé', !r.ok || r.affected === 0, r);
r = await enAnon('jeton-ok', `insert into mirror_sales values (3, 'vente app')`);
verifier("avec session : l'app écrit", r.ok, r);
r = await enAnon('jeton-ok', `delete from mirror_sales where id = 3`);
verifier("avec session : l'app efface (chambre retirée…)", r.ok && r.affected === 1, r);

r = await enAnon(null, `insert into error_logs (message, poste) values ('plantage', 'A')`);
verifier('journal d\'erreurs : dépôt sans session possible', r.ok, r);
r = await enAnon('jeton-ok', 'select * from error_logs');
verifier('journal d\'erreurs : jamais relu avec la clé anon', !r.ok && /permission denied/.test(r.err), r);

r = await enAnon(null, 'select * from app_users_public');
verifier('liste des comptes sans session : refusée', !r.ok && /SESSION_REQUISE/.test(r.err), r);
r = await enAnon('jeton-ok', 'select * from app_users_public');
verifier('liste des comptes avec session : OK, sans hachage',
  r.ok && r.n === 2 && !('password_hash' in r.rows[0]), r);

// Retour arrière.
await db.exec(`update app_reglages_securite set exiger = false`);
r = await enAnon(null, 'select * from mirror_sales');
verifier('retour arrière immédiat (exiger = false)', r.ok, r);

await db.exec(readFileSync(new URL('../sql/2026_12_tables_fermees.sql', import.meta.url), 'utf8'));
const ex = (await db.query(`select exiger from app_reglages_securite`)).rows[0].exiger;
verifier('script rejouable, sans rebasculer l\'interrupteur', ex === false, ex);

console.log(echecs ? `\n${echecs} échec(s)` : '\nTout passe.');
process.exit(echecs ? 1 : 0);
