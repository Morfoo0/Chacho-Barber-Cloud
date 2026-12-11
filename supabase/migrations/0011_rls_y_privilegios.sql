-- =============================================================================
-- 0011 · Seguridad base: RLS activado y privilegios de la API revocados
--
-- Objetivo: mientras no existan políticas (Sprint 6), nadie puede leer ni
-- escribir tablas de negocio a través de la API de Supabase (PostgREST), ni
-- con la clave publicable sin sesión (rol anon) ni con sesión (rol
-- authenticated). Doble barrera:
--   1. RLS activado sin políticas → cero filas visibles / escrituras rechazadas.
--   2. Privilegios revocados a anon y authenticated → "permission denied".
-- En el Sprint 6 se devuelven los privilegios necesarios junto con cada
-- política. service_role y postgres no se ven afectados.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. RLS en todas las tablas de public (negocio, profiles, roles,
--    profile_roles y audit_logs). Se listan explícitamente para que una tabla
--    nueva tenga que agregarse a conciencia en su propia migración.
-- -----------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array[
    'roles', 'profiles', 'profile_roles',
    'customers', 'barbers', 'services', 'products',
    'appointments', 'appointment_services',
    'daily_closings', 'cash_shifts', 'shift_handoffs', 'cash_movements',
    'sales', 'sale_items', 'sale_discounts', 'sale_payments', 'tips',
    'barber_settlements', 'commissions', 'barber_deductions', 'barber_pending_balances',
    'cashier_pay_rates', 'cashier_payments',
    'suppliers', 'purchases', 'purchase_items', 'inventory_movements',
    'audit_logs'
  ]
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from anon, authenticated', t);
  end loop;
end;
$$;

-- Comprobación: ninguna tabla de public puede quedar sin RLS.
do $$
declare
  v_missing text;
begin
  select string_agg(c.relname, ', ') into v_missing
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;

  if v_missing is not null then
    raise exception 'Tablas de public sin RLS: %', v_missing;
  end if;
end;
$$;

-- La vista usa security_invoker (respeta el RLS de las tablas), pero además se
-- le quitan los privilegios para que no aparezca en la API.
revoke all on table public.product_stock from anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. Funciones: ninguna se puede llamar por RPC desde la API.
--
--   * Todas tienen search_path fijo ('') y nombres calificados (public., auth.).
--   * Las funciones de trigger no se pueden invocar directamente (PostgreSQL
--     lo rechaza), y los triggers se disparan aunque el rol que escribe no
--     tenga EXECUTE: el privilegio solo se revisa al crear el trigger.
--   * Supabase concede EXECUTE a PUBLIC/anon/authenticated por defecto; se
--     revoca en todas.
-- -----------------------------------------------------------------------------

-- has_role pasa a SECURITY DEFINER: así consulta profile_roles sin depender del
-- RLS de quien escribe (lo necesitan el trigger de descuentos y, en el
-- Sprint 6, las políticas). Por eso mismo se restringe quién la ejecuta.
create or replace function public.has_role(p_profile_id uuid, p_role_code text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.profile_roles pr
    join public.roles r    on r.id = pr.role_id
    join public.profiles p on p.id = pr.profile_id
    where pr.profile_id = p_profile_id
      and r.code = p_role_code
      and p.is_active
  );
$$;

revoke execute on function public.set_updated_at()                from public, anon, authenticated;
revoke execute on function public.prevent_change()                from public, anon, authenticated;
revoke execute on function public.has_role(uuid, text)            from public, anon, authenticated;
revoke execute on function public.check_shift_handoff()           from public, anon, authenticated;
revoke execute on function public.check_sale_status_transition()  from public, anon, authenticated;
revoke execute on function public.check_sale_discount()           from public, anon, authenticated;
revoke execute on function public.guard_commissions()             from public, anon, authenticated;
revoke execute on function public.check_cashier_payment()         from public, anon, authenticated;
revoke execute on function public.audit_row()                     from public, anon, authenticated;

-- Comprobación: ninguna función de public queda ejecutable por anon o
-- authenticated, y todas tienen search_path fijo.
do $$
declare
  v_exec   text;
  v_nopath text;
begin
  select string_agg(p.oid::regprocedure::text, ', ') into v_exec
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and (has_function_privilege('anon', p.oid, 'execute')
      or has_function_privilege('authenticated', p.oid, 'execute'));

  if v_exec is not null then
    raise exception 'Funciones de public ejecutables desde la API: %', v_exec;
  end if;

  select string_agg(p.oid::regprocedure::text, ', ') into v_nopath
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and not exists (
      select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%'
    );

  if v_nopath is not null then
    raise exception 'Funciones de public sin search_path fijo: %', v_nopath;
  end if;
end;
$$;
