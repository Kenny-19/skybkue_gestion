-- =====================================================================
-- Hôtel : prolonger un séjour, changer de chambre (décembre 2026).
--
-- Deux opérations de plus pour bs_chambres_operer, validées par le
-- serveur comme l'arrivée et le départ :
--   * 'prolonger' : nouvelle date de départ. Refus PAS_OCCUPEE si la
--     chambre n'est plus occupée par CE client (même heure d'arrivée).
--   * 'changer'   : le client passe de `number` à `vers`. Refus
--     PAS_OCCUPEE (source), CHAMBRE_INCONNUE ou CHAMBRE_PAS_LIBRE (cible).
--     La cible reçoit tout (nom, dates, société, tarif négocié, note,
--     groupe) ; la source passe « à nettoyer ».
--
-- Tant que ce script n'est pas passé, l'app reçoit OPERATION_INCONNUE et
-- fait ces deux opérations sur le poste seulement (puis par le miroir).
--
-- À exécuter APRÈS sql/2026_11_en_ligne_d_abord.sql.
-- =====================================================================

-- Statuts : 0 libre, 1 occupée, 2 nettoyage, 3 maintenance.
create or replace function public.bs_chambres_operer(
  p_session  text,
  p_op_id    text,
  p_type     text,      -- 'arrivee' | 'depart' | 'statut' | 'prolonger' | 'changer'
  p_chambres jsonb,     -- [{number, ...champs}]
  p_poste    text default null
) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare
  u       public.app_users;
  deja    public.app_operations;
  c       jsonb;
  r       public.mirror_rooms;
  cible   public.mirror_rooms;
  numeros text[];
  res     jsonb;
