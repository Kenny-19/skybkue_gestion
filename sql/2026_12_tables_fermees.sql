-- ═══════════════════════════════════════════════════════════════════════
-- TABLES FERMÉES — plus de lecture ni d'écriture sans session
-- ═══════════════════════════════════════════════════════════════════════
--
-- À exécuter dans Supabase → SQL Editor. Rejouable sans risque.
--
-- Le problème
-- -----------
-- La protection par ligne (RLS) était DÉSACTIVÉE sur les tables miroir
-- (ventes, lignes, articles, chambres, séjours, clients, payeurs,
-- réservations), sur les rapports envoyés, les demandes de ravitaillement
-- et les abonnements push. La clé anon suffisait donc pour tout lire,
-- modifier ou effacer. Or cette clé n'est pas un secret : elle est dans
-- l'exécutable, dans le site de Pamela (config.js) et dans le dépôt.
--
-- La correction
-- -------------
-- Chaque requête doit présenter une SESSION valide dans l'en-tête
-- `x-bs-session` :
--   * l'application envoie la session serveur obtenue à la connexion en
--     ligne (bs_app_connexion, table app_sessions) ;
--   * le site de Pamela envoie celle de bs_session_ouvrir
--     (app_portal_sessions).
-- Sans session valide, la requête ÉCHOUE (erreur SESSION_REQUISE). Elle
-- ne renvoie jamais une liste vide : une liste vide prise au mot ferait
-- croire à un poste que le serveur n'a plus rien.
--
-- Mise en service en DEUX TEMPS
-- -----------------------------
-- 1. Ce script pose tout, mais l'interrupteur `exiger` reste à FALSE :
--    rien ne change pour les postes, la RLS laisse tout passer.
-- 2. Quand TOUS les postes sont en 0.0.39 ou plus (requête de contrôle
--    en bas) et que le site de Pamela est redéployé, on bascule :
--        update public.app_reglages_securite set exiger = true;
--    Retour arrière immédiat si besoin :
--        update public.app_reglages_securite set exiger = false;
--
-- Ce qui n'est PAS couvert ici
-- ----------------------------
--   * les fichiers (buckets backups / reports) : point 3 de l'analyse ;
--   * les fonctions bs_* déjà ouvertes à anon : elles vérifient elles-
--     mêmes l'appelant, ou sont traitées à part.

-- ── 1. L'interrupteur ──────────────────────────────────────────────────
create table if not exists public.app_reglages_securite (
  id      boolean primary key default true check (id),  -- une seule ligne
  exiger  boolean     not null default false,
  modifie timestamptz not null default now()
);
insert into public.app_reglages_securite (id) values (true)
on conflict (id) do nothing;
alter table public.app_reglages_securite enable row level security;
revoke all on public.app_reglages_securite from anon, authenticated;

