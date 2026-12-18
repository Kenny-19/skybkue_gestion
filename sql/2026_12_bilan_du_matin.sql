-- =====================================================================
-- Bilan du matin : l'état de Skyblue, chaque jour à 7 h 05 (décembre 2026).
--
-- Pourquoi
-- --------
-- Les problèmes de production se voyaient trop tard : « aucune facture
-- d'hôtel au serveur depuis le 7 octobre » n'a été remarqué que le
-- 1er décembre ; des départs sans facture, des chambres au départ dépassé,
-- un poste muet depuis des jours, personne ne le signalait.
--
-- Ce que fait le bilan
-- --------------------
-- Tous les matins, APRÈS le contrôle du stock de 7 h, il regarde la
-- journée d'hier (heure de Lubumbashi) et l'état actuel :
--
--   À VÉRIFIER (alertes)
--     • aucune vente reçue hier ;
--     • départs validés hier sans autant de factures reçues ;
--     • hôtel silencieux : des départs depuis 3 jours, aucune facture ;
--     • chambres occupées dont le départ prévu est dépassé ;
--     • opérations de chambre refusées par le serveur hier ;
--     • postes muets (vus ces 14 jours, mais pas depuis 24 h),
--       en retard de version, ou avec des envois en attente ;
--     • plus de 50 erreurs remontées par les postes hier ;
--     • contrôle du stock de 7 h absent ce matin, ou avec des anomalies.
--
--   LA JOURNÉE D'HIER (pour information)
--     ventes par lieu, mouvements de l'hôtel, postes, erreurs les plus
--     fréquentes, coupures internet.
--
-- L'e-mail part TOUS LES JOURS, même quand tout va bien : un matin sans
-- e-mail veut dire que le bilan lui-même ne tourne plus.
--
-- Envoi : une ligne dans `error_logs` (poste « SERVEUR », plateforme
-- « bilan »), que le webhook existant transforme en e-mail — le même
-- circuit que le contrôle du stock. Chaque bilan est aussi gardé dans
-- `app_bilans`.
--
-- À EXÉCUTER dans Supabase → SQL Editor. Rejouable.
-- Essai sans e-mail :   select public.bs_bilan_du_matin(false);
-- Essai avec e-mail :   select public.bs_bilan_du_matin();
-- =====================================================================

begin;

create table if not exists public.app_bilans (
  id          bigserial   primary key,
  fait_le     timestamptz not null default now(),
  nb_alertes  int         not null,
  alertes     jsonb       not null,
  texte       text        not null
);
alter table public.app_bilans enable row level security;
revoke all on public.app_bilans from anon, authenticated;

create or replace function public.bs_bilan_du_matin(p_envoyer boolean default true)
returns json
language plpgsql security definer set search_path = public as $$
declare
  tz         constant text := 'Africa/Lubumbashi';
  -- Minuit aujourd'hui et hier, à l'heure de Lubumbashi.
  v_auj      timestamptz := date_trunc('day', now() at time zone tz) at time zone tz;
  v_hier     timestamptz := v_auj - interval '1 day';
  v_jour     text        := to_char(v_hier at time zone tz, 'DD/MM/YYYY');

  alertes    jsonb := '[]'::jsonb;
  t_alertes  text  := '';
  t_infos    text  := '';
  r          record;
  v_max      int[];
  v_nb       int;
  v_titre    text;
  v_texte    text;

  n_resto    int; n_terr int; n_hotel int; n_credit int;
  n_arr      int; n_dep  int; n_refus int; n_factures int;
  n_dep3     int; n_fact3 int;
  n_err      int;
  n_lignes   int;
  v_ctrl     record;
