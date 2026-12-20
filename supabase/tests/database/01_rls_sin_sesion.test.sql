-- =============================================================================
-- Prueba: con la clave publicable y sin sesión (rol anon) no se puede leer ni
-- escribir ninguna tabla ni llamar funciones de public. Con sesión (rol
-- authenticated) solo existen los privilegios que conceden las migraciones
-- 0013 a 0019, tabla por tabla (lo que cada rol puede hacer lo prueban las
-- políticas en 03_permisos.test.sql y 05_agenda.test.sql).
--
-- Ejecutar con:  supabase test db
-- En el SQL Editor se usa supabase/scripts/sql_editor_pruebas.sql, que
-- contiene las mismas pruebas.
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
select plan(305);

-- @cuerpo-inicio 01_rls_sin_sesion
-- Las 34 tablas del modelo (orden alfabético).
select set_config('cbc.tablas', array_to_string(array[
  'appointment_discounts', 'appointment_payments', 'appointment_services', 'appointments',
  'audit_logs', 'barber_deductions',
  'barber_pending_balances', 'barber_settlements', 'barbers', 'cancellation_reasons',
  'cash_movements', 'cash_settings', 'cash_shifts', 'cashier_pay_rates', 'cashier_payments', 'commissions',
  'customers', 'daily_closings', 'inventory_movements', 'products',
  'profile_roles', 'profiles', 'purchase_items', 'purchases', 'roles',
  'sale_discounts', 'sale_items', 'sale_payments', 'sales', 'service_sections',
  'services', 'shift_handoffs', 'suppliers', 'tips'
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

-- 1. Las tablas de public son exactamente las 34 del modelo (1 prueba).
select is(
  (select array_agg(c.relname::text order by c.relname)
   from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r'),
  string_to_array(current_setting('cbc.tablas'), ','),
  'public tiene exactamente las 34 tablas del modelo');

-- 2. RLS activado en cada tabla (34 pruebas).
select ok(
  coalesce((select c.relrowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relname = t), false),
  format('RLS activo en %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;

-- 3. Sin sesión (clave publicable): todo rechazado con "permission denied"
--    (4 × 34 + 2 = 138 pruebas). Las escrituras llevan WHERE false: el permiso
--    se revisa igual, pero aunque el rol no cambiara no tocarían ninguna fila.
--    Se inserta solo id: appointments tiene una columna generada (0015) que no
--    admite valores.
set local role anon;

select throws_ok(format('select * from public.%I', t), '42501', null,
                 format('anon no puede leer %s', t))
from unnest(string_to_array(current_setting('cbc.tablas'), ',')) as t;
select throws_ok(format('insert into public.%1$I (id) select id from public.%1$I where false', t), '42501', null,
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

-- 4. Con sesión (authenticated), 132 pruebas.
--    Matriz de privilegios esperada (migraciones 0013 a 0019). 'insert(...)' y 'update(...)' = INSERT o UPDATE
--    solo de esas columnas. Vacío = ningún privilegio.
select set_config('cbc.privilegios', $${
  "appointment_discounts":   "select",
  "appointment_payments":    "select",
  "appointment_services":    "select,insert,update,delete",
  "appointments":            "select,insert,update(barber_id cancellation_note cancellation_reason_id customer_id ends_at notes scheduled_at status)",
  "audit_logs":              "",
  "barber_deductions":       "",
  "barber_pending_balances": "",
  "barber_settlements":      "",
  "barbers":                 "select",
  "cancellation_reasons":    "select,insert(code is_active name sort_order),update(is_active name sort_order)",
  "cash_movements":          "select,insert",
  "cash_settings":           "select",
  "cash_shifts":             "select,insert",
  "cashier_pay_rates":       "",
  "cashier_payments":        "",
  "commissions":             "",
  "customers":               "select,insert,update(full_name notes phone)",
  "daily_closings":          "select,insert,update",
  "inventory_movements":     "",
  "products":                "select",
  "profile_roles":           "select",
  "profiles":                "select",
  "purchase_items":          "",
  "purchases":               "",
  "roles":                   "select",
  "sale_discounts":          "select",
  "sale_items":              "select,insert,delete",
  "sale_payments":           "select,insert,delete",
  "sales":                   "select,insert,update(appointment_id cancelled_at cancelled_by customer_id paid_at status void_reason voided_at voided_by)",
  "service_sections":        "select,insert(is_active name sort_order),update(is_active name sort_order)",
  "services":                "select,insert(duration_minutes is_active level name price section_id),update(duration_minutes is_active level name price section_id)",
  "shift_handoffs":          "select,insert,update(to_shift_id verification_notes verified_amount verified_at)",
  "suppliers":               "",
  "tips":                    "select,insert,delete"
}$$, true);

-- 4a. Privilegios EXACTOS por tabla, leídos del catálogo (34 pruebas). Un
--     privilegio de más o de menos hace fallar la prueba de esa tabla.
select is(
  concat_ws(',',
    case when has_table_privilege('authenticated', format('public.%I', e.tabla), 'select') then 'select' end,
    case when has_table_privilege('authenticated', format('public.%I', e.tabla), 'insert') then 'insert'
         when has_any_column_privilege('authenticated', format('public.%I', e.tabla), 'insert') then
           'insert(' || (select string_agg(a.attname, ' ' order by a.attname)
                         from pg_attribute a
                         where a.attrelid = format('public.%I', e.tabla)::regclass and a.attnum > 0
                           and not a.attisdropped
                           and has_column_privilege('authenticated', a.attrelid, a.attnum, 'insert')) || ')'
    end,
    case when has_table_privilege('authenticated', format('public.%I', e.tabla), 'update') then 'update'
         when has_any_column_privilege('authenticated', format('public.%I', e.tabla), 'update') then
           'update(' || (select string_agg(a.attname, ' ' order by a.attname)
                         from pg_attribute a
                         where a.attrelid = format('public.%I', e.tabla)::regclass and a.attnum > 0
                           and not a.attisdropped
                           and has_column_privilege('authenticated', a.attrelid, a.attnum, 'update')) || ')'
    end,
    case when has_table_privilege('authenticated', format('public.%I', e.tabla), 'delete') then 'delete' end,
    case when has_table_privilege('authenticated', format('public.%I', e.tabla), 'truncate, references, trigger') then 'otros' end),
  e.privilegios,
  format('authenticated tiene exactamente estos privilegios en %s: %s', e.tabla, coalesce(nullif(e.privilegios, ''), 'ninguno')))
from (select * from jsonb_each_text(current_setting('cbc.privilegios')::jsonb) order by 1) as e(tabla, privilegios);

-- 4b. Toda operación SIN privilegio se rechaza al intentarla (96 pruebas): las
--     mismas pruebas que antes de 0013 (permission denied, 42501), ahora solo
--     para las operaciones que siguen cerradas. En tablas con UPDATE por
--     columna se prueba modificar el id, que no está concedido. Las operaciones
--     concedidas las limita RLS y se prueban con datos reales en
--     03_permisos.test.sql (usuario sin rol y usuario de cada rol).
set local role authenticated;

select throws_ok(x.sentencia, '42501', null, x.descripcion)
from (
  select
    case o.op
      when 'select' then format('select * from public.%I', e.tabla)
      when 'insert' then format('insert into public.%1$I (id) select id from public.%1$I where false', e.tabla)
      when 'update' then format('update public.%I set id = id where false', e.tabla)
      else format('delete from public.%I where false', e.tabla)
    end as sentencia,
    format('authenticated no puede %s %s (sin privilegio)',
           case when o.op = 'update' and e.privilegios like '%update(%' then 'modificar el id de'
                when o.op = 'insert' and e.privilegios like '%insert(%' then 'insertar el id en'
                else o.verbo end,
           e.tabla) as descripcion
  from jsonb_each_text(current_setting('cbc.privilegios')::jsonb) as e(tabla, privilegios)
  cross join (values (1, 'select', 'leer'), (2, 'insert', 'insertar en'),
                     (3, 'update', 'modificar'), (4, 'delete', 'borrar')) as o(n, op, verbo)
  where not (o.op = any (string_to_array(e.privilegios, ',')))
  order by e.tabla, o.n
) as x;

-- 4c. Vista y funciones (2 pruebas).
select throws_ok('select * from public.product_stock', '42501', null,
                 'authenticated no puede leer la vista product_stock');
select throws_ok($$select public.has_role(gen_random_uuid(), 'admin')$$, '42501', null,
                 'authenticated no puede ejecutar has_role()');

reset role;
-- @cuerpo-fin 01_rls_sin_sesion

select * from finish();
rollback;