begin
  -- Réception, gérant, super admin.
  u := public.bs_app_exiger(p_session, array[0, 1, 3]::smallint[]);

  if p_op_id is null or length(trim(p_op_id)) = 0 then
    raise exception 'OP_ID_MANQUANT';
  end if;
  select * into deja from public.app_operations where op_id = p_op_id;
  if deja.op_id is not null then
    return deja.resultat::json;
  end if;
  if p_type not in ('arrivee', 'depart', 'statut', 'prolonger', 'changer') then
    raise exception 'OPERATION_INCONNUE';
  end if;

  -- Les chambres touchées, chambre d'arrivée d'un changement comprise.
  select array_agg(n) into numeros from (
    select x->>'number' as n from jsonb_array_elements(p_chambres) x
    union
    select x->>'vers' from jsonb_array_elements(p_chambres) x
     where x->>'vers' is not null
  ) t;
  if numeros is null then
    raise exception 'CHAMBRES_MANQUANTES';
  end if;

  -- Verrou : deux opérations simultanées sur la même chambre se suivent.
  perform 1 from public.mirror_rooms
   where number = any (numeros) order by number for update;

  -- 1. Vérifier TOUTES les chambres avant d'en toucher une.
  for c in select * from jsonb_array_elements(p_chambres) loop
    select * into r from public.mirror_rooms where number = c->>'number';
    if r.number is null then
      res := jsonb_build_object('status', 'refuse', 'motif', 'CHAMBRE_INCONNUE',
                                'chambre', c->>'number');
      exit;
    end if;
    if p_type = 'arrivee' and r.status = 1 then
      res := jsonb_build_object('status', 'refuse', 'motif', 'CHAMBRE_OCCUPEE',
                                'chambre', r.number, 'occupant', r.current_guest);
      exit;
    end if;
    -- Départ : la chambre doit être occupée par CE client (même heure
    -- d'arrivée). Déjà libérée : rien à faire, ce n'est pas une erreur.
    if p_type = 'depart' and r.status = 1
       and r.checkin_at is distinct from (c->>'checkin_at')::timestamptz then
      res := jsonb_build_object('status', 'refuse', 'motif', 'AUTRE_OCCUPANT',
                                'chambre', r.number, 'occupant', r.current_guest);
      exit;
    end if;
    if p_type = 'statut' and r.status = 1 then
      res := jsonb_build_object('status', 'refuse', 'motif', 'CHAMBRE_OCCUPEE',
                                'chambre', r.number, 'occupant', r.current_guest);
      exit;
    end if;
    -- Prolonger, changer : la chambre doit être occupée par CE client.
    if p_type in ('prolonger', 'changer')
       and (r.status <> 1
            or r.checkin_at is distinct from (c->>'checkin_at')::timestamptz) then
      res := jsonb_build_object('status', 'refuse', 'motif', 'PAS_OCCUPEE',
                                'chambre', r.number);
      exit;
    end if;
    if p_type = 'changer' then
      select * into cible from public.mirror_rooms where number = c->>'vers';
      if cible.number is null then
        res := jsonb_build_object('status', 'refuse', 'motif', 'CHAMBRE_INCONNUE',
                                  'chambre', c->>'vers');
        exit;
      end if;
      if cible.status <> 0 then
        res := jsonb_build_object('status', 'refuse', 'motif', 'CHAMBRE_PAS_LIBRE',
                                  'chambre', cible.number,
                                  'occupant', cible.current_guest);
        exit;
      end if;
    end if;
  end loop;

  -- 2. Appliquer, si rien n'a été refusé.
  if res is null then
    for c in select * from jsonb_array_elements(p_chambres) loop
      if p_type = 'arrivee' then
        update public.mirror_rooms set
          status                 = 1,
          current_guest          = c->>'current_guest',
          checkout_date          = (c->>'checkout_date')::timestamptz,
          checkin_note           = c->>'checkin_note',
          checkin_at             = (c->>'checkin_at')::timestamptz,
          stay_group             = c->>'stay_group',
          payer_id               = (c->>'payer_id')::bigint,
          payer_uid              = (c->>'payer_uid')::uuid,
          negotiated_price_cents = (c->>'negotiated_price_cents')::bigint
         where number = c->>'number';
      elsif p_type = 'depart' then
        update public.mirror_rooms set
          status = 2, current_guest = null, checkout_date = null,
          checkin_note = null, checkin_at = null, stay_group = null,
          payer_id = null, payer_uid = null, negotiated_price_cents = null
         where number = c->>'number' and status = 1;
      elsif p_type = 'prolonger' then
        update public.mirror_rooms set
          checkout_date = (c->>'checkout_date')::timestamptz
         where number = c->>'number';
      elsif p_type = 'changer' then
        select * into r from public.mirror_rooms where number = c->>'number';
        update public.mirror_rooms set
          status                 = 1,
          current_guest          = r.current_guest,
          checkout_date          = r.checkout_date,
          checkin_note           = r.checkin_note,
          checkin_at             = r.checkin_at,
          stay_group             = r.stay_group,
          payer_id               = r.payer_id,
          payer_uid              = r.payer_uid,
          negotiated_price_cents = r.negotiated_price_cents
         where number = c->>'vers';
        update public.mirror_rooms set
          status = 2, current_guest = null, checkout_date = null,
          checkin_note = null, checkin_at = null, stay_group = null,
          payer_id = null, payer_uid = null, negotiated_price_cents = null
         where number = c->>'number';
        -- Les consommations sur la note depuis l'arrivée suivent le
        -- client : la facture de départ les cherche par numéro de chambre.
        update public.mirror_sales set room_number = c->>'vers'
         where room_number = c->>'number'
           and on_credit and settled_at is null
           and sold_at >= r.checkin_at;
      else
        update public.mirror_rooms set status = (c->>'status')::smallint
         where number = c->>'number';
      end if;
    end loop;
    res := jsonb_build_object('status', 'ok');
  end if;

  -- Un refus aussi est mémorisé : rejoué, il donne la même réponse.
  insert into public.app_operations (op_id, type, login, poste, resultat)
  values (p_op_id, p_type, u.login, p_poste, res);
  return res::json;
end;
$$;

revoke execute on function public.bs_chambres_operer(text, text, text, jsonb, text) from public;
grant execute on function public.bs_chambres_operer(text, text, text, jsonb, text) to anon, authenticated;