begin
  -- ── Ventes d'hier ──────────────────────────────────────────────────
  select count(*) filter (where location = 0),
         count(*) filter (where location = 1),
         count(*) filter (where location = 2),
         count(*) filter (where on_credit)
    into n_resto, n_terr, n_hotel, n_credit
    from public.mirror_sales
   where sold_at >= v_hier and sold_at < v_auj;

  t_infos := t_infos || format(
    E'• Ventes : %s au restaurant, %s en terrasse, %s à l''hôtel (dont %s à crédit)\n',
    n_resto, n_terr, n_hotel, n_credit);

  if n_resto + n_terr + n_hotel = 0 then
    alertes := alertes || jsonb_build_object('type', 'aucune_vente');
    t_alertes := t_alertes ||
      E'• Aucune vente reçue pour hier : caisse fermée, ou postes qui n''envoient plus ?\n';
  end if;

  -- ── Hôtel ──────────────────────────────────────────────────────────
  select count(*) filter (where type = 'arrivee' and resultat->>'status' = 'ok'),
         count(*) filter (where type = 'depart'  and resultat->>'status' = 'ok'),
         count(*) filter (where resultat->>'status' = 'refuse')
    into n_arr, n_dep, n_refus
    from public.app_operations
   where recu_le >= v_hier and recu_le < v_auj;

  select count(*) into n_factures
    from public.mirror_stays
   where checkout_at >= v_hier and checkout_at < v_auj
     and doublon_de is null;

  t_infos := t_infos || format(
    E'• Hôtel : %s arrivée(s) et %s départ(s) validés, %s facture(s) reçue(s)\n',
    n_arr, n_dep, n_factures);

  -- Un départ (même groupé) produit une facture.
  if n_dep > n_factures then
    alertes := alertes || jsonb_build_object('type', 'departs_sans_facture',
                 'departs', n_dep, 'factures', n_factures);
    t_alertes := t_alertes || format(
      E'• %s départ(s) validé(s) hier pour %s facture(s) reçue(s) : facture pas encore envoyée par le poste, ou départ fait sans facture.\n',
      n_dep, n_factures);
  end if;

  -- Hôtel silencieux sur 3 jours.
  select count(*) into n_dep3
    from public.app_operations
   where type = 'depart' and resultat->>'status' = 'ok'
     and recu_le >= v_auj - interval '3 days';
  select count(*) into n_fact3
    from public.mirror_stays
   where checkout_at >= v_auj - interval '3 days' and doublon_de is null;
  if n_dep3 > 0 and n_fact3 = 0 then
    alertes := alertes || jsonb_build_object('type', 'hotel_silencieux',
                 'departs_3j', n_dep3);
    t_alertes := t_alertes || format(
      E'• Hôtel silencieux : %s départ(s) en 3 jours, mais AUCUNE facture reçue au serveur.\n',
      n_dep3);
  end if;

  if n_refus > 0 then
    alertes := alertes || jsonb_build_object('type', 'operations_refusees',
                 'nombre', n_refus);
    t_alertes := t_alertes || format(
      E'• %s opération(s) de chambre refusée(s) par le serveur hier : voir « À régler » sur les postes.\n',
      n_refus);
  end if;

  -- Chambres occupées au départ dépassé (10 premières).
  n_lignes := 0;
  for r in
    select number, current_guest, checkout_date
      from public.mirror_rooms
     where status = 1 and checkout_date < v_auj
     order by checkout_date, number
  loop
    n_lignes := n_lignes + 1;
    if n_lignes = 1 then
      t_alertes := t_alertes || E'• Chambres occupées dont le départ prévu est dépassé :\n';
    end if;
    if n_lignes <= 10 then
      t_alertes := t_alertes || format(E'    – chambre %s, %s, départ prévu le %s\n',
        r.number, coalesce(r.current_guest, 'client inconnu'),
        to_char(r.checkout_date at time zone tz, 'DD/MM'));
    end if;
  end loop;
  if n_lignes > 10 then
    t_alertes := t_alertes || format(E'    – et %s autre(s)\n', n_lignes - 10);
  end if;
  if n_lignes > 0 then
    alertes := alertes || jsonb_build_object('type', 'depart_depasse',
                 'chambres', n_lignes);
  end if;

  -- ── Postes ─────────────────────────────────────────────────────────
  select max(string_to_array(version, '.')::int[]) into v_max
    from public.app_postes
   where version ~ '^\d+(\.\d+)*$' and derniere_vue > now() - interval '3 days';

  for r in
    select nom, version, derniere_vue,
           coalesce(ventes_en_attente, 0) as ventes, coalesce(stock_en_attente, 0) as stock,
           derniere_vue < now() - interval '24 hours' as muet,
           (version ~ '^\d+(\.\d+)*$' and v_max is not null
              and string_to_array(version, '.')::int[] < v_max) as en_retard
      from public.app_postes
     where derniere_vue > now() - interval '14 days'
     order by nom
  loop
    t_infos := t_infos || format(E'• Poste %s : version %s, vu le %s\n',
      r.nom, coalesce(r.version, '?'),
      to_char(r.derniere_vue at time zone tz, 'DD/MM à HH24:MI'));
    if r.muet then
      alertes := alertes || jsonb_build_object('type', 'poste_muet', 'poste', r.nom);
      t_alertes := t_alertes || format(
        E'• Poste %s muet depuis le %s : éteint, sans internet, ou Skyblue fermé ?\n',
        r.nom, to_char(r.derniere_vue at time zone tz, 'DD/MM à HH24:MI'));
    end if;
    if r.en_retard then
      alertes := alertes || jsonb_build_object('type', 'poste_en_retard',
                   'poste', r.nom, 'version', r.version);
      t_alertes := t_alertes || format(
        E'• Poste %s encore en version %s : à mettre à jour.\n', r.nom, r.version);
    end if;
    if r.ventes > 0 or r.stock > 0 then
      alertes := alertes || jsonb_build_object('type', 'envois_en_attente',
                   'poste', r.nom, 'ventes', r.ventes, 'stock', r.stock);
      t_alertes := t_alertes || format(
        E'• Poste %s : %s vente(s) et %s mouvement(s) de stock pas encore envoyés.\n',
        r.nom, r.ventes, r.stock);
    end if;
  end loop;

  -- ── Erreurs des postes, hier ───────────────────────────────────────
  select count(*) into n_err
    from public.error_logs
   where occurred_at >= v_hier and occurred_at < v_auj
     and coalesce(poste, '') <> 'SERVEUR';
  t_infos := t_infos || format(E'• Erreurs remontées par les postes : %s\n', n_err);
  for r in
    select coalesce(poste, '?') as poste, coalesce(context, '—') as ctx,
           left(split_part(message, E'\n', 1), 120) as msg, count(*) as n
      from public.error_logs
     where occurred_at >= v_hier and occurred_at < v_auj
       and coalesce(poste, '') <> 'SERVEUR'
     group by 1, 2, 3
     order by n desc, 1
     limit 5
  loop
    t_infos := t_infos || format(E'    – %s × %s (%s) : %s\n', r.n, r.poste, r.ctx, r.msg);
  end loop;
  if n_err > 50 then
    alertes := alertes || jsonb_build_object('type', 'beaucoup_d_erreurs', 'nombre', n_err);
    t_alertes := t_alertes || format(
      E'• %s erreurs remontées hier par les postes (détail plus bas).\n', n_err);
  end if;

  -- ── Coupures internet, hier ────────────────────────────────────────
  n_lignes := 0;
  for r in
    select poste, count(*) as n,
           round(sum(duree_s) / 60.0) as total_min,
           round(max(duree_s) / 60.0) as max_min
      from public.app_coupures
     where debut >= v_hier and debut < v_auj
     group by poste
     order by poste
  loop
    n_lignes := n_lignes + 1;
    t_infos := t_infos || format(
      E'• Coupures internet %s : %s, %s min au total (la plus longue : %s min)\n',
      r.poste, r.n, r.total_min, r.max_min);
  end loop;
  if n_lignes = 0 then
    t_infos := t_infos || E'• Coupures internet : aucune\n';
  end if;

  -- ── Contrôle du stock de ce matin ──────────────────────────────────
  select nb, resume into v_ctrl
    from public.app_controles_stock
   where fait_le >= v_auj
   order by fait_le desc
   limit 1;
  if not found then
    alertes := alertes || jsonb_build_object('type', 'controle_stock_absent');
    t_alertes := t_alertes ||
      E'• Le contrôle du stock de 7 h n''a pas tourné ce matin (pg_cron ?).\n';
  elsif v_ctrl.nb > 0 then
    alertes := alertes || jsonb_build_object('type', 'controle_stock', 'nb', v_ctrl.nb);
    t_alertes := t_alertes || format(
      E'• %s (détail dans l''e-mail du contrôle du stock).\n', v_ctrl.resume);
  else
    t_infos := t_infos || format(E'• %s\n', v_ctrl.resume);
  end if;

  -- ── Le bilan ───────────────────────────────────────────────────────
  v_nb := jsonb_array_length(alertes);
  v_titre := case
    when v_nb = 0 then format('✅ Bilan du %s : tout va bien', v_jour)
    else format('⚠ Bilan du %s : %s point(s) à vérifier', v_jour, v_nb)
  end;
  v_texte := v_titre || E'\n\n'
    || case when v_nb = 0 then E'Rien à signaler.\n'
            else E'À VÉRIFIER\n' || t_alertes end
    || E'\nLA JOURNÉE D''HIER\n' || t_infos;

  insert into public.app_bilans (nb_alertes, alertes, texte)
  values (v_nb, alertes, v_texte);

  if p_envoyer then
    insert into public.error_logs
      (message, stack, context, app_version, platform, occurred_at, poste)
    values (
      v_texte,
      'Historique : table app_bilans. Relancer sans e-mail : '
        || 'select public.bs_bilan_du_matin(false);',
      v_titre, 'serveur', 'bilan', now(), 'SERVEUR');
  end if;

  return json_build_object('nb', v_nb, 'titre', v_titre,
                           'alertes', alertes, 'texte', v_texte);
end $$;

revoke execute on function public.bs_bilan_du_matin(boolean) from public, anon, authenticated;

commit;

-- ── Tous les jours à 7 h 05, heure de Lubumbashi (5 h 05 UTC) ────────
-- Cinq minutes après le contrôle du stock, pour en donner le résultat.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.unschedule(jobid) from cron.job where jobname = 'bilan-du-matin';
    perform cron.schedule('bilan-du-matin', '5 5 * * *',
                          'select public.bs_bilan_du_matin()');
    raise notice 'Bilan planifié tous les jours à 7 h 05 (Lubumbashi).';
  else
    raise notice 'pg_cron indisponible : lancer le bilan à la main (select public.bs_bilan_du_matin();)';
  end if;
end $$;
