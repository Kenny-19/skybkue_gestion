-- =====================================================================
-- Stock : la correction d'inventaire devient ABSOLUE (0.0.36).
--
-- Le défaut (constaté le 1er décembre 2026 dans le journal) :
--   La fiche produit envoyait l'ÉCART entre la quantité saisie et la
--   quantité affichée SUR LE POSTE. Quand le poste et le serveur
--   n'étaient pas d'accord, le serveur appliquait un écart faux.
--   Ex. Sprite, 24/11 14:58 : 22 appuis rapides sur « − » ont amené le
--   serveur à −14 alors que le poste affichait 0 ; la gérante saisit 14,
--   le poste envoie +14 (14 − 0), le serveur passe à 0 (−14 + 14). À la
--   relecture suivante, le poste affiche 0 : « le serveur est vide ».
--
-- La correction :
--   * bs_stock_fixer : le poste envoie la quantité COMPTÉE ; le serveur
--     calcule lui-même l'écart contre SA quantité, sous verrou, l'inscrit
--     au journal et pose la quantité exacte.
--   * bs_stock_gerer : un ajustement de gestion ne fait plus passer le
--     stock sous zéro (les ventes, elles, le peuvent toujours : c'est un
--     fait constaté, pas une saisie).
--
-- À EXÉCUTER dans Supabase → SQL Editor AVANT de publier la 0.0.36.
-- Rejouable.
-- =====================================================================

begin;

create or replace function public.bs_stock_fixer(
  p_session     text,
  p_op_id       text,
  p_article_uid uuid,
  p_quantite    int,
  p_reason      text default null,
  p_poste       text default null
) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare
  u      public.app_users;
  v_id   bigint;
  v_qte  int;
  v_ecart int;
begin
  u := public.bs_app_exiger(p_session, array[0, 1]::smallint[]);

  if p_op_id is null or length(trim(p_op_id)) = 0 then
    raise exception 'OP_ID_MANQUANT';
  end if;
  if p_quantite is null or p_quantite < 0 then
    raise exception 'QUANTITE_INVALIDE';
  end if;

  -- Verrou sur l'article : une vente qui arrive pendant la correction
  -- passe avant ou après, jamais « au milieu » du calcul de l'écart.
  select id, coalesce(stock_qty, 0) into v_id, v_qte
    from public.mirror_articles where uid = p_article_uid
     for update;

  -- Déjà reçue (renvoi après coupure) : rien de plus.
  if exists (select 1 from public.app_stock_moves where op_id = trim(p_op_id)) then
    return json_build_object('status', 'deja_applique',
                             'stock_qty', coalesce(v_qte, 0), 'delta', 0);
  end if;

  if v_id is null then
    raise exception 'ARTICLE_INCONNU';
  end if;

  v_ecart := p_quantite - v_qte;
  if v_ecart = 0 then
    return json_build_object('status', 'inchange', 'stock_qty', v_qte, 'delta', 0);
  end if;

  insert into public.app_stock_moves
    (op_id, article_id, article_uid, delta, reason, poste)
  values (trim(p_op_id), v_id, p_article_uid, v_ecart,
          coalesce(p_reason, 'correction inventaire') || ' (' || u.login || ')',
          p_poste);

  update public.mirror_articles set stock_qty = p_quantite where id = v_id;

  return json_build_object('status', 'applique',
                           'stock_qty', p_quantite, 'delta', v_ecart);
end;
$$;

revoke execute on function public.bs_stock_fixer(text, text, uuid, int, text, text) from public;
grant execute on function public.bs_stock_fixer(text, text, uuid, int, text, text) to anon, authenticated;

-- Gestion par écart (ravitaillement, boutons + / −) : jamais sous zéro.
create or replace function public.bs_stock_gerer(
  p_session     text,
  p_op_id       text,
  p_article_uid uuid,
  p_delta       int,
  p_reason      text default null,
  p_poste       text default null
) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare
  u     public.app_users;
  v_qte int;
begin
  u := public.bs_app_exiger(p_session, array[0, 1]::smallint[]);
  if p_delta < 0 then
    select coalesce(stock_qty, 0) into v_qte
      from public.mirror_articles where uid = p_article_uid
       for update;
    if v_qte + p_delta < 0
       and not exists (select 1 from public.app_stock_moves where op_id = trim(p_op_id)) then
      raise exception 'STOCK_NEGATIF: il en reste % sur le serveur', v_qte;
    end if;
  end if;
  return public.bs_adjust_stock_uid(
    p_op_id, p_article_uid, p_delta,
    coalesce(p_reason, 'gestion') || ' (' || u.login || ')', p_poste);
end;
$$;

commit;