-- ── 2. La vérification ─────────────────────────────────────────────────
-- Lit l'en-tête `x-bs-session` de la requête en cours. Renvoie TRUE si la
-- session est valide (ou si l'interrupteur est à false) ; LÈVE une erreur
-- sinon. Ne modifie rien : elle sert aussi aux lectures, qui tournent en
-- transaction lecture seule.
create or replace function public.bs_requete_autorisee()
returns boolean
language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_exiger  boolean;
  v_jeton   text;
begin
  select exiger into v_exiger from public.app_reglages_securite where id;
  if not coalesce(v_exiger, false) then
    return true;
  end if;

  v_jeton := nullif(
    coalesce(current_setting('request.headers', true), '{}')::json
      ->> 'x-bs-session', '');

  if v_jeton is not null then
    -- Session de l'application (le serveur n'en garde que l'empreinte),
    -- d'un compte toujours actif.
    if exists (
      select 1
        from public.app_sessions s
        join public.app_users u on lower(u.login) = lower(s.login)
       where s.jeton_hash = encode(extensions.digest(v_jeton, 'sha256'), 'hex')
         and s.expire_le > now()
         and u.active
    ) then
      return true;
    end if;
    -- Session du site de Pamela.
    if exists (
      select 1 from public.app_portal_sessions p
       where p.token = v_jeton and p.expire_le > now()
    ) then
      return true;
    end if;
  end if;

  raise exception 'SESSION_REQUISE'
    using errcode = '42501',
          hint = 'Se reconnecter en ligne pour obtenir une nouvelle session.';
end;
$$;

-- Les politiques s'évaluent avec les droits de l'appelant : anon doit
-- pouvoir exécuter la fonction. Elle ne révèle rien d'autre que « oui »
-- ou « non » pour un jeton de 256 bits.
revoke execute on function public.bs_requete_autorisee() from public;
grant execute on function public.bs_requete_autorisee() to anon, authenticated;

-- ── 3. Les tables partagées : session exigée pour tout ─────────────────
-- Toutes les anciennes politiques de ces tables sont retirées (certaines
-- laissaient tout passer, `using (true)`), puis une seule est posée.
-- `(select …)` : la vérification se fait une fois par requête, pas une
-- fois par ligne.
do $$
declare
  t   text;
  pol record;
begin
  foreach t in array array[
    'mirror_articles', 'mirror_rooms', 'mirror_users',
    'mirror_sales', 'mirror_sale_lines',
    'mirror_clients', 'mirror_payers',
    'mirror_reservations', 'mirror_reservation_rooms',
    'mirror_stays', 'mirror_stay_rooms',
    'sent_reports', 'supply_requests',
    'push_subscriptions', 'push_alert_state'
  ] loop
    if to_regclass('public.' || t) is null then
      raise notice 'Table absente, ignorée : %', t;
      continue;
    end if;
    for pol in
      select policyname from pg_policies
       where schemaname = 'public' and tablename = t
    loop
      execute format('drop policy %I on public.%I', pol.policyname, t);
    end loop;
    execute format('alter table public.%I enable row level security', t);
    execute format(
      'create policy bs_session on public.%I for all to anon, authenticated '
      'using ((select public.bs_requete_autorisee())) '
      'with check ((select public.bs_requete_autorisee()))', t);
  end loop;
end $$;

-- ── 4. Le journal d'erreurs : dépôt seul ───────────────────────────────
-- L'application doit pouvoir signaler une erreur même sans session (écran
-- de connexion, poste neuf). Mais personne ne relit le journal avec la
-- clé anon : les messages peuvent contenir des noms, des montants.
do $$
declare pol record;
begin
  if to_regclass('public.error_logs') is null then
    raise notice 'Table absente, ignorée : error_logs';
    return;
  end if;
  for pol in
    select policyname from pg_policies
     where schemaname = 'public' and tablename = 'error_logs'
  loop
    execute format('drop policy %I on public.error_logs', pol.policyname);
  end loop;
  alter table public.error_logs enable row level security;
  revoke all on public.error_logs from anon, authenticated;
  grant insert on public.error_logs to anon, authenticated;
  create policy error_logs_depot on public.error_logs
    for insert to anon, authenticated with check (true);
end $$;
-- La séquence de l'id, si la colonne en a une, doit rester utilisable.
do $$
declare s text;
begin
  s := pg_get_serial_sequence('public.error_logs', 'id');
  if s is not null then
    execute format('grant usage on sequence %s to anon, authenticated', s);
  end if;
end $$;

-- ── 5. La liste des comptes ────────────────────────────────────────────
-- La vue s'exécute avec les droits de son propriétaire : la RLS ne la
-- protège pas. Elle exige donc la session elle-même.
create or replace view public.app_users_public as
  select id, login, full_name, role, active, created_at, last_login
  from public.app_users
  where (select public.bs_requete_autorisee());
-- Droits du propriétaire (lit app_users, fermée à anon) : comme avant.
do $$
begin
  execute 'alter view public.app_users_public set (security_invoker = off)';
exception when others then null;  -- option absente avant PG 15
end $$;
grant select on public.app_users_public to anon, authenticated;

notify pgrst, 'reload schema';

-- ═══════════════════════════════════════════════════════════════════════
-- CONTRÔLES
-- ═══════════════════════════════════════════════════════════════════════
--
-- a) Plus aucune table publique sans RLS (doit ne rien renvoyer, ou
--    seulement des tables sans aucun droit pour anon) :
--
--   select c.relname
--     from pg_class c join pg_namespace n on n.oid = c.relnamespace
--    where n.nspname = 'public' and c.relkind = 'r'
--      and not c.relrowsecurity
--      and has_table_privilege('anon', c.oid, 'select');
--
-- b) Avant de basculer : version de chaque poste. Tous doivent être en
--    0.0.39 ou plus (un poste plus ancien n'envoie pas la session et ne
--    pourrait plus synchroniser) :
--
--   select * from public.app_postes order by 1;
--
-- c) Bascule, puis test SANS session (doit échouer avec SESSION_REQUISE).
--    Avec PowerShell, depuis n'importe quel PC :
--
--     Invoke-RestMethod "https://<projet>.supabase.co/rest/v1/mirror_sales?limit=1" `
--       -Headers @{ apikey = "<clé anon>"; Authorization = "Bearer <clé anon>" }
--
--    Avant : des ventes s'affichent. Après : erreur 401/403 SESSION_REQUISE.
--
-- d) Bascule (étape 2) :
--      update public.app_reglages_securite set exiger = true, modifie = now();
--    Retour arrière :
--      update public.app_reglages_securite set exiger = false, modifie = now();
