-- =============================================================================
-- Prueba: con la clave publicable y sin sesión (rol anon), y también con
-- sesión pero sin políticas (rol authenticated), no se puede leer ni escribir
-- ninguna tabla de negocio ni llamar funciones de public.
--
-- Ejecutar con:  supabase test db
-- En el SQL Editor se usa supabase/scripts/sql_editor_pruebas.sql, que se
-- genera a partir del cuerpo de este archivo (entre los marcadores @cuerpo).
-- (PostgREST usa el rol "anon" cuando la petición lleva solo la clave
-- publicable; por eso se prueba con SET LOCAL ROLE anon.)
--
-- Sin tablas temporales: la lista de tablas es un literal guardado en el
-- ajuste local de la transacción "cbc.tablas" (set_config(..., true)), que
-- cualquier rol puede leer y que desaparece con el ROLLBACK.
-- =============================================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select set_config('cbc.en_transaccion', 'si', true);
select plan(266);

-- @cuerpo-inicio 01_rls_sin_sesion
-- Las 29 tablas del modelo (orden alfabético).
select set_config('cbc.tablas', array_to_string(array[
  'appointment_services', 'appointments', 'audit_logs', 'barber_deductions',
  'barber_pending_balances', 'barber_settlements', 'barbers', 'cash_movements',
  'cash_shifts', 'cashier_pay_rates', 'cashier_payments', 'commissions',
  'customers', 'daily_closings', 'inventory_movements', 'products',
  'profile_roles', 'profiles', 'purchase_items', 'purchases', 'roles',
  'sale_discounts', 'sale_items', 'sale_payments', 'sales', 'services',
  'shift_handoffs', 'suppliers', 'tips'
], ','), true);

-- Candado: si el editor no mantuvo la transacción, SET LOCAL ROLE no tendría
-- efecto y las pruebas correrían como postgres. Se detiene aquí.
do $$
begin
  if current_setting('cbc.en_transaccion', true) is distinct from 'si'
     or coalesce(current_setting('cbc.tablas', true), '') = '' then
    raise exception 'Las pruebas deben correr dentro de una sola transacción (BEGIN ... ROLLBACK). Se detienen sin tocar datos.';
  end if;
end;
$$;

-- 1. Las tablas de public son exactamente las 29 del modelo (1 prueba).
select is(
  (select array_agg(c.relname::text order by c.relname)
   from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r'),
  string_to_array(current_setting('cbc.tablas'), ','),
  'public tiene exactamente las 29 tablas del modelo');

-- 2. RLS activado en cada tabla (29 pruebas).
select ok(
  coalesce((select c.relrowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relname = t), false),
  format('RLS activo en %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;

-- 3. Sin sesión (clave publicable): todo rechazado con "permission denied"
--    (4 × 29 + 2 = 118 pruebas). Las escrituras llevan WHERE false: el permiso
--    se revisa igual, pero aunque el rol no cambiara no tocarían ninguna fila.
set local role anon;

select throws_ok(format('select * from public.%I', t), '42501', null,
                 format('anon no puede leer %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;
select throws_ok(format('insert into public.%1$I select * from public.%1$I where false', t), '42501', null,
                 format('anon no puede insertar en %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;
select throws_ok(format('update public.%I set id = id where false', t), '42501', null,
                 format('anon no puede modificar %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;
select throws_ok(format('delete from public.%I where false', t), '42501', null,
                 format('anon no puede borrar %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;
select throws_ok('select * from public.product_stock', '42501', null,
                 'anon no puede leer la vista product_stock');
select throws_ok($$select public.has_role(gen_random_uuid(), 'admin')$$, '42501', null,
                 'anon no puede ejecutar has_role()');

reset role;

-- 4. Con sesión pero sin políticas (Sprint 6): también rechazado (118 pruebas).
set local role authenticated;

select throws_ok(format('select * from public.%I', t), '42501', null,
                 format('authenticated no puede leer %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;
select throws_ok(format('insert into public.%1$I select * from public.%1$I where false', t), '42501', null,
                 format('authenticated no puede insertar en %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;
select throws_ok(format('update public.%I set id = id where false', t), '42501', null,
                 format('authenticated no puede modificar %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;
select throws_ok(format('delete from public.%I where false', t), '42501', null,
                 format('authenticated no puede borrar %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;
select throws_ok('select * from public.product_stock', '42501', null,
                 'authenticated no puede leer la vista product_stock');
select throws_ok($$select public.has_role(gen_random_uuid(), 'admin')$$, '42501', null,
                 'authenticated no puede ejecutar has_role()');

reset role;
-- @cuerpo-fin 01_rls_sin_sesion

select * from finish();
rollback;
