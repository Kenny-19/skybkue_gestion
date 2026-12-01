-- =====================================================================
-- Contrôle automatique du stock, chaque matin (décembre 2026).
--
-- But : voir un problème de stock AVANT que le personnel ou les clients
-- ne s'en plaignent. Le contrôle tourne sur le serveur, tous les jours à
-- 7 h (Lubumbashi), et cherche quatre choses :
--
--   1. QUANTITÉ ≠ JOURNAL. Depuis la mise en place de ce contrôle, la
--      quantité d'un article ne doit changer QUE par des mouvements du
--      journal. Un écart veut dire qu'on a écrit la quantité « par
--      derrière » (ancienne version, correction manuelle…).
--   2. POSTE EN RETARD. Un poste actif qui garde des ventes ou des
--      mouvements de stock sans réussir à les envoyer, ou qui tourne sur
--      une version plus ancienne que les autres.
--   3. CORRECTIONS ANORMALES (24 h). Rafale de plus de 10 ajustements du
--      même article en 2 minutes (le Sprite du 24 novembre), ou une
--      correction de plus de 48 unités d'un coup.
--   4. STOCK NÉGATIF. Un article suivi passé sous zéro : les ventes ont
--      dépassé ce que le stock annonçait, l'inventaire est à refaire.
--
-- Chaque passage est noté dans `app_controles_stock`. S'il y a quelque
-- chose, une ligne est ajoutée à `error_logs` (poste « SERVEUR ») : le
-- webhook existant envoie alors l'e-mail d'alerte, comme pour une panne.
--
-- À EXÉCUTER dans Supabase → SQL Editor. Rejouable.
-- Pré-requis pour la planification : l'extension pg_cron (Database →
-- Extensions → pg_cron). Sans elle, tout est installé sauf l'horaire, et
-- on peut lancer le contrôle à la main : select public.bs_controle_stock();
-- =====================================================================

begin;

-- ── Historique des contrôles ─────────────────────────────────────────
create table if not exists public.app_controles_stock (
  id         bigserial   primary key,
  fait_le    timestamptz not null default now(),
  nb         int         not null,
  anomalies  jsonb       not null,
  resume     text        not null
);
alter table public.app_controles_stock enable row level security;
revoke all on public.app_controles_stock from anon, authenticated;

-- ── Point de départ du contrôle « quantité = journal » ──────────────
-- Les quantités d'avant le journal (stocks initiaux saisis en dur) ne
-- sont pas comparables : on part de la quantité d'aujourd'hui, et on
-- vérifie ensuite qu'elle ne bouge plus que par le journal.
create table if not exists public.app_stock_reference (
  article_id   integer     primary key,
  quantite     integer     not null,
  depuis       timestamptz not null default now()
);
alter table public.app_stock_reference enable row level security;
revoke all on public.app_stock_reference from anon, authenticated;

-- Pose (ou repose, après un inventaire validé) la référence d'un article
-- ou de tous. Les articles nouveaux reçoivent la leur au premier contrôle.
create or replace function public.bs_stock_reference_poser(p_article integer default null)
returns int
language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  insert into public.app_stock_reference (article_id, quantite, depuis)
  select id, coalesce(stock_qty, 0), now()
    from public.mirror_articles
   where track_stock and (p_article is null or id = p_article)
  on conflict (article_id) do update
     set quantite = excluded.quantite, depuis = excluded.depuis;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ── Le contrôle ──────────────────────────────────────────────────────
create or replace function public.bs_controle_stock()
returns json
language plpgsql security definer set search_path = public as $$
declare
  a        jsonb := '[]'::jsonb;
  r        record;
  v_max    int[];
  v_resume text;
  v_nb     int;
  v_lignes text := '';
