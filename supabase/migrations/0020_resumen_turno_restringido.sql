-- =============================================================================
-- 0020 · resumen_turno restringido (Sprint 10)
--
-- 0019 ya está aplicada; este cambio va aparte.
--
--   En 0019, resumen_turno (SECURITY DEFINER, no pasa por RLS) la podía usar
--   cualquier cajero activo, con o sin turno abierto: conociendo el id de un
--   turno, un cajero fuera de turno leía sus totales.
--
--   Desde aquí la usan solo:
--     * un cajero EN TURNO: rol 'cashier' activo y el turno de la tienda
--       abierto (private.is_cashier_on_shift, con el significado de 0019), o
--     * el administrador (rol 'admin' activo), con o sin turno abierto.
--   Un cajero sin turno abierto recibe 42501, aunque conozca el id del turno.
--   Con turno abierto puede consultar cualquier turno (también uno cerrado).
--
--   Misma firma y mismo resultado: create or replace, SECURITY DEFINER,
--   search_path vacío, EXECUTE solo para authenticated. La app no cambia.
-- =============================================================================

create or replace function public.resumen_turno(p_cash_shift_id uuid)
returns table (
  cash_shift_id   uuid,
  cashier_id      uuid,
  cashier_name    text,
  shift_type      text,
  status          text,
  opened_at       timestamptz,
  closed_at       timestamptz,
  opening_float   numeric,
  payments_count  integer,
  cash_total      numeric,
  card_total      numeric,
  transfer_total  numeric,
  tips_total      numeric,
  card_fees_total numeric,
  card_fees_cash  numeric,
  discounts_total numeric,
  expected_cash   numeric,
  counted_cash    numeric,
  cash_difference numeric,
  closing_notes   text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  -- Quién: cajero en turno (rol activo y turno de la tienda abierto) o administrador.
  if not (coalesce(private.is_cashier_on_shift(), false)
          or coalesce(private.current_has_role('admin'), false)) then
    raise exception 'Solo el cajero en turno o el administrador ven el resumen del turno.'
      using errcode = '42501';
  end if;
  if not exists (select 1 from public.cash_shifts s where s.id = p_cash_shift_id) then
    raise exception 'El turno no existe.' using errcode = 'P0002';
  end if;

  return query
    select s.id,
           s.cashier_id,
           pr.full_name,
           s.shift_type,
           s.status,
           s.opened_at,
           s.closed_at,
           s.opening_float,
           coalesce(count(p.id), 0)::integer,
           coalesce(sum(p.total_amount) filter (where p.method = 'cash'), 0),
           coalesce(sum(p.total_amount) filter (where p.method = 'card'), 0),
           coalesce(sum(p.total_amount) filter (where p.method = 'transfer'), 0),
           coalesce(sum(p.tip_amount), 0),
           coalesce(sum(p.card_fee), 0),
           coalesce(sum(p.card_fee) filter (where p.card_fee_method = 'cash'), 0),
           coalesce(sum(p.discount_amount), 0),
           -- Cerrado: el esperado que se guardó. Abierto: el de este momento.
           coalesce(s.expected_cash, public.calcular_efectivo_esperado(s.id)),
           s.counted_cash,
           s.cash_difference,
           s.closing_notes
    from public.cash_shifts s
    join public.profiles pr on pr.id = s.cashier_id
    left join public.appointment_payments p on p.cash_shift_id = s.id
    where s.id = p_cash_shift_id
    group by s.id, pr.full_name;
end;
$$;

comment on function public.resumen_turno(uuid) is
  'RPC (SECURITY DEFINER): totales del turno por forma de pago, efectivo esperado y cierre. Cajero en turno (turno de la tienda abierto) o administrador (0020).';

-- create or replace conserva los permisos; se repiten para que quede explícito.
revoke execute on function public.resumen_turno(uuid) from public, anon, authenticated;
grant execute on function public.resumen_turno(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- Comprobaciones: la migración se detiene si algo quedó distinto de lo esperado.
-- -----------------------------------------------------------------------------
do $$
declare
  v_def  text := pg_get_functiondef('public.resumen_turno(uuid)'::regprocedure);
  v_list text;
begin
  -- SECURITY DEFINER y search_path vacío.
  if not (select p.prosecdef and coalesce(p.proconfig, '{}') @> array['search_path=""']
          from pg_proc p where p.oid = 'public.resumen_turno(uuid)'::regprocedure) then
    raise exception 'resumen_turno debe ser SECURITY DEFINER con search_path vacío.';
  end if;

  -- EXECUTE solo para authenticated: ni anon ni PUBLIC.
  if not has_function_privilege('authenticated', 'public.resumen_turno(uuid)', 'execute')
     or has_function_privilege('anon', 'public.resumen_turno(uuid)', 'execute')
     or exists (select 1
                from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
                where p.oid = 'public.resumen_turno(uuid)'::regprocedure and x.grantee = 0) then
    raise exception 'resumen_turno: EXECUTE debe ser solo para authenticated.';
  end if;

  -- Exige el rol y el turno de la tienda: cajero en turno o administrador.
  -- Ya no basta el rol de cajero sin turno.
  if v_def not ilike '%private.is_cashier_on_shift()%'
     or v_def not ilike '%private.current_has_role(''admin'')%'
     or v_def ilike '%private.current_has_role(''cashier'')%' then
    raise exception 'resumen_turno debe exigir cajero en turno (turno de la tienda) o administrador.';
  end if;

  -- "Cajero en turno" sigue siendo el turno de la tienda con public.has_role (0019).
  if pg_get_functiondef('private.current_open_shift_id()'::regprocedure) not ilike '%public.turno_abierto_tienda()%'
     or pg_get_functiondef('private.current_open_shift_id()'::regprocedure) not ilike '%public.has_role(%''cashier'')%' then
    raise exception 'private.current_open_shift_id no usa el turno de la tienda con public.has_role.';
  end if;

  -- La lista de funciones de public llamables por authenticated no cambia.
  select string_agg(p.proname, ', ' order by p.proname) into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute');
  if v_list is distinct from
     'abrir_turno, autorizar_descuento, cerrar_turno, cobrar_cita, create_appointment, list_appointment_cancellers, list_barber_names, list_users, resumen_turno, set_user_active, set_user_roles, update_appointment' then
    raise exception 'Funciones de public ejecutables por authenticated: %', v_list;
  end if;
end;
$$;
