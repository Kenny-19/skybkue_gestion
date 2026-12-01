-- =====================================================================
-- Tableau de bord de Pamela : la carte « Vigilance » (décembre 2026).
--
-- Constat du 1er décembre : le site affichait des chiffres normaux alors
-- que
--   * aucune facture d'hôtel n'était arrivée depuis le 7 octobre ;
--   * le portable de la réception ne donnait plus signe de vie depuis le
--     19 novembre, et tournait encore en 0.0.33 ;
--   * aucune arrivée ni aucun départ n'avait atteint le serveur depuis la
--     0.0.35.
-- Rien de tout ça ne se voyait. Cette fonction rend, en un appel, ce qui
-- dit si les chiffres du site sont COMPLETS.
--
-- Protégée par la session du site (bs_session_valider), comme le portail :
-- la clé publique seule ne donne rien.
--
-- À EXÉCUTER dans Supabase → SQL Editor. Rejouable.
-- Le contrôle du stock (2026_12_controle_stock_quotidien.sql) est
-- facultatif : sans lui, la partie « stock » reste simplement vide.
-- =====================================================================

create or replace function public.bs_tableau_vigilance(p_token text)
returns json
language plpgsql security definer set search_path = public, extensions as $$
declare
  s        public.app_portal_sessions;
  v_postes json;
  v_stock  json := null;
  v_facture timestamptz;
  v_operation timestamptz;
  v_vente  timestamptz;
begin
  s := public.bs_session_valider(p_token);
  if s.token is null then
    return json_build_object('status', 'session_invalide');
  end if;

  -- Les postes vus depuis 30 jours : nom, version, dernier signe de vie,
  -- envois en attente.
  select coalesce(json_agg(json_build_object(
           'nom', nom, 'version', version, 'derniere_vue', derniere_vue,
           'ventes_en_attente', coalesce(ventes_en_attente, 0),
           'stock_en_attente', coalesce(stock_en_attente, 0))
         order by derniere_vue desc), '[]'::json)
    into v_postes
    from public.app_postes
   where derniere_vue > now() - interval '30 days';

  -- Le dernier contrôle du stock, s'il est installé.
  if to_regclass('public.app_controles_stock') is not null then
    execute $q$
      select json_build_object('fait_le', fait_le, 'nb', nb,
                               'resume', resume, 'anomalies', anomalies)
        from public.app_controles_stock order by fait_le desc limit 1
    $q$ into v_stock;
  end if;

  select max(checkout_at) into v_facture
    from public.mirror_stays where doublon_de is null;
  if to_regclass('public.app_operations') is not null then
    execute 'select max(recu_le) from public.app_operations' into v_operation;
  end if;
  select max(sold_at) into v_vente from public.mirror_sales;

  return json_build_object(
    'status', 'ok',
    'maintenant', now(),
    'postes', v_postes,
    'controle_stock', v_stock,
    'derniere_facture_hotel', v_facture,
    'derniere_operation_chambre', v_operation,
    'derniere_vente', v_vente);
end;
$$;

revoke execute on function public.bs_tableau_vigilance(text) from public;
grant execute on function public.bs_tableau_vigilance(text) to anon, authenticated;