begin
  -- Les articles suivis qui n'ont pas encore de référence la reçoivent.
  insert into public.app_stock_reference (article_id, quantite, depuis)
  select m.id, coalesce(m.stock_qty, 0), now()
    from public.mirror_articles m
   where m.track_stock
     and not exists (select 1 from public.app_stock_reference x where x.article_id = m.id);

  -- 1. Quantité ≠ référence + mouvements du journal depuis la référence.
  for r in
    select m.name, m.stock_qty, ref.quantite + coalesce(sum(s.delta), 0) as attendu
      from public.mirror_articles m
      join public.app_stock_reference ref on ref.article_id = m.id
      left join public.app_stock_moves s
             on s.article_id = m.id and s.applied_at > ref.depuis
     where m.track_stock and m.active
     group by m.id, m.name, m.stock_qty, ref.quantite
    having coalesce(m.stock_qty, 0) <> ref.quantite + coalesce(sum(s.delta), 0)
  loop
    a := a || jsonb_build_object('type', 'quantite_hors_journal', 'article', r.name,
              'serveur', r.stock_qty, 'journal', r.attendu);
    v_lignes := v_lignes || format(E'• %s : le serveur annonce %s, le journal donne %s (écart %s)\n',
              r.name, r.stock_qty, r.attendu, r.stock_qty - r.attendu);
  end loop;

  -- 2. Postes actifs (vus depuis 3 jours) en retard.
  select max(string_to_array(version, '.')::int[]) into v_max
    from public.app_postes
   where version ~ '^\d+(\.\d+)*$' and derniere_vue > now() - interval '3 days';
  for r in
    select nom, version, derniere_vue, ventes_en_attente, stock_en_attente
      from public.app_postes
     where derniere_vue > now() - interval '3 days'
       and (coalesce(ventes_en_attente, 0) > 0
            or coalesce(stock_en_attente, 0) > 0
            or (version ~ '^\d+(\.\d+)*$' and string_to_array(version, '.')::int[] < v_max))
  loop
    a := a || jsonb_build_object('type', 'poste_en_retard', 'poste', r.nom,
              'version', r.version, 'ventes_en_attente', r.ventes_en_attente,
              'stock_en_attente', r.stock_en_attente);
    v_lignes := v_lignes || format(E'• Poste %s (version %s) : %s vente(s) et %s mouvement(s) de stock pas encore envoyés%s\n',
              r.nom, r.version, coalesce(r.ventes_en_attente, 0), coalesce(r.stock_en_attente, 0),
              case when r.version ~ '^\d+(\.\d+)*$' and string_to_array(r.version, '.')::int[] < v_max
                   then ' — version en retard, à mettre à jour' else '' end);
  end loop;

  -- 3a. Rafales d'ajustements (plus de 10 sur un article en 2 minutes).
  for r in
    select m.name, s.poste, count(*) as n, sum(s.delta) as total,
           min(s.applied_at) as debut
      from public.app_stock_moves s
      join public.mirror_articles m on m.id = s.article_id
     where s.applied_at > now() - interval '24 hours'
       and s.reason ilike 'ajustement%'
     group by m.name, s.poste, date_trunc('minute', s.applied_at)
                              - (extract(minute from s.applied_at)::int % 2) * interval '1 minute'
    having count(*) > 10
  loop
    a := a || jsonb_build_object('type', 'rafale_ajustements', 'article', r.name,
              'poste', r.poste, 'nombre', r.n, 'total', r.total);
    v_lignes := v_lignes || format(E'• %s : %s ajustements en 2 minutes sur %s (total %s) — appuis répétés sur + / − ?\n',
              r.name, r.n, coalesce(r.poste, 'poste inconnu'), r.total);
  end loop;

  -- 3b. Corrections de plus de 48 unités d'un coup.
  for r in
    select m.name, s.delta, s.reason, s.poste
      from public.app_stock_moves s
      join public.mirror_articles m on m.id = s.article_id
     where s.applied_at > now() - interval '24 hours'
       and (s.reason ilike 'correction%' or s.reason ilike 'ajustement%')
       and abs(s.delta) > 48
  loop
    a := a || jsonb_build_object('type', 'grosse_correction', 'article', r.name,
              'delta', r.delta, 'motif', r.reason);
    v_lignes := v_lignes || format(E'• %s : correction de %s d''un coup (%s) — à vérifier\n',
              r.name, r.delta, r.reason);
  end loop;

  -- 4. Stock négatif.
  for r in
    select name, stock_qty from public.mirror_articles
     where track_stock and active and stock_qty < 0
  loop
    a := a || jsonb_build_object('type', 'stock_negatif', 'article', r.name,
              'quantite', r.stock_qty);
    v_lignes := v_lignes || format(E'• %s : stock à %s — plus de ventes que de stock, inventaire à refaire\n',
              r.name, r.stock_qty);
  end loop;

  v_nb := jsonb_array_length(a);
  v_resume := case when v_nb = 0 then 'Stock : tout est en ordre.'
                   else format('Stock : %s point(s) à vérifier.', v_nb) end;

  insert into public.app_controles_stock (nb, anomalies, resume)
  values (v_nb, a, v_resume);

  -- L'alerte : une ligne dans error_logs, que le webhook envoie par e-mail.
  -- La date en tête : deux contrôles différents ne sont jamais pris pour
  -- la même erreur répétée.
  if v_nb > 0 then
    insert into public.error_logs (message, stack, context, app_version, platform, occurred_at, poste)
    values (
      format(E'Contrôle du stock du %s : %s point(s) à vérifier\n\n%s',
             to_char(now() at time zone 'Africa/Lubumbashi', 'DD/MM/YYYY'), v_nb, v_lignes),
      'Détail : table app_controles_stock. Après un inventaire validé, '
        || 'reposer la référence : select public.bs_stock_reference_poser();',
      'Contrôle du stock', 'serveur', 'supabase', now(), 'SERVEUR');
  end if;

  return json_build_object('nb', v_nb, 'resume', v_resume, 'anomalies', a);
end $$;

revoke execute on function public.bs_controle_stock() from public, anon, authenticated;
revoke execute on function public.bs_stock_reference_poser(integer) from public, anon, authenticated;

-- Point de départ : les quantités d'aujourd'hui.
select public.bs_stock_reference_poser();

commit;

-- ── Tous les jours à 7 h, heure de Lubumbashi (5 h UTC) ──────────────
-- Hors transaction : si pg_cron n'est pas activé, seul ce bloc échoue,
-- avec un message clair.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.unschedule(jobid) from cron.job where jobname = 'controle-stock-quotidien';
    perform cron.schedule('controle-stock-quotidien', '0 5 * * *',
                          'select public.bs_controle_stock()');
    raise notice 'Contrôle planifié tous les jours à 7 h (Lubumbashi).';
  else
    raise notice 'pg_cron indisponible : lancer le contrôle à la main (select public.bs_controle_stock();)';
  end if;
end $$;
