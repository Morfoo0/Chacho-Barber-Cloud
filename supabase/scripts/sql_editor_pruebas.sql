-- =============================================================================
-- Pruebas pgTAP para pegar COMPLETAS en el SQL Editor de Supabase (rol postgres).
-- No deja datos: todo se deshace al final, pase o falle.
-- En el proyecto definitivo, córrelo cuando no haya un turno de caja abierto ni
-- nadie usando la app: mientras corre, cierra el turno abierto y desactiva
-- temporalmente roles y perfiles reales (y los bloquea hasta terminar), y todo
-- eso se deshace al final.
--
-- Contiene las mismas pruebas que supabase/tests/database/01_rls_sin_sesion.test.sql
-- (305), 02_negocio.test.sql (21), 03_permisos.test.sql (135),
-- 04_clientes_servicios.test.sql (53), 05_agenda.test.sql (160),
-- 06_catalogo.test.sql (157), 07_usuarios.test.sql (78) y 08_cobro.test.sql (84):
-- 993 en total.
-- Requiere las migraciones 0001 a 0020 aplicadas.
-- "Cajero en turno" (0019): cualquier cajero activo mientras el turno de la
-- tienda está abierto. Las pruebas de "cajero sin turno" cierran antes el turno
-- de la tienda (en su preparar).
--
-- Por qué todo va dentro de un solo bloque DO:
--   El SQL Editor puede ejecutar cada sentencia en su propia transacción. Así,
--   una tabla temporal, un SET LOCAL o el ROLLBACK final dejan de funcionar
--   entre sentencias (de ahí el error 42P01 "_tablas does not exist").
--   Un bloque DO es UNA sola sentencia: todo ocurre junto, y un sub-bloque
--   interno se deshace SIEMPRE al final (datos de prueba, cambios de rol y
--   ajustes), haga lo que haga el editor con BEGIN/ROLLBACK. No usa tablas
--   temporales.
--
-- Cómo leer el resultado:
--   * Si las 993 pruebas pasan, la última fila dice "OK: ...".
--   * Si alguna falla, el bloque termina con un error que lista las pruebas
--     fallidas, y no se llega a la fila "OK".
-- =============================================================================
create extension if not exists pgtap with schema extensions;

begin;

do $pruebas$
declare
  -- Las 34 tablas del modelo (orden alfabético).
  v_tablas text[] := array[
      'appointment_discounts', 'appointment_payments',
      'appointment_services', 'appointments', 'audit_logs', 'barber_deductions',
      'barber_pending_balances', 'barber_settlements', 'barbers', 'cancellation_reasons',
      'cash_movements', 'cash_settings', 'cash_shifts', 'cashier_pay_rates', 'cashier_payments', 'commissions',
      'customers', 'daily_closings', 'inventory_movements', 'products',
      'profile_roles', 'profiles', 'purchase_items', 'purchases',
      'roles', 'sale_discounts', 'sale_items', 'sale_payments',
      'sales', 'service_sections', 'services', 'shift_handoffs',
      'suppliers', 'tips'
  ];
  v_res       text[] := '{}';  -- salida de cada prueba; sobrevive al rollback interno
  v_total     int;
  v_fallas    text[];
  t           text;
  prueba      record;   -- 03: prueba en curso
  v_resultado text;     -- 03: 'ok', '0 filas' o el código de error
  v_filas     bigint;
  v_ok        boolean;
begin
  -- Sub-bloque: todo lo que pase aquí se deshace al final (ver EXCEPTION).
  begin
    set local search_path = public, extensions;
    perform plan(993);

    -- =========================================================================
    -- 01 · RLS: sin sesión (anon) no se puede leer ni escribir ninguna tabla;
    --      con sesión (authenticated), solo los privilegios de 0013 a 0019 (305 pruebas)
    -- =========================================================================
    v_res := v_res || "is"(
      (select array_agg(c.relname::text order by c.relname)
       from pg_class c join pg_namespace n on n.oid = c.relnamespace
       where n.nspname = 'public' and c.relkind = 'r'),
      v_tablas,
      'public tiene exactamente las 34 tablas del modelo');

    foreach t in array v_tablas loop
      v_res := v_res || ok(
        coalesce((select c.relrowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
                  where n.nspname = 'public' and c.relname = t), false),
        format('RLS activo en %s', t));
    end loop;

    -- Las escrituras llevan WHERE false: el permiso se revisa igual (42501),
    -- pero no tocarían ninguna fila aunque el rol no cambiara.
    set local role anon;
    foreach t in array v_tablas loop
      v_res := v_res || throws_ok(format('select * from public.%I', t), '42501', null,
                                  format('anon no puede leer %s', t));
      v_res := v_res || throws_ok(format('insert into public.%1$I (id) select id from public.%1$I where false', t), '42501', null,
                                  format('anon no puede insertar en %s', t));
      v_res := v_res || throws_ok(format('update public.%I set id = id where false', t), '42501', null,
                                  format('anon no puede modificar %s', t));
      v_res := v_res || throws_ok(format('delete from public.%I where false', t), '42501', null,
                                  format('anon no puede borrar %s', t));
    end loop;
    v_res := v_res || throws_ok('select * from public.product_stock', '42501', null,
                                'anon no puede leer la vista product_stock');
    v_res := v_res || throws_ok($$select public.has_role(gen_random_uuid(), 'admin')$$, '42501', null,
                                'anon no puede ejecutar has_role()');
    reset role;

    -- 4. Con sesión (authenticated), 132 pruebas.
    --    Matriz de privilegios esperada (migraciones 0013 y 0014). 'update(...)' = UPDATE
    --    solo de esas columnas. Vacío = ningún privilegio.
    perform set_config('cbc.privilegios', $${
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
    v_res := v_res || array(
      select "is"(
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
      from (select * from jsonb_each_text(current_setting('cbc.privilegios')::jsonb) order by 1) as e(tabla, privilegios)
    );

    -- 4b. Toda operación SIN privilegio se rechaza al intentarla (96 pruebas): las
    --     mismas pruebas que antes de 0013 (permission denied, 42501), ahora solo
    --     para las operaciones que siguen cerradas. En tablas con UPDATE por
    --     columna se prueba modificar el id, que no está concedido. Las operaciones
    --     concedidas las limita RLS y se prueban con datos reales en
    --     03_permisos.test.sql (usuario sin rol y usuario de cada rol).
    set local role authenticated;

    v_res := v_res || array(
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
      ) as x
    );

    -- 4c. Vista y funciones (2 pruebas).
    v_res := v_res || throws_ok('select * from public.product_stock', '42501', null,
                                'authenticated no puede leer la vista product_stock');
    v_res := v_res || throws_ok($$select public.has_role(gen_random_uuid(), 'admin')$$, '42501', null,
                                'authenticated no puede ejecutar has_role()');

    reset role;

    -- =========================================================================
    -- 02 · Reglas de negocio (21 pruebas). Datos propios: ids e…, fechas 2027.
    -- =========================================================================
    -- -----------------------------------------------------------------------------
    -- Datos de la prueba
    -- -----------------------------------------------------------------------------
    insert into auth.users (instance_id, id, aud, role, email) values
      ('00000000-0000-0000-0000-000000000000', 'e1000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'test.dueno@example.com'),
      ('00000000-0000-0000-0000-000000000000', 'e1000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'test.cajera@example.com');

    insert into profiles (id, full_name) values
      ('e1000000-0000-4000-8000-000000000001', 'Dueño Test'),
      ('e1000000-0000-4000-8000-000000000002', 'Cajera Test')
      -- Con la migración 0012 el trigger ya creó el perfil; aquí solo se asegura el nombre.
      on conflict (id) do update set full_name = excluded.full_name;

    insert into profile_roles (profile_id, role_id)
    select 'e1000000-0000-4000-8000-000000000001', id from roles where code in ('admin', 'barber');
    insert into profile_roles (profile_id, role_id)
    select 'e1000000-0000-4000-8000-000000000002', id from roles where code = 'cashier';

    insert into barbers (id, display_name, commission_rate) values
      ('e2000000-0000-4000-8000-000000000001', 'Barbero Test', 55);

    insert into services (id, name, price, level, duration_minutes, section_id) values
      ('e3000000-0000-4000-8000-000000000001', 'Corte grande (test)',  170, 'large', 40, '31000000-0000-4000-8000-000000000001'),
      ('e3000000-0000-4000-8000-000000000002', 'Corte mediano (test)', 100, 'medium', 40, '31000000-0000-4000-8000-000000000001');

    insert into customers (id, full_name, phone, created_by) values
      ('e4000000-0000-4000-8000-000000000001', 'Cliente Test', '5550199001', 'e1000000-0000-4000-8000-000000000002');

    -- Tarifas vigentes desde 2027 (ganan sobre cualquier tarifa anterior).
    insert into cashier_pay_rates (id, day_type, amount, effective_from, created_by) values
      ('e5000000-0000-4000-8000-000000000001', 'monday_saturday', 200, '2027-01-01', 'e1000000-0000-4000-8000-000000000001'),
      ('e5000000-0000-4000-8000-000000000002', 'sunday',          300, '2027-01-01', 'e1000000-0000-4000-8000-000000000001');

    -- Lunes 2027-03-01 (mañana y tarde) y domingo 2027-03-07.
    insert into daily_closings (id, business_date) values
      ('e6000000-0000-4000-8000-000000000001', '2027-03-01'),
      ('e6000000-0000-4000-8000-000000000002', '2027-03-07');

    insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, status, opened_at, opening_float, closed_at) values
      ('e7000000-0000-4000-8000-000000000001', 'e6000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000002',
       'morning',   'closed', '2027-03-01 09:00-06', 500, '2027-03-01 15:00-06'),
      ('e7000000-0000-4000-8000-000000000002', 'e6000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000002',
       'afternoon', 'closed', '2027-03-01 15:05-06', 680, '2027-03-01 21:00-06'),
      ('e7000000-0000-4000-8000-000000000003', 'e6000000-0000-4000-8000-000000000002', 'e1000000-0000-4000-8000-000000000002',
       'sunday',    'closed', '2027-03-07 10:00-06', 500, '2027-03-07 18:00-06');

    -- Mañana: 500 + 180 (ticket A) = 680, que es el fondo de la tarde.
    insert into shift_handoffs (from_shift_id, to_shift_id, delivered_amount, handoff_note, verified_amount, verified_at) values
      ('e7000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000002', 680, 'Entrega test', 680, '2027-03-01 15:05-06');

    -- Ticket A (mañana): corte grande $170 con $20 de descuento + propina $30 en
    --   efectivo → paga 180 en efectivo.
    -- Ticket B (tarde):  corte mediano $100 en efectivo.
    -- Ticket C (tarde):  corte grande $170 con tarjeta, anulado CON motivo.
    insert into sales (id, cash_shift_id, customer_id, status, paid_at, voided_at, voided_by, void_reason, created_by) values
      ('e8000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000001', 'e4000000-0000-4000-8000-000000000001',
       'paid', '2027-03-01 10:00-06', null, null, null, 'e1000000-0000-4000-8000-000000000002'),
      ('e8000000-0000-4000-8000-000000000002', 'e7000000-0000-4000-8000-000000000002', null,
       'paid', '2027-03-01 16:00-06', null, null, null, 'e1000000-0000-4000-8000-000000000002'),
      ('e8000000-0000-4000-8000-000000000003', 'e7000000-0000-4000-8000-000000000002', null,
       'voided', '2027-03-01 17:00-06', '2027-03-01 17:30-06', 'e1000000-0000-4000-8000-000000000001',
       'Cobro de prueba anulado', 'e1000000-0000-4000-8000-000000000002');

    insert into sale_items (id, sale_id, item_type, service_id, barber_id, quantity, unit_price) values
      ('e9000000-0000-4000-8000-000000000001', 'e8000000-0000-4000-8000-000000000001', 'service',
       'e3000000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000001', 1, 170),
      ('e9000000-0000-4000-8000-000000000002', 'e8000000-0000-4000-8000-000000000002', 'service',
       'e3000000-0000-4000-8000-000000000002', 'e2000000-0000-4000-8000-000000000001', 1, 100),
      ('e9000000-0000-4000-8000-000000000003', 'e8000000-0000-4000-8000-000000000003', 'service',
       'e3000000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000001', 1, 170);

    insert into sale_discounts (sale_item_id, amount, reason, authorized_by, created_by) values
      ('e9000000-0000-4000-8000-000000000001', 20, 'Descuento test',
       'e1000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000002');

    insert into tips (id, sale_id, barber_id, method, amount) values
      ('ea000000-0000-4000-8000-000000000001', 'e8000000-0000-4000-8000-000000000001',
       'e2000000-0000-4000-8000-000000000001', 'cash', 30);

    insert into sale_payments (sale_id, method, amount, terminal_voucher) values
      ('e8000000-0000-4000-8000-000000000001', 'cash', 180, null),
      ('e8000000-0000-4000-8000-000000000002', 'cash', 100, null),
      ('e8000000-0000-4000-8000-000000000003', 'card', 170, 'TEST-VOUCHER');

    -- Tarde: gasto de $40.
    insert into cash_movements (cash_shift_id, movement_type, amount, description, created_by) values
      ('e7000000-0000-4000-8000-000000000002', 'expense', 40, 'Gasto test', 'e1000000-0000-4000-8000-000000000002');

    -- Comisiones de los tickets B y C, y reversión de C (la de A se prueba abajo).
    insert into commissions (id, sale_item_id, base_amount, commission_rate, amount, earned_at) values
      ('eb000000-0000-4000-8000-000000000002', 'e9000000-0000-4000-8000-000000000002', 100, 55, 55, '2027-03-01 16:00-06');
    insert into commissions (id, sale_item_id, base_amount, commission_rate, amount, earned_at) values
      ('eb000000-0000-4000-8000-000000000003', 'e9000000-0000-4000-8000-000000000003', 170, 55, 94, '2027-03-01 17:00-06');
    insert into commissions (id, sale_item_id, entry_type, reverses_commission_id, base_amount, commission_rate, amount, earned_at) values
      ('eb000000-0000-4000-8000-000000000004', 'e9000000-0000-4000-8000-000000000003', 'reversal',
       'eb000000-0000-4000-8000-000000000003', 170, 55, -94, '2027-03-01 17:30-06');

    -- =============================================================================
    -- 1. Restricciones (6)
    -- =============================================================================
    v_res := v_res || throws_ok(
      $$insert into customers (full_name, phone, created_by)
        values ('Otro Cliente', '5550199001', 'e1000000-0000-4000-8000-000000000002')$$,
      '23505', null, 'Teléfono de cliente duplicado: rechazado');

    v_res := v_res || throws_ok(
      $$insert into sale_payments (sale_id, method, amount)
        values ('e8000000-0000-4000-8000-000000000002', 'cash', -10)$$,
      '23514', null, 'Pago con monto negativo: rechazado');

    v_res := v_res || throws_ok(
      $$insert into services (name, price, level, duration_minutes, section_id) values ('Servicio negativo (test)', -1, 'large', 40, '31000000-0000-4000-8000-000000000001')$$,
      '23514', null, 'Precio de servicio negativo: rechazado');

    v_res := v_res || throws_ok(
      $$update sales set status = 'voided', voided_at = now(),
               voided_by = 'e1000000-0000-4000-8000-000000000001'
        where id = 'e8000000-0000-4000-8000-000000000002'$$,
      '23514', null, 'Anulación sin motivo: rechazada');

    -- =============================================================================
    -- 2. Comisión: 55% sobre el precio SIN descuento, en pesos enteros (4)
    -- =============================================================================
    v_res := v_res || "is"(
      (select round(si.unit_price * b.commission_rate / 100)
       from sale_items si join barbers b on b.id = si.barber_id
       where si.id = 'e9000000-0000-4000-8000-000000000001'),
      94::numeric,
      'Comisión de corte grande $170 al 55% = $94 (aunque el ticket tenga $20 de descuento)');

    v_res := v_res || "is"(
      (select round(si.unit_price * b.commission_rate / 100)
       from sale_items si join barbers b on b.id = si.barber_id
       where si.id = 'e9000000-0000-4000-8000-000000000002'),
      55::numeric,
      'Comisión de corte mediano $100 al 55% = $55');

    v_res := v_res || throws_ok(
      $$insert into commissions (sale_item_id, base_amount, commission_rate, amount, earned_at)
        values ('e9000000-0000-4000-8000-000000000001', 170, 55, 93.50, now())$$,
      '23514', null, 'Comisión con centavos ($93.50): rechazada');

    v_res := v_res || lives_ok(
      $$insert into commissions (id, sale_item_id, base_amount, commission_rate, amount, earned_at)
        values ('eb000000-0000-4000-8000-000000000001', 'e9000000-0000-4000-8000-000000000001',
                170, 55, 94, '2027-03-01 10:00-06')$$,
      'Comisión de $94 sobre $170: aceptada');

    -- Comisión editada o borrada (completa la sección 1).
    v_res := v_res || throws_ok(
      $$update commissions set amount = 100 where id = 'eb000000-0000-4000-8000-000000000001'$$,
      'P0001', null, 'Comisión editada: rechazada');

    v_res := v_res || throws_ok(
      $$delete from commissions where id = 'eb000000-0000-4000-8000-000000000001'$$,
      'P0001', null, 'Comisión borrada: rechazada');

    -- =============================================================================
    -- 3. Pago de cajeros por turno (5)
    -- =============================================================================
    v_res := v_res || throws_ok(
      $$insert into cashier_payments (cash_shift_id, pay_rate_id, amount)
        values ('e7000000-0000-4000-8000-000000000001', 'e5000000-0000-4000-8000-000000000002', 300)$$,
      '23514', null, 'Tarifa de domingo en turno de mañana: rechazada');

    -- Pago de los dos turnos del lunes con la tarifa vigente de su tipo de turno.
    v_res := v_res || lives_ok(
      $$insert into cashier_payments (cash_shift_id, pay_rate_id, amount)
        select cs.id, r.id, r.amount
        from cash_shifts cs
        join daily_closings dc on dc.id = cs.daily_closing_id
        cross join lateral (
          select id, amount from cashier_pay_rates
          where day_type = case when cs.shift_type = 'sunday' then 'sunday' else 'monday_saturday' end
            and effective_from <= dc.business_date
          order by effective_from desc limit 1
        ) r
        where cs.id in ('e7000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000002')$$,
      'Pago de los turnos de mañana y tarde con la tarifa vigente: aceptado');

    v_res := v_res || "is"(
      (select array_agg(amount order by cash_shift_id) from cashier_payments
       where cash_shift_id in ('e7000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000002')),
      array[200, 200]::numeric[],
      'Cajera de lunes a sábado: $200 por turno (mañana y tarde = 2 pagos)');

    v_res := v_res || lives_ok(
      $$insert into cashier_payments (cash_shift_id, pay_rate_id, amount)
        values ('e7000000-0000-4000-8000-000000000003', 'e5000000-0000-4000-8000-000000000002', 300)$$,
      'Pago del turno de domingo con la tarifa de domingo: aceptado');

    v_res := v_res || "is"(
      (select amount from cashier_payments where cash_shift_id = 'e7000000-0000-4000-8000-000000000003'),
      300::numeric,
      'Cajero de domingo: $300 por turno');

    -- =============================================================================
    -- 4. Cuadre del día (4)
    --    Esperado = fondo del turno de mañana + pagos en efectivo de tickets
    --    pagados − salidas + entradas = 500 + (180 + 100) − 40 = 740.
    --    (Las propinas en efectivo ya están dentro de los pagos del ticket.)
    -- =============================================================================
    v_res := v_res || "is"(
      (select sum(amount) from sale_payments where sale_id = 'e8000000-0000-4000-8000-000000000001'),
      (select sum(si.unit_price * si.quantity) - coalesce(sum(d.amount), 0)
              + (select coalesce(sum(amount), 0) from tips where sale_id = 'e8000000-0000-4000-8000-000000000001')
       from sale_items si left join sale_discounts d on d.sale_item_id = si.id
       where si.sale_id = 'e8000000-0000-4000-8000-000000000001'),
      'Ticket: pagos = líneas − descuentos + propinas (170 − 20 + 30 = 180)');

    v_res := v_res || "is"(
      (select opening_float from cash_shifts
        where daily_closing_id = 'e6000000-0000-4000-8000-000000000001' and shift_type = 'morning')
       + (select coalesce(sum(sp.amount), 0)
          from sale_payments sp
          join sales v on v.id = sp.sale_id
          join cash_shifts cs on cs.id = v.cash_shift_id
          where cs.daily_closing_id = 'e6000000-0000-4000-8000-000000000001'
            and v.status = 'paid' and sp.method = 'cash')
       + (select coalesce(sum(case when cm.movement_type = 'income' then cm.amount else -cm.amount end), 0)
          from cash_movements cm
          join cash_shifts cs on cs.id = cm.cash_shift_id
          where cs.daily_closing_id = 'e6000000-0000-4000-8000-000000000001'),
      740::numeric, 'Efectivo esperado del día = $740');

    v_res := v_res || throws_ok(
      $$update daily_closings
        set status = 'closed', folio = 'TEST-1', closed_at = now(),
            closed_by = 'e1000000-0000-4000-8000-000000000001',
            expected_cash_snapshot = 740, counted_cash = 730,
            envelope_register_amount = 730, envelope_barbers_amount = 0, envelope_products_amount = 0
        where id = 'e6000000-0000-4000-8000-000000000001'$$,
      '23514', null, 'Cierre con diferencia de $10 sin responsable: rechazado');

    v_res := v_res || lives_ok(
      $$update daily_closings
        set status = 'closed', folio = 'TEST-1', closed_at = now(),
            closed_by = 'e1000000-0000-4000-8000-000000000001',
            expected_cash_snapshot = 740,
            counted_cash = 740,
            envelope_register_amount = 740, envelope_barbers_amount = 0, envelope_products_amount = 0
        where id = 'e6000000-0000-4000-8000-000000000001'$$,
      'Cierre del día cuadrado (contado = esperado = $740): aceptado');

    -- =============================================================================
    -- 5. Liquidación semanal (2)
    --    Comisiones 94 + 55 + 94 − 94 (reversión) = 149; propina 30; saldo a
    --    favor 15; recarga −50 → neto 144. Se pagan 140 y quedan 4 pendientes.
    -- =============================================================================
    insert into barber_settlements (id, barber_id, period_start, period_end, paid_amount, paid_at, paid_by) values
      ('ec000000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000001',
       '2027-03-01', '2027-03-07', 140, '2027-03-07 17:00-06', 'e1000000-0000-4000-8000-000000000001');

    update commissions set settlement_id = 'ec000000-0000-4000-8000-000000000001'
    where sale_item_id in (select id from sale_items where barber_id = 'e2000000-0000-4000-8000-000000000001')
      and settlement_id is null;
    update tips set settlement_id = 'ec000000-0000-4000-8000-000000000001'
    where barber_id = 'e2000000-0000-4000-8000-000000000001' and settlement_id is null;

    insert into barber_deductions (barber_id, deduction_type, amount, description, settlement_id, created_by) values
      ('e2000000-0000-4000-8000-000000000001', 'recharge', 50, 'Recarga test',
       'ec000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000001');

    insert into barber_pending_balances (barber_id, amount, reason, origin_settlement_id, applied_settlement_id, created_by) values
      ('e2000000-0000-4000-8000-000000000001', 15, 'Saldo anterior test', null,
       'ec000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000001'),
      ('e2000000-0000-4000-8000-000000000001', 4, 'Cambio pendiente test',
       'ec000000-0000-4000-8000-000000000001', null, 'e1000000-0000-4000-8000-000000000001');

    v_res := v_res || "is"(
      (
        (select coalesce(sum(amount), 0) from commissions
         where settlement_id = 'ec000000-0000-4000-8000-000000000001')
      + (select coalesce(sum(amount), 0) from tips
         where settlement_id = 'ec000000-0000-4000-8000-000000000001')
      + (select coalesce(sum(amount), 0) from barber_pending_balances
         where applied_settlement_id = 'ec000000-0000-4000-8000-000000000001')
      - (select coalesce(sum(amount), 0) from barber_deductions
         where settlement_id = 'ec000000-0000-4000-8000-000000000001')
      ),
      144::numeric,
      'Neto del barbero = comisiones (con reversión) + propinas + saldo a favor − recarga = $144');

    v_res := v_res || "is"(
      (select paid_amount from barber_settlements where id = 'ec000000-0000-4000-8000-000000000001')
      + (select sum(amount) from barber_pending_balances
         where origin_settlement_id = 'ec000000-0000-4000-8000-000000000001'),
      (
        (select coalesce(sum(amount), 0) from commissions
         where settlement_id = 'ec000000-0000-4000-8000-000000000001')
      + (select coalesce(sum(amount), 0) from tips
         where settlement_id = 'ec000000-0000-4000-8000-000000000001')
      + (select coalesce(sum(amount), 0) from barber_pending_balances
         where applied_settlement_id = 'ec000000-0000-4000-8000-000000000001')
      - (select coalesce(sum(amount), 0) from barber_deductions
         where settlement_id = 'ec000000-0000-4000-8000-000000000001')
      ),
      'Pagado ($140) + saldo pendiente nuevo ($4) = neto');

    -- =========================================================================
    -- 03 · Permisos por rol (135 pruebas). Datos propios: ids f…, abril 2027.
    --      Cada prueba corre como el usuario real de la API (SET LOCAL ROLE
    --      authenticated + request.jwt.claims) en su propia subtransacción,
    --      que siempre se deshace (equivale a BEGIN ... ROLLBACK por prueba).
    --      Resultado: 'ok', '0 filas' (RLS ocultó la fila) o el código de error.
    -- =========================================================================
    -- Si en el proyecto hay un turno abierto, se cierra (se deshace al final).
    update cash_shifts set status = 'closed', closed_at = now() where status = 'open';

    insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data) values
      ('00000000-0000-0000-0000-000000000000', 'f1000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'permisos.dueno@example.com',    '{"full_name":"Dueño Permisos"}'),
      ('00000000-0000-0000-0000-000000000000', 'f1000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'permisos.barbero1@example.com', '{"full_name":"Barbero Uno"}'),
      ('00000000-0000-0000-0000-000000000000', 'f1000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'permisos.barbero2@example.com', '{"full_name":"Barbero Dos"}'),
      ('00000000-0000-0000-0000-000000000000', 'f1000000-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'permisos.cajera1@example.com',  '{"full_name":"Cajera En Turno"}'),
      ('00000000-0000-0000-0000-000000000000', 'f1000000-0000-4000-8000-000000000005', 'authenticated', 'authenticated', 'permisos.cajera2@example.com',  '{"full_name":"Cajera Sin Turno"}'),
      ('00000000-0000-0000-0000-000000000000', 'f1000000-0000-4000-8000-000000000006', 'authenticated', 'authenticated', 'permisos.sinrol@example.com',   '{"full_name":"Usuario Sin Rol"}');

    -- 0012 ya creó los perfiles; esto solo asegura el nombre.
    insert into profiles (id, full_name) values
      ('f1000000-0000-4000-8000-000000000001', 'Dueño Permisos'),
      ('f1000000-0000-4000-8000-000000000002', 'Barbero Uno'),
      ('f1000000-0000-4000-8000-000000000003', 'Barbero Dos'),
      ('f1000000-0000-4000-8000-000000000004', 'Cajera En Turno'),
      ('f1000000-0000-4000-8000-000000000005', 'Cajera Sin Turno'),
      ('f1000000-0000-4000-8000-000000000006', 'Usuario Sin Rol')
      on conflict (id) do update set full_name = excluded.full_name;

    -- Dueño: admin + barber (P5). Barberos: barber. Cajeras: cashier. Sin rol: nada.
    insert into profile_roles (profile_id, role_id)
    select p.id::uuid, r.id
    from (values
      ('f1000000-0000-4000-8000-000000000001', 'admin'),
      ('f1000000-0000-4000-8000-000000000001', 'barber'),
      ('f1000000-0000-4000-8000-000000000002', 'barber'),
      ('f1000000-0000-4000-8000-000000000003', 'barber'),
      ('f1000000-0000-4000-8000-000000000004', 'cashier'),
      ('f1000000-0000-4000-8000-000000000005', 'cashier')
    ) as p(id, code)
    join roles r on r.code = p.code;

    insert into barbers (id, profile_id, display_name, commission_rate) values
      ('f2000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', 'Dueño (permisos)', 100),
      ('f2000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000002', 'Barbero Uno',       55),
      ('f2000000-0000-4000-8000-000000000003', 'f1000000-0000-4000-8000-000000000003', 'Barbero Dos',       55);

    insert into services (id, name, price, level, duration_minutes, section_id) values
      ('f3000000-0000-4000-8000-000000000001', 'Corte (prueba permisos)', 150, 'large', 40, '31000000-0000-4000-8000-000000000001'),
      ('f3000000-0000-4000-8000-000000000002', 'Barba (prueba permisos)', 100, 'medium', 20, '31000000-0000-4000-8000-000000000001');

    insert into customers (id, full_name, phone, created_by) values
      ('f4000000-0000-4000-8000-000000000001', 'Cliente Permisos', '5550199301', 'f1000000-0000-4000-8000-000000000004');

    -- Domingo 4 (turno cerrado de la cajera 2) y lunes 5 (turno de mañana ABIERTO
    -- de la cajera 1).
    insert into daily_closings (id, business_date) values
      ('f6000000-0000-4000-8000-000000000001', '2027-04-04'),
      ('f6000000-0000-4000-8000-000000000002', '2027-04-05');

    insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, status, opened_at, opening_float, closed_at) values
      ('f7000000-0000-4000-8000-000000000001', 'f6000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000005',
       'sunday', 'closed', '2027-04-04 10:00-06', 500, '2027-04-04 18:00-06'),
      ('f7000000-0000-4000-8000-000000000002', 'f6000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000004',
       'morning', 'open', '2027-04-05 09:00-06', 500, null);

    -- Citas:
    --   A1: del barbero 1, creada por él.          A2: del barbero 2, creada por él.
    --   A3: del barbero 1, creada por la cajera 1. A4: del dueño, creada por él.
    -- Motivo de cancelación propio: los reales pueden estar desactivados.
    insert into cancellation_reasons (id, code, name, sort_order) values
      ('f3200000-0000-4000-8000-000000000001', 'prueba_03', 'Motivo de prueba (03)', 90);

    insert into appointments (id, customer_id, barber_id, scheduled_at, ends_at, created_by) values
      ('f8000000-0000-4000-8000-000000000001', 'f4000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000002', '2027-04-10 10:00-06', '2027-04-10 10:40-06', 'f1000000-0000-4000-8000-000000000002'),
      ('f8000000-0000-4000-8000-000000000002', 'f4000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000003', '2027-04-10 11:00-06', '2027-04-10 11:40-06', 'f1000000-0000-4000-8000-000000000003'),
      ('f8000000-0000-4000-8000-000000000003', 'f4000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000002', '2027-04-10 12:00-06', '2027-04-10 12:40-06', 'f1000000-0000-4000-8000-000000000004'),
      ('f8000000-0000-4000-8000-000000000004', 'f4000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000001', '2027-04-10 13:00-06', '2027-04-10 13:40-06', 'f1000000-0000-4000-8000-000000000001');

    insert into appointment_services (appointment_id, service_id, quoted_price)
    select id, 'f3000000-0000-4000-8000-000000000001', 150
    from appointments where id::text like 'f8000000-%';

    -- Tickets del turno abierto: uno abierto (con un corte) y uno cobrado.
    insert into sales (id, cash_shift_id, status, paid_at, created_by) values
      ('fa000000-0000-4000-8000-000000000001', 'f7000000-0000-4000-8000-000000000002', 'open', null,                  'f1000000-0000-4000-8000-000000000004'),
      ('fa000000-0000-4000-8000-000000000002', 'f7000000-0000-4000-8000-000000000002', 'paid', '2027-04-05 10:00-06', 'f1000000-0000-4000-8000-000000000004');

    insert into sale_items (id, sale_id, item_type, service_id, barber_id, quantity, unit_price) values
      ('fb000000-0000-4000-8000-000000000001', 'fa000000-0000-4000-8000-000000000001', 'service',
       'f3000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000002', 1, 150),
      ('fb000000-0000-4000-8000-000000000002', 'fa000000-0000-4000-8000-000000000002', 'service',
       'f3000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000002', 1, 150);

    -- Una fila más en las tablas que aún no tienen datos de esta prueba, para que
    -- la sección G (usuario sin rol) pruebe contra filas reales.
    insert into products (id, name, sale_price) values
      ('fc000000-0000-4000-8000-000000000001', 'Cera (prueba permisos)', 120);
    insert into shift_handoffs (from_shift_id, delivered_amount, handoff_note) values
      ('f7000000-0000-4000-8000-000000000002', 500, 'Entrega (prueba permisos)');
    insert into cash_movements (cash_shift_id, movement_type, amount, description, created_by) values
      ('f7000000-0000-4000-8000-000000000002', 'income', 50, 'Ingreso (prueba permisos)', 'f1000000-0000-4000-8000-000000000004');
    insert into sale_discounts (sale_item_id, amount, reason, authorized_by, created_by) values
      ('fb000000-0000-4000-8000-000000000002', 10, 'Descuento (prueba permisos)',
       'f1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000004');
    insert into sale_payments (sale_id, method, amount) values
      ('fa000000-0000-4000-8000-000000000002', 'cash', 140);
    insert into tips (sale_id, barber_id, method, amount) values
      ('fa000000-0000-4000-8000-000000000002', 'f2000000-0000-4000-8000-000000000002', 'cash', 20);

    for prueba in
      select c.descripcion, c.sentencia, c.esperado, c.preparar, c.verificar,
        case c.usuario
          when 'dueno'    then 'f1000000-0000-4000-8000-000000000001'
          when 'barbero1' then 'f1000000-0000-4000-8000-000000000002'
          when 'barbero2' then 'f1000000-0000-4000-8000-000000000003'
          when 'cajera1'  then 'f1000000-0000-4000-8000-000000000004'
          when 'cajera2'  then 'f1000000-0000-4000-8000-000000000005'
          when 'sinrol'   then 'f1000000-0000-4000-8000-000000000006'
        end::uuid as usuario_id
      from (
      select * from (values
        -- ===========================================================================
        -- A. Citas: barbero (prueba obligatoria 1 a 4)
        -- ===========================================================================
        (1, 'barbero1', '1. Barbero intenta modificar una cita (la hora de una cita suya que registró la cajera): rechazado',
         $q$update appointments set scheduled_at = scheduled_at + interval '1 hour' where id = 'f8000000-0000-4000-8000-000000000003'$q$,
         '0 filas', null, null),
        (2, 'barbero1', '2. Barbero modifica su propia cita (cambia la hora): rechazado',
         $q$update appointments set scheduled_at = scheduled_at + interval '1 hour' where id = 'f8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (3, 'barbero1', '2b. Barbero cancela su propia cita y a la vez cambia la hora: rechazado',
         $q$update appointments set status = 'cancelled', scheduled_at = scheduled_at + interval '1 hour' where id = 'f8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (4, 'barbero1', '2c. Barbero reasigna su propia cita a otro barbero: rechazado',
         $q$update appointments set barber_id = 'f2000000-0000-4000-8000-000000000003' where id = 'f8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (5, 'barbero1', '2d. Barbero cambia las notas de su propia cita: rechazado',
         $q$update appointments set notes = 'Otro cliente' where id = 'f8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (6, 'barbero1', '2e. Barbero cambia el precio del servicio de su propia cita: rechazado',
         $q$update appointment_services set quoted_price = 1 where appointment_id = 'f8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (7, 'barbero1', '2f. Barbero agrega otro servicio a su propia cita ya creada: rechazado',
         $q$insert into appointment_services (appointment_id, service_id, quoted_price) values ('f8000000-0000-4000-8000-000000000001', 'f3000000-0000-4000-8000-000000000002', 100)$q$,
         '42501', null, null),
        (8, 'barbero1', '3. Barbero modifica una cita ajena (de otro barbero): rechazado',
         $q$update appointments set scheduled_at = scheduled_at + interval '1 hour' where id = 'f8000000-0000-4000-8000-000000000002'$q$,
         '0 filas', null, null),
        (9, 'barbero1', '4. Barbero elimina (cancela) una cita que no creó: rechazado',
         $q$update appointments set status = 'cancelled' where id = 'f8000000-0000-4000-8000-000000000003'$q$,
         '0 filas', null, null),
        (10, 'barbero1', '4b. Barbero elimina (cancela) una cita de otro barbero: rechazado',
         $q$update appointments set status = 'cancelled' where id = 'f8000000-0000-4000-8000-000000000002'$q$,
         '0 filas', null, null),
        (11, 'barbero1', '4c. Barbero borra físicamente su propia cita (DELETE): rechazado; eliminar es cancelar (P3)',
         $q$delete from appointments where id = 'f8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (12, 'barbero1', 'Control: barbero cancela su propia cita (P3): permitido, guarda quién y cuándo',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'f3200000-0000-4000-8000-000000000001' where id = 'f8000000-0000-4000-8000-000000000001'$q$,
         'ok', null,
         $q$select status = 'cancelled' and cancelled_by = 'f1000000-0000-4000-8000-000000000002' and cancelled_at is not null
                   and updated_by = 'f1000000-0000-4000-8000-000000000002' and scheduled_at = '2027-04-10 10:00-06'
            from appointments where id = 'f8000000-0000-4000-8000-000000000001'$q$),
        (13, 'barbero1', 'Barbero cancela su cita e intenta poner otro responsable y otra fecha: rechazado (esas columnas no se pueden enviar desde 0015)',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'f3200000-0000-4000-8000-000000000001', cancelled_by = 'f1000000-0000-4000-8000-000000000004', cancelled_at = '2020-01-01' where id = 'f8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (14, 'barbero1', 'Control: barbero crea una cita para él, con su servicio: permitido',
         $q$insert into appointments (id, customer_id, barber_id, scheduled_at, ends_at, created_by) values ('f8000000-0000-4000-8000-000000000009', 'f4000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000002', '2027-04-12 10:00-06', '2027-04-12 11:00-06', 'f1000000-0000-4000-8000-000000000002');
            insert into appointment_services (appointment_id, service_id, quoted_price) values ('f8000000-0000-4000-8000-000000000009', 'f3000000-0000-4000-8000-000000000001', 150), ('f8000000-0000-4000-8000-000000000009', 'f3000000-0000-4000-8000-000000000002', 100)$q$,
         'ok', null,
         $q$select count(*) = 2 from appointment_services where appointment_id = 'f8000000-0000-4000-8000-000000000009'$q$),
        (15, 'barbero1', 'Barbero crea una cita para otro barbero: rechazado',
         $q$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('f4000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000003', '2027-04-12 11:00-06', '2027-04-12 11:40-06', 'f1000000-0000-4000-8000-000000000002')$q$,
         '42501', null, null),
        (16, 'barbero1', 'Barbero crea una cita a nombre de otra persona: rechazado',
         $q$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('f4000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000002', '2027-04-12 11:00-06', '2027-04-12 11:40-06', 'f1000000-0000-4000-8000-000000000004')$q$,
         '42501', null, null),
        (17, 'dueno', 'Dueño (admin y barbero) modifica una cita: permitido desde 0015, queda a su nombre',
         $q$update appointments set scheduled_at = scheduled_at + interval '1 hour', ends_at = ends_at + interval '1 hour' where id = 'f8000000-0000-4000-8000-000000000004'$q$,
         'ok', null,
   $q$select updated_by = 'f1000000-0000-4000-8000-000000000001' and scheduled_at = '2027-04-10 14:00-06' from appointments where id = 'f8000000-0000-4000-8000-000000000004'$q$),
        (18, 'dueno', 'Control: dueño cancela su propia cita como barbero: permitido',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'f3200000-0000-4000-8000-000000000001' where id = 'f8000000-0000-4000-8000-000000000004'$q$,
         'ok', null, null),
        -- ===========================================================================
        -- B. Citas: cajero (prueba obligatoria 5) y otros usuarios
        -- ===========================================================================
        (19, 'cajera1', '5. Cajero en turno modifica una cita (hora y barbero): permitido',
         $q$update appointments set scheduled_at = scheduled_at + interval '3 hours', ends_at = ends_at + interval '3 hours', barber_id = 'f2000000-0000-4000-8000-000000000002' where id = 'f8000000-0000-4000-8000-000000000002'$q$,
         'ok', null,
         $q$select barber_id = 'f2000000-0000-4000-8000-000000000002' and updated_by = 'f1000000-0000-4000-8000-000000000004'
            from appointments where id = 'f8000000-0000-4000-8000-000000000002'$q$),
        (20, 'cajera1', '5b. Cajero en turno cambia el servicio de una cita: permitido',
         $q$update appointment_services set service_id = 'f3000000-0000-4000-8000-000000000002', quoted_price = 100 where appointment_id = 'f8000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (21, 'cajera1', '5c. Cajero en turno cancela una cita: permitido, queda a su nombre',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'f3200000-0000-4000-8000-000000000001' where id = 'f8000000-0000-4000-8000-000000000003'$q$,
         'ok', null,
         $q$select cancelled_by = 'f1000000-0000-4000-8000-000000000004' from appointments where id = 'f8000000-0000-4000-8000-000000000003'$q$),
        (22, 'cajera1', '5d. Cajero en turno cambia quién creó una cita: rechazado',
         $q$update appointments set created_by = 'f1000000-0000-4000-8000-000000000004' where id = 'f8000000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (23, 'cajera2', 'Cajero sin turno abierto en la tienda modifica una cita: rechazado',
         $q$update appointments set scheduled_at = scheduled_at + interval '1 hour' where id = 'f8000000-0000-4000-8000-000000000002'$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (24, 'sinrol', 'Usuario sin rol no ve ninguna cita',
         $q$select * from appointments$q$,
         '0 filas', null, null),
        (25, 'sinrol', 'Usuario sin rol crea una cita: rechazado',
         $q$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('f4000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000002', '2027-04-12 11:00-06', '2027-04-12 11:40-06', 'f1000000-0000-4000-8000-000000000006')$q$,
         '42501', null, null),
        -- ===========================================================================
        -- C. Caja (prueba obligatoria 6)
        -- ===========================================================================
        (26, 'cajera2', '6. Cajero sin turno abierto en la tienda registra un gasto en el turno (ya cerrado) de otra: rechazado',
         $q$insert into cash_movements (cash_shift_id, movement_type, amount, description, created_by) values ('f7000000-0000-4000-8000-000000000002', 'expense', 10, 'Gasto', 'f1000000-0000-4000-8000-000000000005')$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (27, 'cajera2', '6b. Cajero sin turno abierto en la tienda opera caja (registra un gasto en su turno ya cerrado): rechazado',
         $q$insert into cash_movements (cash_shift_id, movement_type, amount, description, created_by) values ('f7000000-0000-4000-8000-000000000001', 'expense', 10, 'Gasto', 'f1000000-0000-4000-8000-000000000005')$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (28, 'cajera2', '6c. Cajero sin turno abierto en la tienda crea un ticket: rechazado',
         $q$insert into sales (cash_shift_id, created_by) values ('f7000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000005')$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (29, 'cajera2', '6d. Cajero sin turno abierto en la tienda actualiza el cuadre del día: rechazado',
         $q$update daily_closings set counted_cash = 0 where id = 'f6000000-0000-4000-8000-000000000002'$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (30, 'barbero1', '6e. Barbero (sin rol de cajero) opera caja: rechazado',
         $q$insert into cash_movements (cash_shift_id, movement_type, amount, description, created_by) values ('f7000000-0000-4000-8000-000000000002', 'expense', 10, 'Gasto', 'f1000000-0000-4000-8000-000000000002')$q$,
         '42501', null, null),
        (31, 'cajera1', 'Control: cajero en turno registra un gasto en su turno: permitido',
         $q$insert into cash_movements (cash_shift_id, movement_type, amount, description, created_by) values ('f7000000-0000-4000-8000-000000000002', 'expense', 10, 'Gasto', 'f1000000-0000-4000-8000-000000000004')$q$,
         'ok', null, null),
        (32, 'cajera1', 'Cajero en turno registra un movimiento en un turno que no es el suyo: rechazado',
         $q$insert into cash_movements (cash_shift_id, movement_type, amount, description, created_by) values ('f7000000-0000-4000-8000-000000000001', 'expense', 10, 'Gasto', 'f1000000-0000-4000-8000-000000000004')$q$,
         '42501', null, null),
        (33, 'cajera1', 'Cajero en turno registra un movimiento a nombre de otra persona: rechazado',
         $q$insert into cash_movements (cash_shift_id, movement_type, amount, description, created_by) values ('f7000000-0000-4000-8000-000000000002', 'expense', 10, 'Gasto', 'f1000000-0000-4000-8000-000000000005')$q$,
         '42501', null, null),
        (34, 'cajera1', 'Control: cajero en turno crea un ticket en su turno: permitido',
         $q$insert into sales (cash_shift_id, created_by) values ('f7000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000004')$q$,
         'ok', null, null),
        (35, 'cajera1', 'Cajero en turno cambia el fondo inicial de su turno: rechazado',
         $q$update cash_shifts set opening_float = 0 where id = 'f7000000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (36, 'cajera1', 'Cajero en turno cierra su turno con UPDATE directo: rechazado (solo con cerrar_turno, 0019)',
         $q$update cash_shifts set status = 'closed', closed_at = now() where id = 'f7000000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (37, 'cajera1', 'Ningún rol escribe comisiones directamente (cajero en turno): rechazado',
         $q$insert into commissions (sale_item_id, base_amount, commission_rate, amount, earned_at) values ('fb000000-0000-4000-8000-000000000001', 150, 55, 83, now())$q$,
         '42501', null, null),
        (38, 'dueno', 'Ningún rol escribe comisiones directamente (dueño/admin): rechazado',
         $q$insert into commissions (sale_item_id, base_amount, commission_rate, amount, earned_at) values ('fb000000-0000-4000-8000-000000000001', 150, 55, 83, now())$q$,
         '42501', null, null),
        (39, 'cajera1', 'Ningún rol escribe movimientos de inventario directamente: rechazado',
         $q$insert into inventory_movements (product_id, movement_type, quantity, reason, created_by) values (gen_random_uuid(), 'adjustment', 1, 'Ajuste', 'f1000000-0000-4000-8000-000000000004')$q$,
         '42501', null, null),
        (40, 'dueno', 'Ningún rol escribe en la bitácora directamente: rechazado',
         $q$insert into audit_logs (table_name, record_id, action, new_data) values ('sales', gen_random_uuid(), 'insert', '{}')$q$,
         '42501', null, null),
        -- ===========================================================================
        -- D. Un solo cajero activo (prueba obligatoria 8)
        -- ===========================================================================
        (41, 'cajera2', '8. Dos cajeros con turno abierto a la vez (la cajera 2 abre mientras la 1 tiene turno): rechazado',
         $q$insert into cash_shifts (daily_closing_id, cashier_id, shift_type, opening_float) values ('f6000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000005', 'afternoon', 500)$q$,
         '23505', null, null),
        (42, 'cajera2', 'Control: cajero abre su turno cuando no hay otro abierto: permitido',
         $q$insert into cash_shifts (daily_closing_id, cashier_id, shift_type, opening_float) values ('f6000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000005', 'afternoon', 500)$q$,
         'ok',
         $q$update cash_shifts set status = 'closed', closed_at = now() where id = 'f7000000-0000-4000-8000-000000000002'$q$,
         null),
        (43, 'cajera2', 'Cajero abre un turno a nombre de otro cajero: rechazado',
         $q$insert into cash_shifts (daily_closing_id, cashier_id, shift_type, opening_float) values ('f6000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000004', 'afternoon', 500)$q$,
         '42501',
         $q$update cash_shifts set status = 'closed', closed_at = now() where id = 'f7000000-0000-4000-8000-000000000002'$q$,
         null),
        (44, 'barbero1', 'Barbero (sin rol de cajero) abre un turno: rechazado',
         $q$insert into cash_shifts (daily_closing_id, cashier_id, shift_type, opening_float) values ('f6000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000002', 'afternoon', 500)$q$,
         '42501',
         $q$update cash_shifts set status = 'closed', closed_at = now() where id = 'f7000000-0000-4000-8000-000000000002'$q$,
         null),
        -- ===========================================================================
        -- E. Funciones administrativas (prueba obligatoria 7)
        -- ===========================================================================
        (45, 'cajera1', '7. Usuario sin rol admin se asigna el rol admin: rechazado',
         $q$insert into profile_roles (profile_id, role_id) select 'f1000000-0000-4000-8000-000000000004', id from roles where code = 'admin'$q$,
         '42501', null, null),
        (46, 'barbero1', '7b. Usuario sin rol admin cambia el precio de un servicio: rechazado',
         $q$update services set price = 1 where id = 'f3000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (47, 'cajera1', '7c. Usuario sin rol admin cambia el porcentaje de comisión de un barbero: rechazado',
         $q$update barbers set commission_rate = 100 where id = 'f2000000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (48, 'cajera1', '7d. Usuario sin rol admin autoriza un descuento (se pone él como autorizador): rechazado',
         $q$insert into sale_discounts (sale_item_id, amount, reason, authorized_by, created_by) values ('fb000000-0000-4000-8000-000000000001', 10, 'Descuento', 'f1000000-0000-4000-8000-000000000004', 'f1000000-0000-4000-8000-000000000004')$q$,
         '42501', null, null),
        (49, 'sinrol', '7e. Usuario sin rol lee la bitácora (audit_logs): rechazado',
         $q$select * from audit_logs$q$,
         '42501', null, null),
        (50, 'cajera1', '7f. Cajero lee la bitácora (audit_logs): rechazado',
         $q$select * from audit_logs$q$,
         '42501', null, null),
        (51, 'barbero1', '7g. Barbero ve los perfiles de otras personas: rechazado',
         $q$select * from profiles where id <> 'f1000000-0000-4000-8000-000000000002'$q$,
         '0 filas', null, null),
        (52, 'cajera1', '7h. Cajero en turno registra un descuento diciendo que lo autorizó el dueño: rechazado (la base no puede comprobarlo; P9/P33)',
         $q$insert into sale_discounts (sale_item_id, amount, reason, authorized_by, created_by) values ('fb000000-0000-4000-8000-000000000001', 10, 'Descuento', 'f1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000004')$q$,
         '42501', null, null),
        -- ===========================================================================
        -- F. Anulación de tickets (P32: solo quién la registra)
        -- ===========================================================================
        (53, 'cajera1', 'P32: cajero en turno registra la anulación de un ticket de su turno a su nombre: permitido',
         $q$update sales set status = 'voided', voided_at = now(), voided_by = 'f1000000-0000-4000-8000-000000000004', void_reason = 'Prueba' where id = 'fa000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (54, 'cajera1', 'P32: cajero en turno registra una anulación a nombre de otra persona: rechazado',
         $q$update sales set status = 'voided', voided_at = now(), voided_by = 'f1000000-0000-4000-8000-000000000001', void_reason = 'Prueba' where id = 'fa000000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (55, 'cajera2', 'P32: cajero sin turno abierto en la tienda anula un ticket: rechazado',
         $q$update sales set status = 'voided', voided_at = now(), voided_by = 'f1000000-0000-4000-8000-000000000005', void_reason = 'Prueba' where id = 'fa000000-0000-4000-8000-000000000002'$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (56, 'sinrol', 'Usuario sin rol solo ve su propio perfil (no ve los de otros)',
         $q$select * from profiles where id <> 'f1000000-0000-4000-8000-000000000006'$q$,
         '0 filas', null, null),
        (57, 'cajera2', 'Cajero activo que NO abrió el turno ve la agenda con el turno de la tienda abierto (0019)',
         $q$select * from appointments where id = 'f8000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (58, 'cajera2', 'Cajero activo que NO abrió el turno, sin turno abierto en la tienda: no ve la agenda (0019)',
         $q$select * from appointments$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (59, 'cajera1', 'El cajero que abrió el turno, ya cerrado y sin otro abierto: no ve la agenda (0019)',
         $q$select * from appointments$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (60, 'cajera2', 'Cajero que no abrió el turno modifica una cita con el turno de la tienda abierto: permitido, queda a su nombre',
         $q$update appointments set scheduled_at = scheduled_at + interval '3 hours', ends_at = ends_at + interval '3 hours' where id = 'f8000000-0000-4000-8000-000000000002'$q$,
         'ok', null, $q$select updated_by = 'f1000000-0000-4000-8000-000000000005' from appointments where id = 'f8000000-0000-4000-8000-000000000002'$q$),
        (61, 'cajera2', 'Cajero que no abrió el turno registra un gasto en el turno de la tienda, a su nombre: permitido',
         $q$insert into cash_movements (cash_shift_id, movement_type, amount, description, created_by) values ('f7000000-0000-4000-8000-000000000002', 'expense', 10, 'Gasto', 'f1000000-0000-4000-8000-000000000005')$q$,
         'ok', null, null),
        (62, 'cajera2', 'Cajero que no abrió el turno actualiza el cuadre del día del turno de la tienda: permitido',
         $q$update daily_closings set counted_cash = 0 where id = 'f6000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (63, 'cajera2', 'P32: cajero que no abrió el turno registra la anulación de un ticket del turno de la tienda a su nombre: permitido',
         $q$update sales set status = 'voided', voided_at = now(), voided_by = 'f1000000-0000-4000-8000-000000000005', void_reason = 'Prueba' where id = 'fa000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null)
      ) as caso(n, usuario, descripcion, sentencia, esperado, preparar, verificar)

      -- =============================================================================
      -- G. Usuario con sesión pero SIN rol, contra filas reales de cada tabla en la
      --    que authenticated tiene algún privilegio (18 tablas × 4 = 72 pruebas).
      --    Reemplaza a las pruebas de 01 que, antes de 0013, rechazaban todo a
      --    authenticated: ahora el privilegio existe y quien rechaza es RLS.
      --    Leer:      '0 filas' (salvo roles, catálogo visible para todos, y
      --               profiles, donde ve solo el suyo: prueba 56).
      --    Insertar:  copia de una fila real → 42501 (política o sin privilegio).
      --    Modificar: todas las filas → '0 filas' (RLS) o 42501 (sin privilegio).
      --    Borrar:    todas las filas → '0 filas' (RLS) o 42501 (sin privilegio).
      -- =============================================================================
      union all
      select
        100 + (e.n - 1) * 4 + o.n,
        'sinrol',
        format('G. Usuario sin rol: %s %s → %s', o.verbo, e.tabla,
               case o.n when 1 then e.leer when 2 then '42501' when 3 then e.modificar else e.borrar end),
        case o.n
          when 1 then format('select * from public.%I', e.tabla)
          when 2 then format('insert into public.%1$I (%2$s) select %2$s from jsonb_populate_record(null::public.%1$I, current_setting(''cbc.fila'')::jsonb)', e.tabla,
      -- Todas las columnas menos las generadas, que no admiten valores.
      (select string_agg(quote_ident(a.attname), ', ' order by a.attnum) from pg_attribute a
       where a.attrelid = format('public.%I', e.tabla)::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = ''))
          when 3 then format('update public.%1$I set %2$I = %2$I', e.tabla, e.columna)
          else format('delete from public.%I', e.tabla)
        end,
        case o.n when 1 then e.leer when 2 then '42501' when 3 then e.modificar else e.borrar end,
        -- Para insertar: copia de una fila real, tomada como postgres antes de la prueba.
        case o.n when 2 then format(
          $q$select set_config('cbc.fila', (select to_jsonb(x)::text from public.%1$I x limit 1), true)$q$, e.tabla)
        end,
        null
      from (values
        ( 1, 'roles',                'id',                 'ok',      '42501',   '42501'),
        ( 2, 'profiles',             'id',                 'ok',      '42501',   '42501'),
        ( 3, 'profile_roles',        'id',                 '0 filas', '42501',   '42501'),
        ( 4, 'customers',            'id',                 '0 filas', '42501',   '42501'),
        ( 5, 'barbers',              'id',                 '0 filas', '42501',   '42501'),
        ( 6, 'services',             'id',                 '0 filas', '42501',   '42501'),
        ( 7, 'products',             'id',                 '0 filas', '42501',   '42501'),
        ( 8, 'appointments',         'notes',              '0 filas', '0 filas', '42501'),
        ( 9, 'appointment_services', 'quoted_price',       '0 filas', '0 filas', '0 filas'),
        (10, 'daily_closings',       'notes',              '0 filas', '0 filas', '42501'),
        (11, 'cash_shifts',          'status',             '0 filas', '42501',   '42501'),
        (12, 'shift_handoffs',       'verification_notes', '0 filas', '0 filas', '42501'),
        (13, 'cash_movements',       'id',                 '0 filas', '42501',   '42501'),
        (14, 'sales',                'status',             '0 filas', '0 filas', '42501'),
        (15, 'sale_items',           'id',                 '0 filas', '42501',   '0 filas'),
        (16, 'sale_discounts',       'id',                 '0 filas', '42501',   '42501'),
        (17, 'sale_payments',        'id',                 '0 filas', '42501',   '0 filas'),
        (18, 'tips',                 'id',                 '0 filas', '42501',   '0 filas')
      ) as e(n, tabla, columna, leer, modificar, borrar)
      cross join (values (1, 'leer'), (2, 'insertar en'), (3, 'modificar'), (4, 'borrar')) as o(n, verbo)
      order by 1
      ) as c
    loop
      begin
        if prueba.preparar is not null then
          execute prueba.preparar;
        end if;
        perform set_config('request.jwt.claims',
          json_build_object('sub', prueba.usuario_id, 'role', 'authenticated')::text, true);
        set local role authenticated;
        begin
          execute prueba.sentencia;
          get diagnostics v_filas = row_count;
          v_resultado := case when v_filas = 0 then '0 filas' else 'ok' end;
        exception when others then
          v_resultado := sqlstate;
        end;
        reset role;
        if v_resultado = 'ok' and prueba.verificar is not null then
          execute prueba.verificar into v_ok;
          if not coalesce(v_ok, false) then
            v_resultado := 'ok, pero la verificación falló';
          end if;
        end if;
        -- Deshace lo de esta prueba (datos, rol y claims).
        raise exception using errcode = 'P0098', message = 'deshacer prueba';
      exception
        when sqlstate 'P0098' then null;
      end;
      v_res := v_res || "is"(v_resultado, prueba.esperado, prueba.descripcion);
    end loop;

    -- =========================================================================
    -- 04 · Clientes y servicios (53 pruebas). Datos propios: ids d…, mayo 2027.
    --      A (6) restricciones y catálogo real, B (5) sin sesión, C (42) por
    --      rol, cada una en su propia subtransacción que siempre se deshace.
    -- =========================================================================
    update cash_shifts set status = 'closed', closed_at = now() where status = 'open';

    insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data) values
      ('00000000-0000-0000-0000-000000000000', 'd1000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'clientes.dueno@example.com',    '{"full_name":"Dueño Clientes"}'),
      ('00000000-0000-0000-0000-000000000000', 'd1000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'clientes.barbero@example.com',  '{"full_name":"Barbero Clientes"}'),
      ('00000000-0000-0000-0000-000000000000', 'd1000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'clientes.cajera1@example.com',  '{"full_name":"Cajera En Turno Clientes"}'),
      ('00000000-0000-0000-0000-000000000000', 'd1000000-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'clientes.cajera2@example.com',  '{"full_name":"Cajera Sin Turno Clientes"}'),
      ('00000000-0000-0000-0000-000000000000', 'd1000000-0000-4000-8000-000000000005', 'authenticated', 'authenticated', 'clientes.sinrol@example.com',   '{"full_name":"Sin Rol Clientes"}'),
      ('00000000-0000-0000-0000-000000000000', 'd1000000-0000-4000-8000-000000000006', 'authenticated', 'authenticated', 'clientes.admin@example.com',    '{"full_name":"Admin Clientes"}');

    -- 0012 ya creó los perfiles; esto solo asegura el nombre.
    insert into profiles (id, full_name) values
      ('d1000000-0000-4000-8000-000000000001', 'Dueño Clientes'),
      ('d1000000-0000-4000-8000-000000000002', 'Barbero Clientes'),
      ('d1000000-0000-4000-8000-000000000003', 'Cajera En Turno Clientes'),
      ('d1000000-0000-4000-8000-000000000004', 'Cajera Sin Turno Clientes'),
      ('d1000000-0000-4000-8000-000000000005', 'Sin Rol Clientes'),
      ('d1000000-0000-4000-8000-000000000006', 'Admin Clientes')
      on conflict (id) do update set full_name = excluded.full_name;

    -- Dueño: admin + barber (P5). Admin: solo admin (sin ficha de barbero), para
    -- probar el permiso de administrador sin el de barbero.
    insert into profile_roles (profile_id, role_id)
    select p.id::uuid, r.id
    from (values
      ('d1000000-0000-4000-8000-000000000001', 'admin'),
      ('d1000000-0000-4000-8000-000000000001', 'barber'),
      ('d1000000-0000-4000-8000-000000000002', 'barber'),
      ('d1000000-0000-4000-8000-000000000003', 'cashier'),
      ('d1000000-0000-4000-8000-000000000004', 'cashier'),
      ('d1000000-0000-4000-8000-000000000006', 'admin')
    ) as p(id, code)
    join roles r on r.code = p.code;

    insert into barbers (id, profile_id, display_name, commission_rate) values
      ('d2000000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000001', 'Dueño (clientes)',   100),
      ('d2000000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000002', 'Barbero (clientes)',  55);

    insert into customers (id, full_name, phone, created_by) values
      ('d4000000-0000-4000-8000-000000000001', 'Cliente Clientes Uno',  '5550199401', 'd1000000-0000-4000-8000-000000000003'),
      ('d4000000-0000-4000-8000-000000000002', 'Ana Búsqueda Prueba',   '5550199402', 'd1000000-0000-4000-8000-000000000003');

    -- Lunes 3 de mayo de 2027: turno de mañana ABIERTO de la cajera 1.
    insert into daily_closings (id, business_date) values
      ('d6000000-0000-4000-8000-000000000001', '2027-05-03');

    insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, status, opened_at, opening_float) values
      ('d7000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000003',
       'morning', 'open', '2027-05-03 09:00-06', 500);

    -- A. Restricciones y catálogo real (6)
    v_res := v_res || "is"(
      (select format('%s|%s|%s', name, price::int, level) from services where id = '30000000-0000-4000-8000-000000000001'),
      'Corte grande|170|large',
      'Catálogo real: Corte grande, $170, nivel Grande');
    v_res := v_res || "is"(
      (select format('%s|%s|%s', name, price::int, level) from services where id = '30000000-0000-4000-8000-000000000002'),
      'Corte mediano|100|medium',
      'Catálogo real: Corte mediano, $100, nivel Mediano');
    v_res := v_res || throws_ok(
      $$insert into services (name, price, level, duration_minutes, section_id) values ('Servicio negativo (04)', -1, 'large', 40, '31000000-0000-4000-8000-000000000001')$$,
      '23514', null, 'Precio de servicio negativo: rechazado');
    v_res := v_res || throws_ok(
      $$insert into services (name, price, level, duration_minutes, section_id) values ('Servicio con centavos (04)', 170.50, 'large', 40, '31000000-0000-4000-8000-000000000001')$$,
      '23514', null, 'Precio de servicio con centavos ($170.50): rechazado');
    v_res := v_res || throws_ok(
      $$insert into services (name, price, level, duration_minutes, section_id) values ('Servicio nivel inválido (04)', 150, 'chico', 40, '31000000-0000-4000-8000-000000000001')$$,
      '23514', null, 'Nivel de servicio distinto de Grande/Mediano: rechazado');
    v_res := v_res || lives_ok(
      $$insert into services (name, price, duration_minutes, section_id) values ('Servicio sin nivel (04)', 150, 40, '31000000-0000-4000-8000-000000000001')$$,
      'Servicio sin nivel: permitido desde 0017 (no todos son cortes)');

    -- B. Sin sesión (anon): ningún acceso (5)
    set local role anon;
    v_res := v_res || throws_ok($$select * from public.customers$$, '42501', null,
                     'anon no puede leer clientes');
    v_res := v_res || throws_ok($$insert into public.customers (full_name, phone, created_by) values ('Anon', '5550199499', gen_random_uuid())$$,
                     '42501', null, 'anon no puede dar de alta clientes');
    v_res := v_res || throws_ok($$update public.customers set full_name = full_name$$, '42501', null,
                     'anon no puede editar clientes');
    v_res := v_res || throws_ok($$delete from public.customers$$, '42501', null,
                     'anon no puede borrar clientes');
    v_res := v_res || throws_ok($$select * from public.services$$, '42501', null,
                     'anon no puede leer servicios');
    reset role;

    -- C. Con sesión, por rol (42)
    for prueba in
      select c.descripcion, c.sentencia, c.esperado, c.preparar, c.verificar,
        case c.usuario
          when 'dueno'   then 'd1000000-0000-4000-8000-000000000001'
          when 'barbero' then 'd1000000-0000-4000-8000-000000000002'
          when 'cajera1' then 'd1000000-0000-4000-8000-000000000003'
          when 'cajera2' then 'd1000000-0000-4000-8000-000000000004'
          when 'sinrol'  then 'd1000000-0000-4000-8000-000000000005'
          when 'admin'   then 'd1000000-0000-4000-8000-000000000006'
        end::uuid as usuario_id
      from (values
        -- ---------------------------------------------------------------------------
        -- Alta de clientes
        -- ---------------------------------------------------------------------------
        (1, 'cajera1', 'Alta válida: cajero en turno registra un cliente a su nombre',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Nuevo Cajera', '5550199411', 'd1000000-0000-4000-8000-000000000003')$q$,
         'ok', null,
         $q$select created_by = 'd1000000-0000-4000-8000-000000000003' and full_name = 'Cliente Nuevo Cajera'
            from customers where phone = '5550199411'$q$),
        (2, 'barbero', 'Alta válida: barbero registra un cliente',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Nuevo Barbero', '5550199412', 'd1000000-0000-4000-8000-000000000002')$q$,
         'ok', null, null),
        (3, 'dueno', 'Alta válida: dueño (admin y barbero) registra un cliente',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Nuevo Dueño', '5550199413', 'd1000000-0000-4000-8000-000000000001')$q$,
         'ok', null, null),
        (4, 'admin', 'Alta válida: administrador (sin rol de barbero) registra un cliente',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Nuevo Admin', '5550199414', 'd1000000-0000-4000-8000-000000000006')$q$,
         'ok', null, null),
        (5, 'cajera2', 'Cajero sin turno abierto en la tienda registra un cliente a su nombre: permitido (0016)',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Sin Turno', '5550199415', 'd1000000-0000-4000-8000-000000000004')$q$,
         'ok', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$,
         $q$select created_by = 'd1000000-0000-4000-8000-000000000004' from customers where phone = '5550199415'$q$),
        (6, 'sinrol', 'Usuario sin rol registra un cliente: rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Sin Rol', '5550199416', 'd1000000-0000-4000-8000-000000000005')$q$,
         '42501', null, null),
        (7, 'cajera1', 'Alta a nombre de otra persona (created_by ajeno): rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Ajeno', '5550199417', 'd1000000-0000-4000-8000-000000000002')$q$,
         '42501', null, null),
        -- ---------------------------------------------------------------------------
        -- Teléfono inválido y duplicado
        -- ---------------------------------------------------------------------------
        (8, 'cajera1', 'Teléfono inválido (8 dígitos): rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Tel Corto', '55501994', 'd1000000-0000-4000-8000-000000000003')$q$,
         '23514', null, null),
        (9, 'cajera1', 'Teléfono inválido (sin normalizar, con guiones): rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Tel Guiones', '555-019-94', 'd1000000-0000-4000-8000-000000000003')$q$,
         '23514', null, null),
        (10, 'cajera1', 'Teléfono inválido (con letras): rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Tel Letras', '55501994ab', 'd1000000-0000-4000-8000-000000000003')$q$,
         '23514', null, null),
        (11, 'cajera1', 'Teléfono duplicado en el alta: rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Otro Cliente', '5550199401', 'd1000000-0000-4000-8000-000000000003')$q$,
         '23505', null, null),
        (12, 'cajera1', 'Teléfono duplicado al editar: rechazado',
         $q$update customers set phone = '5550199401' where id = 'd4000000-0000-4000-8000-000000000002'$q$,
         '23505', null, null),
        -- ---------------------------------------------------------------------------
        -- Edición
        -- ---------------------------------------------------------------------------
        (13, 'barbero', 'Barbero edita un cliente: rechazado (no ve la fila para editar)',
         $q$update customers set full_name = 'Cambiado por barbero' where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (14, 'cajera1', 'Cajero en turno edita nombre, teléfono y notas: permitido',
         $q$update customers set full_name = 'Cliente Editado', phone = '5550199421', notes = 'Prefiere corte grande' where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         'ok', null,
         $q$select full_name = 'Cliente Editado' and phone = '5550199421' and notes = 'Prefiere corte grande'
                   and created_by = 'd1000000-0000-4000-8000-000000000003'
            from customers where id = 'd4000000-0000-4000-8000-000000000001'$q$),
        (15, 'dueno', 'Dueño (admin) edita un cliente: permitido',
         $q$update customers set notes = 'Editado por el dueño' where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (16, 'admin', 'Administrador (sin rol de barbero) edita un cliente: permitido',
         $q$update customers set notes = 'Editado por admin' where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (17, 'cajera2', 'Cajero sin turno abierto en la tienda edita un cliente: rechazado',
         $q$update customers set full_name = 'Cambiado sin turno' where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (18, 'sinrol', 'Usuario sin rol edita un cliente: rechazado',
         $q$update customers set full_name = 'Cambiado sin rol' where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (19, 'cajera1', 'Cajero en turno cambia quién registró al cliente (created_by): rechazado',
         $q$update customers set created_by = 'd1000000-0000-4000-8000-000000000003' where id = 'd4000000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        -- ---------------------------------------------------------------------------
        -- Borrado: nadie desde la API
        -- ---------------------------------------------------------------------------
        (20, 'cajera1', 'Cajero en turno borra un cliente: rechazado',
         $q$delete from customers where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (21, 'admin', 'Administrador borra un cliente: rechazado',
         $q$delete from customers where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        -- ---------------------------------------------------------------------------
        -- Consulta y búsqueda
        -- ---------------------------------------------------------------------------
        (22, 'barbero', 'Barbero consulta clientes: permitido',
         $q$select * from customers where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (23, 'admin', 'Administrador consulta clientes: permitido',
         $q$select * from customers where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (24, 'cajera2', 'Cajero sin turno abierto en la tienda consulta clientes: permitido (0016)',
         $q$select * from customers where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         'ok', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (25, 'sinrol', 'Usuario sin rol consulta clientes: no ve ninguno',
         $q$select * from customers$q$,
         '0 filas', null, null),
        (26, 'barbero', 'Búsqueda por nombre parcial, sin distinguir mayúsculas: encuentra al cliente',
         $q$select * from customers where full_name ilike '%búsqueda%'$q$,
         'ok', null, null),
        (27, 'cajera1', 'Búsqueda por prefijo de teléfono: encuentra al cliente',
         $q$select * from customers where phone like '55501994%'$q$,
         'ok', null, null),
        -- ---------------------------------------------------------------------------
        -- Servicios: lectura por rol; escriben administrador y encargado (0017, ver 06)
        -- ---------------------------------------------------------------------------
        (28, 'barbero', 'Barbero activo lee el catálogo de servicios: permitido',
         $q$select * from services where id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')$q$,
         'ok', null, null),
        (29, 'cajera1', 'Cajero en turno lee el catálogo de servicios: permitido',
         $q$select * from services where id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')$q$,
         'ok', null, null),
        (30, 'admin', 'Administrador lee el catálogo de servicios: permitido',
         $q$select * from services where id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')$q$,
         'ok', null, null),
        (31, 'cajera2', 'Cajero sin turno abierto en la tienda lee el catálogo de servicios: permitido (0017)',
         $q$select * from services$q$,
         'ok', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (32, 'sinrol', 'Usuario sin rol lee servicios: no ve ninguno',
         $q$select * from services$q$,
         '0 filas', null, null),
        (33, 'admin', 'Administrador cambia un precio: permitido (0017)',
         $q$update services set price = 200 where id = '30000000-0000-4000-8000-000000000001'$q$,
         'ok', null, $q$select price = 200 from services where id = '30000000-0000-4000-8000-000000000001'$q$),
        (34, 'cajera1', 'Cajero en turno cambia un precio: rechazado',
         $q$update services set price = 200 where id = '30000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (35, 'admin', 'Administrador crea un servicio: permitido (0017)',
         $q$insert into services (name, price, level, duration_minutes, section_id) values ('Servicio nuevo (04)', 150, 'large', 40, '31000000-0000-4000-8000-000000000001')$q$,
         'ok', null, null),
        (36, 'admin', 'Administrador borra un servicio: rechazado',
         $q$delete from services where id = '30000000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        -- ---------------------------------------------------------------------------
        -- Cajero sin turno: alta y búsqueda (0016). Registrar, consultar y editar ya
        -- están arriba (5, 24 y 17).
        -- ---------------------------------------------------------------------------
        (37, 'cajera2', 'Cajero sin turno abierto en la tienda registra un teléfono duplicado: rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Otro Cliente', '5550199401', 'd1000000-0000-4000-8000-000000000004')$q$,
         '23505', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (38, 'cajera2', 'Cajero sin turno abierto en la tienda busca por teléfono: encuentra al cliente',
         $q$select * from customers where phone like '5550199401%'$q$,
         'ok', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (39, 'cajera2', 'Cajero sin turno abierto en la tienda registra a nombre de otra persona: rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Ajeno', '5550199418', 'd1000000-0000-4000-8000-000000000003')$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (40, 'cajera2', 'Cajero sin turno abierto en la tienda borra un cliente: rechazado',
         $q$delete from customers where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (41, 'cajera2', 'Cajero con el perfil inactivo registra un cliente: rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Inactivo', '5550199419', 'd1000000-0000-4000-8000-000000000004')$q$,
         '42501', $q$update profiles set is_active = false where id = 'd1000000-0000-4000-8000-000000000004'$q$, null),
        (42, 'cajera2', 'Cajero que no abrió el turno edita un cliente con el turno de la tienda abierto: permitido (0019)',
         $q$update customers set full_name = 'Cambiado por la cajera 2' where id = 'd4000000-0000-4000-8000-000000000001'$q$,
         'ok', null, $q$select full_name = 'Cambiado por la cajera 2' from customers where id = 'd4000000-0000-4000-8000-000000000001'$q$)
      ) as c(n, usuario, descripcion, sentencia, esperado, preparar, verificar)
      order by c.n
    loop
      begin
        if prueba.preparar is not null then
          execute prueba.preparar;
        end if;
        perform set_config('request.jwt.claims',
          json_build_object('sub', prueba.usuario_id, 'role', 'authenticated')::text, true);
        set local role authenticated;
        begin
          execute prueba.sentencia;
          get diagnostics v_filas = row_count;
          v_resultado := case when v_filas = 0 then '0 filas' else 'ok' end;
        exception when others then
          v_resultado := sqlstate;
        end;
        reset role;
        if v_resultado = 'ok' and prueba.verificar is not null then
          execute prueba.verificar into v_ok;
          if not coalesce(v_ok, false) then
            v_resultado := 'ok, pero la verificación falló';
          end if;
        end if;
        -- Deshace lo de esta prueba (datos, rol y claims).
        raise exception using errcode = 'P0098', message = 'deshacer prueba';
      exception
        when sqlstate 'P0098' then null;
      end;
      v_res := v_res || "is"(v_resultado, prueba.esperado, prueba.descripcion);
    end loop;

    -- =========================================================================
    -- 05 · Agenda (160 pruebas). Datos propios: ids c…, junio 2027.
    --      A (16) restricciones, B (9) fuera de horario, C (17) privilegios de las
    --      funciones, D (9) sin sesión, E (109) por rol, cada una en su propia
    --      subtransacción que siempre se deshace.
    -- =========================================================================
    -- Si en el proyecto hay un turno abierto, se cierra (se deshace al final): solo
    -- puede haber uno, y aquí se abre el de la cajera en turno.
    update cash_shifts set status = 'closed', closed_at = now() where status = 'open';

    insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data) values
      ('00000000-0000-0000-0000-000000000000', 'c1000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'agenda.dueno@example.com', '{"full_name":"Dueño Agenda"}'),
      ('00000000-0000-0000-0000-000000000000', 'c1000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'agenda.barbero1@example.com', '{"full_name":"Barbero Uno Agenda"}'),
      ('00000000-0000-0000-0000-000000000000', 'c1000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'agenda.barbero2@example.com', '{"full_name":"Barbero Dos Agenda"}'),
      ('00000000-0000-0000-0000-000000000000', 'c1000000-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'agenda.cajera1@example.com', '{"full_name":"Cajera En Turno Agenda"}'),
      ('00000000-0000-0000-0000-000000000000', 'c1000000-0000-4000-8000-000000000005', 'authenticated', 'authenticated', 'agenda.cajera2@example.com', '{"full_name":"Cajera Sin Turno Agenda"}'),
      ('00000000-0000-0000-0000-000000000000', 'c1000000-0000-4000-8000-000000000006', 'authenticated', 'authenticated', 'agenda.sinrol@example.com', '{"full_name":"Sin Rol Agenda"}'),
      ('00000000-0000-0000-0000-000000000000', 'c1000000-0000-4000-8000-000000000007', 'authenticated', 'authenticated', 'agenda.admin@example.com', '{"full_name":"Admin Agenda"}');

    -- 0012 ya creó los perfiles; esto solo asegura el nombre.
    insert into profiles (id, full_name) values
      ('c1000000-0000-4000-8000-000000000001', 'Dueño Agenda'),
      ('c1000000-0000-4000-8000-000000000002', 'Barbero Uno Agenda'),
      ('c1000000-0000-4000-8000-000000000003', 'Barbero Dos Agenda'),
      ('c1000000-0000-4000-8000-000000000004', 'Cajera En Turno Agenda'),
      ('c1000000-0000-4000-8000-000000000005', 'Cajera Sin Turno Agenda'),
      ('c1000000-0000-4000-8000-000000000006', 'Sin Rol Agenda'),
      ('c1000000-0000-4000-8000-000000000007', 'Admin Agenda')
      on conflict (id) do update set full_name = excluded.full_name;

    -- Dueño: admin + barber (P5). Admin: solo admin, sin ficha de barbero.
    insert into profile_roles (profile_id, role_id)
    select p.id::uuid, r.id
    from (values
      ('c1000000-0000-4000-8000-000000000001', 'admin'),
      ('c1000000-0000-4000-8000-000000000001', 'barber'),
      ('c1000000-0000-4000-8000-000000000002', 'barber'),
      ('c1000000-0000-4000-8000-000000000003', 'barber'),
      ('c1000000-0000-4000-8000-000000000004', 'cashier'),
      ('c1000000-0000-4000-8000-000000000005', 'cashier'),
      ('c1000000-0000-4000-8000-000000000007', 'admin')
    ) as p(id, code)
    join roles r on r.code = p.code;

    -- El barbero 4 no tiene usuario: es para las pruebas de restricciones (A y B).
    insert into barbers (id, profile_id, display_name, commission_rate) values
      ('c2000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'Dueño (agenda)',       100),
      ('c2000000-0000-4000-8000-000000000002', 'c1000000-0000-4000-8000-000000000002', 'Barbero Uno (agenda)',  55),
      ('c2000000-0000-4000-8000-000000000003', 'c1000000-0000-4000-8000-000000000003', 'Barbero Dos (agenda)',  55),
      ('c2000000-0000-4000-8000-000000000004', null, 'Barbero Tres (agenda)', 55);

    insert into services (id, name, price, level, duration_minutes, is_active, section_id) values
      ('c3000000-0000-4000-8000-000000000001', 'Corte (agenda)',    170, 'large',  40, true, '31000000-0000-4000-8000-000000000001'),
      ('c3000000-0000-4000-8000-000000000002', 'Barba (agenda)',    100, 'medium', 25, true, '31000000-0000-4000-8000-000000000001'),
      ('c3000000-0000-4000-8000-000000000003', 'Inactivo (agenda)', 100, 'medium', 40, false, '31000000-0000-4000-8000-000000000001');

    insert into customers (id, full_name, phone, created_by) values
      ('c4000000-0000-4000-8000-000000000001', 'Cliente Agenda', '5550199501', 'c1000000-0000-4000-8000-000000000004');

    -- Motivos propios: uno activo y uno inactivo. "otro" es el real (0017), activo.
    insert into cancellation_reasons (id, code, name, sort_order, is_active) values
      ('c3200000-0000-4000-8000-000000000001', 'prueba_05',          'Motivo de prueba (05)', 90, true),
      ('c3200000-0000-4000-8000-000000000002', 'prueba_05_inactivo', 'Motivo inactivo (05)',  91, false);
    update cancellation_reasons set is_active = true where id = '32000000-0000-4000-8000-000000000007';

    insert into daily_closings (id, business_date) values
      ('c6000000-0000-4000-8000-000000000001', '2027-06-07');

    insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, status, opened_at, opening_float) values
      ('c7000000-0000-4000-8000-000000000001', 'c6000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000004',
       'morning', 'open', '2027-06-07 08:00-07', 500);

    -- Lunes 7 de junio de 2027, hora de America/Mazatlan (-07):
    --   C1: barbero 1, 10:00, creada por él.     C2: barbero 1, 11:00, creada por la cajera.
    --   C3: barbero 2, 10:00, creada por él.     C4: barbero 1, 12:00, EN CURSO.
    --   C5: barbero 2, 12:00, TERMINADA.         C6: barbero 2, 13:00, CANCELADA.
    insert into appointments (id, customer_id, barber_id, scheduled_at, ends_at, status, started_at, finished_at,
                              cancelled_at, cancelled_by, cancellation_reason_id, created_by) values
      ('c8000000-0000-4000-8000-000000000001', 'c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', '2027-06-07 10:00-07', '2027-06-07 10:40-07', 'scheduled', null, null, null, null, null, 'c1000000-0000-4000-8000-000000000002'),
      ('c8000000-0000-4000-8000-000000000002', 'c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', '2027-06-07 11:00-07', '2027-06-07 11:40-07', 'scheduled', null, null, null, null, null, 'c1000000-0000-4000-8000-000000000004'),
      ('c8000000-0000-4000-8000-000000000003', 'c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000003', '2027-06-07 10:00-07', '2027-06-07 10:40-07', 'scheduled', null, null, null, null, null, 'c1000000-0000-4000-8000-000000000003'),
      ('c8000000-0000-4000-8000-000000000004', 'c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', '2027-06-07 12:00-07', '2027-06-07 12:40-07', 'in_progress', '2027-06-07 12:10-07', null, null, null, null, 'c1000000-0000-4000-8000-000000000002'),
      ('c8000000-0000-4000-8000-000000000005', 'c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000003', '2027-06-07 12:00-07', '2027-06-07 12:40-07', 'completed', '2027-06-07 12:00-07', '2027-06-07 12:40-07', null, null, null, 'c1000000-0000-4000-8000-000000000004'),
      ('c8000000-0000-4000-8000-000000000006', 'c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000003', '2027-06-07 13:00-07', '2027-06-07 13:40-07', 'cancelled', null, null, '2027-06-07 09:00-07', 'c1000000-0000-4000-8000-000000000004', 'c3200000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000004');

    -- El costo informado (150) es distinto del precio del catálogo (170) a propósito.
    insert into appointment_services (appointment_id, service_id, quoted_price)
    select id, 'c3000000-0000-4000-8000-000000000001', 150 from appointments where id::text like 'c8000000-%';

    -- A. Restricciones, traslapes y estados (16)
    v_res := v_res || "is"(
      (select string_agg(format('%s|%s', name, duration_minutes), ', ' order by name) from services
       where id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')),
      'Corte grande|40, Corte mediano|20',
      'Catálogo real: corte grande 40 min y corte mediano 20 min');
    v_res := v_res || throws_ok(
      $$insert into services (name, price, level, duration_minutes, section_id) values ('Duración cero (05)', 100, 'large', 0, '31000000-0000-4000-8000-000000000001')$$,
      '23514', null, 'Servicio con duración 0: rechazado');
    v_res := v_res || throws_ok(
      $$insert into services (name, price, level, section_id) values ('Sin duración (05)', 100, 'large', '31000000-0000-4000-8000-000000000001')$$,
      '23502', null, 'Servicio sin duración: rechazado');
    v_res := v_res || lives_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 10:00-07', '2027-06-08 10:40-07', 'c1000000-0000-4000-8000-000000000004')$$,
      'Cita válida (10:00 a 10:40): permitida');
    v_res := v_res || throws_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 10:20-07', '2027-06-08 11:00-07', 'c1000000-0000-4000-8000-000000000004')$$,
      '23P01', null, 'Traslape del mismo barbero (10:20 sobre 10:00-10:40): rechazado');
    v_res := v_res || throws_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 09:30-07', '2027-06-08 11:30-07', 'c1000000-0000-4000-8000-000000000004')$$,
      '23P01', null, 'Traslape que envuelve a otra cita: rechazado');
    v_res := v_res || lives_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 10:40-07', '2027-06-08 11:20-07', 'c1000000-0000-4000-8000-000000000004')$$,
      'Cita seguida (10:40, justo al terminar la anterior): permitida');
    v_res := v_res || lives_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000003', '2027-06-08 10:20-07', '2027-06-08 11:00-07', 'c1000000-0000-4000-8000-000000000004')$$,
      'Misma hora con otro barbero: permitida');
    v_res := v_res || lives_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, status, cancelled_at, cancelled_by, cancellation_reason_id) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 14:00-07', '2027-06-08 14:40-07', 'c1000000-0000-4000-8000-000000000004', 'cancelled', now(), 'c1000000-0000-4000-8000-000000000004', 'c3200000-0000-4000-8000-000000000001');
        insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 14:00-07', '2027-06-08 14:40-07', 'c1000000-0000-4000-8000-000000000004')$$,
      'Sobre el lugar de una cita cancelada: permitida');
    v_res := v_res || throws_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values (null, 'c2000000-0000-4000-8000-000000000004', '2027-06-08 16:00-07', '2027-06-08 16:40-07', 'c1000000-0000-4000-8000-000000000004')$$,
      '23514', null, 'Cita normal sin cliente: rechazada');
    v_res := v_res || lives_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, is_walk_in, status, started_at) values (null, 'c2000000-0000-4000-8000-000000000004', '2027-06-08 16:00-07', '2027-06-08 16:40-07', 'c1000000-0000-4000-8000-000000000004', true, 'in_progress', '2027-06-08 16:00-07')$$,
      'Walk-in sin cliente: permitido');
    v_res := v_res || throws_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 18:00-07', '2027-06-08 18:00-07', 'c1000000-0000-4000-8000-000000000004')$$,
      '23514', null, 'Fin igual al inicio: rechazado');
    v_res := v_res || throws_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, status) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 18:00-07', '2027-06-08 18:40-07', 'c1000000-0000-4000-8000-000000000004', 'no_show')$$,
      '23514', null, 'Estado desconocido: rechazado');
    v_res := v_res || throws_ok(
      $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, status) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 18:00-07', '2027-06-08 18:40-07', 'c1000000-0000-4000-8000-000000000004', 'in_progress')$$,
      '23514', null, 'En curso sin hora real de inicio: rechazada');
    v_res := v_res || throws_ok(
      $$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000004' where id = 'c8000000-0000-4000-8000-000000000001'$$,
      '23514', null, 'Cancelar sin motivo: rechazado, también para el sistema');
    v_res := v_res || throws_ok(
      $$update appointments set status = 'completed' where id = 'c8000000-0000-4000-8000-000000000001'$$,
      '23514', null, 'Pasar de programada a terminada sin iniciarla: rechazado');

    -- B. Fuera de horario (9)
    -- Horas de America/Mazatlan. Citas de un minuto para que no se traslapen.
    insert into appointments (customer_id, barber_id, scheduled_at, ends_at, status, started_at, finished_at, notes, created_by)
    select 'c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', v.inicio, v.inicio + interval '1 minute',
           case when v.hora_real is null then 'scheduled' else 'completed' end, v.hora_real, v.hora_real, v.caso, 'c1000000-0000-4000-8000-000000000004'
    from (values
      ('05-1', timestamptz '2027-06-14 07:59-07', null::timestamptz),
      ('05-2', '2027-06-14 08:00-07', null),
      ('05-3', '2027-06-14 19:59-07', null),
      ('05-4', '2027-06-14 20:00-07', null),
      ('05-5', '2027-06-20 09:59-07', null),
      ('05-6', '2027-06-20 10:00-07', null),
      ('05-7', '2027-06-20 14:59-07', null),
      ('05-8', '2027-06-20 15:00-07', null),
      ('05-9', '2027-06-15 19:30-07', '2027-06-15 20:10-07')
    ) as v(caso, inicio, hora_real);
    v_res := v_res || array(
      select "is"(a.is_outside_hours, v.esperado, v.descripcion)
      from (values
        ('05-1', true,  'Lunes 07:59: fuera de horario'),
        ('05-2', false, 'Lunes 08:00: dentro de horario'),
        ('05-3', false, 'Lunes 19:59: dentro de horario (cuenta el inicio, aunque termine después)'),
        ('05-4', true,  'Lunes 20:00: fuera de horario'),
        ('05-5', true,  'Domingo 09:59: fuera de horario'),
        ('05-6', false, 'Domingo 10:00: dentro de horario'),
        ('05-7', false, 'Domingo 14:59: dentro de horario'),
        ('05-8', true,  'Domingo 15:00: fuera de horario'),
        ('05-9', true,  'Reservada a las 19:30 pero iniciada a las 20:10: fuera de horario (cuenta la hora real)')
      ) as v(caso, esperado, descripcion)
      left join appointments a on a.notes = v.caso and a.barber_id = 'c2000000-0000-4000-8000-000000000004'
      order by v.caso
    );

    -- C. Funciones llamables por RPC: privilegios (17)
    v_res := v_res || ok(not (select prosecdef from pg_proc where oid = 'public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)'::regprocedure),
      'create_appointment es SECURITY INVOKER');
    v_res := v_res || ok(not has_function_privilege('anon', 'public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)', 'execute'),
      'anon no tiene EXECUTE en create_appointment');
    v_res := v_res || ok(not exists (
        select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
        where p.oid = 'public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)'::regprocedure and x.grantee = 0),
      'PUBLIC no tiene EXECUTE en create_appointment');
    v_res := v_res || ok(has_function_privilege('authenticated', 'public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)', 'execute'),
      'authenticated tiene EXECUTE en create_appointment');
    v_res := v_res || ok(not (select prosecdef from pg_proc where oid = 'public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)'::regprocedure),
      'update_appointment es SECURITY INVOKER');
    v_res := v_res || ok(not has_function_privilege('anon', 'public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)', 'execute'),
      'anon no tiene EXECUTE en update_appointment');
    v_res := v_res || ok(not exists (
        select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
        where p.oid = 'public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)'::regprocedure and x.grantee = 0),
      'PUBLIC no tiene EXECUTE en update_appointment');
    v_res := v_res || ok(has_function_privilege('authenticated', 'public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)', 'execute'),
      'authenticated tiene EXECUTE en update_appointment');
    v_res := v_res || ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.list_appointment_cancellers(uuid[])'::regprocedure),
      'list_appointment_cancellers es SECURITY DEFINER con search_path vacío');
    v_res := v_res || ok(not has_function_privilege('anon', 'public.list_appointment_cancellers(uuid[])', 'execute'),
      'anon no tiene EXECUTE en list_appointment_cancellers');
    v_res := v_res || ok(not exists (
        select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
        where p.oid = 'public.list_appointment_cancellers(uuid[])'::regprocedure and x.grantee = 0),
      'PUBLIC no tiene EXECUTE en list_appointment_cancellers');
    v_res := v_res || ok(has_function_privilege('authenticated', 'public.list_appointment_cancellers(uuid[])', 'execute'),
      'authenticated tiene EXECUTE en list_appointment_cancellers (el rol se valida dentro)');
    v_res := v_res || ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.list_barber_names(uuid[])'::regprocedure),
      'list_barber_names es SECURITY DEFINER con search_path vacío');
    v_res := v_res || ok(not has_function_privilege('anon', 'public.list_barber_names(uuid[])', 'execute'),
      'anon no tiene EXECUTE en list_barber_names');
    v_res := v_res || ok(not exists (
        select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
        where p.oid = 'public.list_barber_names(uuid[])'::regprocedure and x.grantee = 0),
      'PUBLIC no tiene EXECUTE en list_barber_names');
    v_res := v_res || "is"(pg_get_function_result('public.list_barber_names(uuid[])'::regprocedure),
      'TABLE(barber_id uuid, display_name text)',
      'list_barber_names solo devuelve id y nombre, sin porcentajes');
    v_res := v_res || "is"(
      (select string_agg(p.proname::text, ', ' order by p.proname)
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute')),
      'abrir_turno, autorizar_descuento, cerrar_turno, cobrar_cita, create_appointment, list_appointment_cancellers, list_barber_names, list_users, resumen_turno, set_user_active, set_user_roles, update_appointment',
      'authenticated no puede ejecutar ninguna otra función de public');

    -- D. Sin sesión (anon): ningún acceso (9)
    set local role anon;
    v_res := v_res || throws_ok($$select * from public.appointments$$,
      '42501', null, 'anon no puede leer citas');
    v_res := v_res || throws_ok($$insert into public.appointments (customer_id) values (null)$$,
      '42501', null, 'anon no puede crear citas');
    v_res := v_res || throws_ok($$update public.appointments set status = 'cancelled'$$,
      '42501', null, 'anon no puede modificar ni cancelar citas');
    v_res := v_res || throws_ok($$delete from public.appointments$$,
      '42501', null, 'anon no puede borrar citas');
    v_res := v_res || throws_ok($$select * from public.appointment_services$$,
      '42501', null, 'anon no puede leer los servicios de las citas');
    v_res := v_res || throws_ok($$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07')$$,
      '42501', null, 'anon no puede llamar create_appointment');
    v_res := v_res || throws_ok($$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001')$$,
      '42501', null, 'anon no puede llamar update_appointment');
    v_res := v_res || throws_ok($$select * from public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000006']::uuid[])$$,
      '42501', null, 'anon no puede llamar list_appointment_cancellers');
    v_res := v_res || throws_ok($$select * from public.list_barber_names()$$,
      '42501', null, 'anon no puede llamar list_barber_names');
    reset role;

    -- E. Con sesión, por rol (109)
    for prueba in
      select c.descripcion, c.sentencia, c.esperado, c.preparar, c.verificar,
        case c.usuario
          when 'dueno'    then 'c1000000-0000-4000-8000-000000000001'
          when 'barbero1' then 'c1000000-0000-4000-8000-000000000002'
          when 'barbero2' then 'c1000000-0000-4000-8000-000000000003'
          when 'cajera1'  then 'c1000000-0000-4000-8000-000000000004'
          when 'cajera2'  then 'c1000000-0000-4000-8000-000000000005'
          when 'sinrol'   then 'c1000000-0000-4000-8000-000000000006'
          when 'admin'    then 'c1000000-0000-4000-8000-000000000007'
        end::uuid as usuario_id
      from (values
        -- ---------------------------------------------------------------------------
        -- Crear citas
        -- ---------------------------------------------------------------------------
        (1, 'cajera1', 'Cita válida: cajero en turno la crea; la base calcula fin (40 min), costo y autor',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07', null)$q$,
         'ok', null,
         $q$select count(*) = 1 from appointments a join appointment_services s on s.appointment_id = a.id
            where a.barber_id = 'c2000000-0000-4000-8000-000000000002' and a.scheduled_at = '2027-06-09 10:00-07' and a.ends_at = '2027-06-09 10:40-07'
              and a.status = 'scheduled' and not a.is_walk_in and a.started_at is null and a.created_by = 'c1000000-0000-4000-8000-000000000004'
              and s.service_id = 'c3000000-0000-4000-8000-000000000001' and s.quoted_price = 170$q$),
        (2, 'cajera1', 'Cita con dos servicios: el fin suma las duraciones (40 + 25)',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000002']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07', null)$q$,
         'ok', null,
         $q$select a.ends_at = '2027-06-09 11:05-07' and (select count(*) from appointment_services s where s.appointment_id = a.id) = 2
            from appointments a where a.barber_id = 'c2000000-0000-4000-8000-000000000002' and a.scheduled_at = '2027-06-09 10:00-07'$q$),
        (3, 'barbero1', 'Barbero crea una cita para él, con dos servicios: permitido',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000002']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07', null)$q$,
         'ok', null,
         $q$select created_by = 'c1000000-0000-4000-8000-000000000002' from appointments where barber_id = 'c2000000-0000-4000-8000-000000000002' and scheduled_at = '2027-06-09 10:00-07'$q$),
        (4, 'barbero1', 'Barbero crea una cita para otro barbero con la función: rechazado (para él, ese barbero no existe)',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07', null)$q$,
         '23514', null, null),
        (5, 'admin', 'Administrador crea una cita: permitido',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07', null)$q$,
         'ok', null, null),
        (6, 'cajera2', 'Cajero sin turno abierto en la tienda crea una cita: rechazado',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07', null)$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (7, 'sinrol', 'Usuario sin rol crea una cita: rechazado',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07', null)$q$,
         '42501', null, null),
        (8, 'cajera1', 'Traslape: crear sobre una cita existente del mismo barbero: rechazado',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-07 10:20-07', null)$q$,
         '23P01', null, null),
        (9, 'barbero1', 'Traslape: el barbero tampoco puede encimar sus propias citas: rechazado',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-07 09:30-07', null)$q$,
         '23P01', null, null),
        (10, 'cajera1', 'Crear en el lugar de una cita cancelada: permitido',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-07 13:00-07', null)$q$,
         'ok', null, null),
        (11, 'cajera1', 'Agendar fuera de horario: permitido, queda marcada',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 21:00-07', null)$q$,
         'ok', null,
         $q$select is_outside_hours from appointments where barber_id = 'c2000000-0000-4000-8000-000000000002' and scheduled_at = '2027-06-09 21:00-07'$q$),
        (12, 'cajera1', 'Cita normal sin cliente: rechazada',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], null, '2027-06-09 10:00-07', null)$q$,
         '23514', null, null),
        (13, 'cajera1', 'Cita sin servicios: rechazada',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', '{}'::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07')$q$,
         '23514', null, null),
        (14, 'cajera1', 'Cita con un servicio inactivo: rechazada',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000003']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07', null)$q$,
         '23514', null, null),
        (15, 'cajera1', 'Cita normal sin fecha: rechazada',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         '23514', null, null),
        -- ---------------------------------------------------------------------------
        -- Walk-in (sin cita)
        -- ---------------------------------------------------------------------------
        (16, 'cajera1', 'Cajero en turno registra un walk-in sin cliente: permitido, en curso y con la hora real',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], null, null, null, true)$q$,
         'ok', null,
         $q$select count(*) = 1 from appointments
            where barber_id = 'c2000000-0000-4000-8000-000000000003' and is_walk_in and customer_id is null and status = 'in_progress'
              and scheduled_at = now() and started_at = now() and ends_at = now() + interval '40 minutes'$q$),
        (17, 'admin', 'Administrador registra un walk-in: permitido',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], null, null, null, true)$q$,
         'ok', null,
         $q$select count(*) = 1 from appointments
            where barber_id = 'c2000000-0000-4000-8000-000000000003' and is_walk_in and customer_id is null and status = 'in_progress'
              and scheduled_at = now() and started_at = now() and ends_at = now() + interval '40 minutes'$q$),
        (18, 'barbero1', 'Barbero registra un walk-in: rechazado',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], null, null, null, true)$q$,
         '42501', null, null),
        (19, 'cajera1', 'Walk-in por la tabla con una hora inventada: la base pone la hora real',
         $q$insert into appointments (barber_id, scheduled_at, ends_at, started_at, is_walk_in, created_by) values ('c2000000-0000-4000-8000-000000000003', '2020-01-01 10:00-07', '2020-01-01 10:40-07', '2020-01-01 10:00-07', true, 'c1000000-0000-4000-8000-000000000004')$q$,
         'ok', null,
         $q$select count(*) = 1 from appointments
            where barber_id = 'c2000000-0000-4000-8000-000000000003' and is_walk_in and customer_id is null and status = 'in_progress'
              and scheduled_at = now() and started_at = now() and ends_at = now() + interval '40 minutes'$q$),
        (20, 'cajera1', 'Walk-in con un barbero que tiene una cita en ese lapso: rechazado',
         $q$select public.create_appointment('c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], null, null, null, true)$q$,
         '23P01', $q$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000003', now() + interval '10 minutes', now() + interval '50 minutes', 'c1000000-0000-4000-8000-000000000004')$q$,
         null),
        -- ---------------------------------------------------------------------------
        -- Visibilidad
        -- ---------------------------------------------------------------------------
        (21, 'barbero1', 'Barbero no ve la agenda de otro barbero',
         $q$select * from appointments where barber_id <> 'c2000000-0000-4000-8000-000000000002'$q$,
         '0 filas', null, null),
        (22, 'barbero1', 'Barbero no ve los servicios de las citas de otro',
         $q$select * from appointment_services where appointment_id = 'c8000000-0000-4000-8000-000000000003'$q$,
         '0 filas', null, null),
        (23, 'barbero1', 'Barbero ve su agenda, incluidas las citas que registró la cajera',
         $q$select 1 where (select count(*) from appointments where id in ('c8000000-0000-4000-8000-000000000001', 'c8000000-0000-4000-8000-000000000002', 'c8000000-0000-4000-8000-000000000004')) = 3$q$,
         'ok', null, null),
        (24, 'cajera1', 'Cajero en turno ve las citas de todos los barberos',
         $q$select 1 where (select count(*) from appointments where id::text like 'c8000000-%') = 6$q$,
         'ok', null, null),
        (25, 'admin', 'Administrador (sin rol de barbero) ve las citas de todos los barberos',
         $q$select 1 where (select count(*) from appointments where id::text like 'c8000000-%') = 6$q$,
         'ok', null, null),
        (26, 'dueno', 'Dueño (admin y barbero) ve las citas de todos los barberos',
         $q$select 1 where (select count(*) from appointments where id::text like 'c8000000-%') = 6$q$,
         'ok', null, null),
        (27, 'admin', 'Administrador ve a los barberos (columnas de la agenda)',
         $q$select * from barbers where id = 'c2000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (28, 'cajera2', 'Cajero sin turno abierto en la tienda no ve ninguna cita',
         $q$select * from appointments$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (29, 'sinrol', 'Usuario sin rol no ve ninguna cita',
         $q$select * from appointments$q$,
         '0 filas', null, null),
        (30, 'sinrol', 'Usuario sin rol no ve ningún servicio de citas',
         $q$select * from appointment_services$q$,
         '0 filas', null, null),
        -- ---------------------------------------------------------------------------
        -- Modificar y reasignar
        -- ---------------------------------------------------------------------------
        (31, 'barbero1', 'Barbero modifica su cita con la función: rechazado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-07 15:00-07', null)$q$,
         '42501', null, null),
        (32, 'barbero1', 'Barbero alarga el fin de su propia cita: rechazado',
         $q$update appointments set ends_at = ends_at + interval '10 minutes' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (33, 'barbero1', 'Barbero cancela su cita y a la vez cambia el fin: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001', ends_at = ends_at + interval '10 minutes' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (34, 'barbero1', 'Barbero inicia su propia cita: rechazado (solo puede cancelarla)',
         $q$update appointments set status = 'in_progress' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (35, 'cajera1', 'Cajero en turno reasigna a otro barbero: permitido, queda a su nombre',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000002', 'c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         'ok', null,
         $q$select barber_id = 'c2000000-0000-4000-8000-000000000003' and updated_by = 'c1000000-0000-4000-8000-000000000004' and scheduled_at = '2027-06-07 11:00-07'
            from appointments where id = 'c8000000-0000-4000-8000-000000000002'$q$),
        (36, 'cajera1', 'Reasignar a un barbero ocupado a esa hora: rechazado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         '23P01', null, null),
        (37, 'cajera1', 'Cajero en turno cambia hora y servicios: recalcula el fin y respeta el costo ya informado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000002']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-07 15:00-07', 'Nota nueva')$q$,
         'ok', null,
         $q$select a.scheduled_at = '2027-06-07 15:00-07' and a.ends_at = '2027-06-07 16:05-07' and a.notes = 'Nota nueva'
                   and (select string_agg(quoted_price::int::text, ',' order by quoted_price) from appointment_services s where s.appointment_id = a.id) = '100,150'
            from appointments a where a.id = 'c8000000-0000-4000-8000-000000000001'$q$),
        (38, 'cajera1', 'Adelantar la hora y alargar la cita con el mismo fin: el fin queda exacto',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000002']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-07 09:35-07', null)$q$,
         'ok', null,
         $q$select scheduled_at = '2027-06-07 09:35-07' and ends_at = '2027-06-07 10:40-07' from appointments where id = 'c8000000-0000-4000-8000-000000000001'$q$),
        (39, 'cajera1', 'Cambiar por completo el servicio: se quita el anterior',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000002']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         'ok', null,
         $q$select count(*) = 1 and min(service_id::text) = 'c3000000-0000-4000-8000-000000000002' from appointment_services where appointment_id = 'c8000000-0000-4000-8000-000000000001'$q$),
        (40, 'cajera1', 'Alargar una cita hasta encimar la siguiente: rechazado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000002']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         '23P01', null, null),
        (41, 'admin', 'Administrador reasigna una cita: permitido',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000002', 'c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         'ok', null,
         $q$select barber_id = 'c2000000-0000-4000-8000-000000000003' and updated_by = 'c1000000-0000-4000-8000-000000000007' from appointments where id = 'c8000000-0000-4000-8000-000000000002'$q$),
        (42, 'dueno', 'Dueño (admin y barbero) modifica la cita de otro barbero: permitido',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000002', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-07 16:00-07', null)$q$,
         'ok', null, null),
        (43, 'cajera2', 'Cajero sin turno abierto en la tienda modifica una cita: rechazado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (44, 'sinrol', 'Usuario sin rol modifica una cita: rechazado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         '42501', null, null),
        (45, 'cajera1', 'Quitar el cliente a una cita normal: rechazado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], null, null, null)$q$,
         '23514', null, null),
        (46, 'cajera1', 'Cambiar la hora reservada de una cita en curso: rechazado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000004', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-07 17:00-07', null)$q$,
         '23514', null, null),
        (47, 'cajera1', 'Corregir el barbero de una cita terminada (antes de cobrar): permitido, conserva el fin',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000005', 'c2000000-0000-4000-8000-000000000004', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         'ok', null,
         $q$select barber_id = 'c2000000-0000-4000-8000-000000000004' and ends_at = '2027-06-07 12:40-07' from appointments where id = 'c8000000-0000-4000-8000-000000000005'$q$),
        (48, 'cajera1', 'Modificar una cita cancelada: rechazado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000006', 'c2000000-0000-4000-8000-000000000003', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         '23514', null, null),
        (49, 'cajera1', 'Cambiar los servicios de una cita cancelada: rechazado',
         $q$update appointment_services set quoted_price = 1 where appointment_id = 'c8000000-0000-4000-8000-000000000006'$q$,
         '0 filas', null, null),
        (50, 'cajera1', 'Modificar una cita que no existe: rechazado',
         $q$select public.update_appointment('c8000000-0000-4000-8000-000000000099', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', null, null)$q$,
         'P0002', null, null),
        -- ---------------------------------------------------------------------------
        -- Cancelar (P3)
        -- ---------------------------------------------------------------------------
        (51, 'barbero1', 'Barbero cancela la cita que él creó, con motivo: guarda quién, cuándo y por qué',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         'ok', null,
         $q$select status = 'cancelled' and cancelled_by = 'c1000000-0000-4000-8000-000000000002' and cancelled_at = now() and cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001'
            from appointments where id = 'c8000000-0000-4000-8000-000000000001'$q$),
        (52, 'barbero1', 'Barbero cancela sin motivo: rechazado',
         $q$update appointments set status = 'cancelled' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (53, 'barbero1', 'Barbero cancela con el motivo "otro" y una nota en blanco: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = '32000000-0000-4000-8000-000000000007', cancellation_note = '   ' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (54, 'barbero1', 'Barbero cancela la cita de otro barbero: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000003'$q$,
         '0 filas', null, null),
        (55, 'barbero1', 'Barbero cancela una cita suya que registró la cajera: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000002'$q$,
         '0 filas', null, null),
        (56, 'barbero1', 'Barbero cancela su cita ya en curso: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000004'$q$,
         '0 filas', null, null),
        (57, 'cajera1', 'Cajero en turno cancela cualquier cita, con motivo: permitido',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000003'$q$,
         'ok', null,
         $q$select status = 'cancelled' and cancelled_by = 'c1000000-0000-4000-8000-000000000004' and cancelled_at = now() and cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001'
            from appointments where id = 'c8000000-0000-4000-8000-000000000003'$q$),
        (58, 'cajera1', 'Cajero en turno cancela sin motivo: rechazado',
         $q$update appointments set status = 'cancelled' where id = 'c8000000-0000-4000-8000-000000000003'$q$,
         '23514', null, null),
        (59, 'admin', 'Administrador cancela una cita, con motivo: permitido',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         'ok', null,
         $q$select status = 'cancelled' and cancelled_by = 'c1000000-0000-4000-8000-000000000007' and cancelled_at = now() and cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001'
            from appointments where id = 'c8000000-0000-4000-8000-000000000001'$q$),
        (60, 'cajera1', 'Cajero en turno cancela una cita en curso: permitido',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000004'$q$,
         'ok', null, null),
        (61, 'cajera1', 'Cancelar una cita terminada: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000005'$q$,
         '23514', null, null),
        (62, 'cajera1', 'Cajero en turno borra físicamente una cita: rechazado',
         $q$delete from appointments where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (63, 'admin', 'Administrador borra físicamente una cita: rechazado',
         $q$delete from appointments where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (64, 'admin', 'Administrador cancela sin motivo: rechazado',
         $q$update appointments set status = 'cancelled' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        -- ---------------------------------------------------------------------------
        -- Quién canceló y cuándo
        -- ---------------------------------------------------------------------------
        (65, 'admin', 'Administrador ve quién canceló y cuándo',
         $q$select 1 from appointments a
           join public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000006']::uuid[]) c on c.appointment_id = a.id
           where c.cancelled_by_name = 'Cajera En Turno Agenda' and a.cancelled_at = '2027-06-07 09:00-07'$q$,
         'ok', null, null),
        (66, 'cajera1', 'Cajero en turno ve que canceló el barbero, y cuándo',
         $q$select 1 from appointments a
           join public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000001']::uuid[]) c on c.appointment_id = a.id
           where c.cancelled_by_name = 'Barbero Uno Agenda' and a.cancelled_at = now()$q$,
         'ok', $q$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000002', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         null),
        (67, 'cajera1', 'Cajero en turno ve que canceló el dueño, y cuándo',
         $q$select 1 from appointments a
           join public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000002']::uuid[]) c on c.appointment_id = a.id
           where c.cancelled_by_name = 'Dueño Agenda' and a.cancelled_at = now()$q$,
         'ok', $q$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000001', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000002'$q$,
         null),
        (68, 'dueno', 'Dueño (admin y barbero) ve quién canceló y cuándo',
         $q$select 1 from appointments a
           join public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000006']::uuid[]) c on c.appointment_id = a.id
           where c.cancelled_by_name = 'Cajera En Turno Agenda' and a.cancelled_at = '2027-06-07 09:00-07'$q$,
         'ok', null, null),
        (69, 'admin', 'La función no devuelve nada de una cita que no está cancelada',
         $q$select * from public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000001']::uuid[])$q$,
         '0 filas', null, null),
        (70, 'admin', 'Administrador sigue sin poder leer perfiles ajenos directamente',
         $q$select * from profiles where id = 'c1000000-0000-4000-8000-000000000004'$q$,
         '0 filas', null, null),
        (71, 'barbero1', 'Barbero ve la cita de su agenda que canceló la cajera, con la fecha y hora',
         $q$select 1 from appointments where id = 'c8000000-0000-4000-8000-000000000001' and status = 'cancelled' and cancelled_at = now()$q$,
         'ok', $q$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000004', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         null),
        (72, 'barbero1', 'Barbero no ve las canceladas de otro barbero',
         $q$select * from appointments where id = 'c8000000-0000-4000-8000-000000000006'$q$,
         '0 filas', null, null),
        (73, 'barbero1', 'Barbero pide quién canceló su cita, y fue la cajera: "Otra persona"',
         $q$select 1 from public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000001']::uuid[]) c where c.cancelled_by_name = 'Otra persona'$q$,
         'ok', $q$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000004', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         null),
        (74, 'barbero1', 'Barbero busca en profiles a quien canceló su cita: no lo ve',
         $q$select p.full_name from appointments a join profiles p on p.id = a.cancelled_by where a.id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', $q$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000004', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         null),
        (75, 'barbero1', 'Barbero busca en barbers al dueño que canceló su cita: no lo ve',
         $q$select b.display_name from appointments a join barbers b on b.profile_id = a.cancelled_by where a.id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', $q$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000001', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         null),
        (76, 'barbero1', 'Barbero lee su propia ficha de barbero: permitido',
         $q$select * from barbers where id = 'c2000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (77, 'cajera2', 'Cajero sin turno abierto en la tienda pide quién canceló: rechazado',
         $q$select * from public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000006']::uuid[])$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (78, 'sinrol', 'Usuario sin rol pide quién canceló: rechazado',
         $q$select * from public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000006']::uuid[])$q$,
         '42501', null, null),
        (79, 'barbero1', 'Barbero cancela enviando una hora de cancelación inventada: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001', cancelled_at = '2020-01-01' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (80, 'cajera1', 'Cajero en turno cancela enviando una hora de cancelación inventada: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001', cancelled_at = '2020-01-01' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (81, 'admin', 'Administrador cancela a nombre de otra persona: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001', cancelled_by = 'c1000000-0000-4000-8000-000000000004' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (82, 'admin', 'Administrador cambia la hora de una cancelación ya hecha: rechazado',
         $q$update appointments set cancelled_at = '2020-01-01' where id = 'c8000000-0000-4000-8000-000000000006'$q$,
         '42501', null, null),
        (83, 'cajera1', 'Crear una cita ya cancelada con hora inventada: rechazado',
         $q$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, status, cancelled_at, cancelled_by, cancellation_reason_id) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', '2027-06-09 10:00-07', '2027-06-09 10:40-07', 'c1000000-0000-4000-8000-000000000004', 'cancelled', '2020-01-01', 'c1000000-0000-4000-8000-000000000002', 'c3200000-0000-4000-8000-000000000001')$q$,
         '42501', null, null),
        -- ---------------------------------------------------------------------------
        -- Estados y hora real
        -- ---------------------------------------------------------------------------
        (84, 'cajera1', 'Iniciar una cita: guarda la hora real y NO mueve la reserva',
         $q$update appointments set status = 'in_progress' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         'ok', null,
         $q$select started_at = now() and scheduled_at = '2027-06-07 10:00-07' and ends_at = '2027-06-07 10:40-07'
            from appointments where id = 'c8000000-0000-4000-8000-000000000001'$q$),
        (85, 'cajera1', 'Terminar antes de tiempo: guarda la hora real y libera el resto de la reserva',
         $q$update appointments set status = 'completed' where id = 'c8000000-0000-4000-8000-000000000004'$q$,
         'ok', $q$update appointments set scheduled_at = now() - interval '20 minutes', ends_at = now() - interval '20 minutes' + interval '40 minutes', started_at = now() - interval '20 minutes' where id = 'c8000000-0000-4000-8000-000000000004'$q$,
         $q$select finished_at = now() and ends_at = now() from appointments where id = 'c8000000-0000-4000-8000-000000000004'$q$),
        (86, 'cajera1', 'Empezó y terminó tarde, con la siguiente cita enseguida: se permite y ninguna reserva se mueve',
         $q$update appointments set status = 'completed' where id = 'c8000000-0000-4000-8000-000000000004'$q$,
         'ok', $q$update appointments set scheduled_at = now() - interval '1 hour', ends_at = now() - interval '1 hour' + interval '40 minutes', started_at = now() - interval '30 minutes' where id = 'c8000000-0000-4000-8000-000000000004';
            insert into appointments (id, customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c8000000-0000-4000-8000-000000000007', 'c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', now() - interval '20 minutes', now() + interval '20 minutes', 'c1000000-0000-4000-8000-000000000004')$q$,
         $q$select (select finished_at = now() and ends_at = now() - interval '20 minutes' from appointments where id = 'c8000000-0000-4000-8000-000000000004')
               and (select scheduled_at = now() - interval '20 minutes' and ends_at = now() + interval '20 minutes' from appointments where id = 'c8000000-0000-4000-8000-000000000007')$q$),
        (87, 'cajera1', 'Enviar una hora real de inicio inventada: rechazado',
         $q$update appointments set status = 'in_progress', started_at = '2020-01-01' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (88, 'cajera1', 'Marcar una cita como cobrada a mano: rechazado (lo hará el cobro del ticket)',
         $q$update appointments set status = 'paid' where id = 'c8000000-0000-4000-8000-000000000005'$q$,
         '42501', null, null),
        (89, 'cajera1', 'Regresar una cita en curso a programada: rechazado',
         $q$update appointments set status = 'scheduled' where id = 'c8000000-0000-4000-8000-000000000004'$q$,
         '23514', null, null),
        (90, 'cajera2', 'Cajero sin turno abierto en la tienda inicia una cita: rechazado',
         $q$update appointments set status = 'in_progress' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        -- ---------------------------------------------------------------------------
        -- Motivos de cancelación (0017)
        -- ---------------------------------------------------------------------------
        (91, 'barbero1', 'Barbero ve su propia cancelación con su nombre',
         $q$select 1 from public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000001']::uuid[]) c where c.cancelled_by_name = 'Barbero Uno Agenda'$q$,
         'ok', $q$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000002', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         null),
        (92, 'barbero1', 'Barbero pide quién canceló una cita de otro barbero: no recibe nada',
         $q$select * from public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000006']::uuid[])$q$,
         '0 filas', null, null),
        (93, 'barbero1', 'Barbero cancela con un motivo que no está en la lista: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000099' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (94, 'cajera1', 'Cajero en turno cancela con un motivo que no está en la lista: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000099' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (95, 'barbero1', 'Barbero cancela con un motivo inactivo: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000002' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (96, 'admin', 'Administrador cancela con un motivo inactivo: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000002' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (97, 'cajera1', 'Motivo "otro" sin nota: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = '32000000-0000-4000-8000-000000000007' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (98, 'cajera1', 'Motivo "otro" con una nota de 121 caracteres: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = '32000000-0000-4000-8000-000000000007', cancellation_note = repeat('x', 121) where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (99, 'barbero1', 'Motivo "otro" con una nota de 120 caracteres: permitido',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = '32000000-0000-4000-8000-000000000007', cancellation_note = repeat('x', 120) where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         'ok', null,
         $q$select length(cancellation_note) = 120 from appointments where id = 'c8000000-0000-4000-8000-000000000001'$q$),
        (100, 'cajera1', 'Otro motivo con nota: permitido (la nota es opcional y se guarda sin espacios sobrantes)',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001', cancellation_note = '  Avisó tarde ' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         'ok', null,
         $q$select cancellation_note = 'Avisó tarde' from appointments where id = 'c8000000-0000-4000-8000-000000000001'$q$),
        (101, 'cajera1', 'Otro motivo con una nota de 121 caracteres: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001', cancellation_note = repeat('x', 121) where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (102, 'cajera1', 'Cajero en turno cambia el motivo de una cita ya cancelada: rechazado',
         $q$update appointments set cancellation_reason_id = '32000000-0000-4000-8000-000000000007', cancellation_note = 'Cambiado' where id = 'c8000000-0000-4000-8000-000000000006'$q$,
         '23514', null, null),
        (103, 'admin', 'Administrador cambia la nota de una cita ya cancelada: rechazado',
         $q$update appointments set cancellation_note = 'Cambiada' where id = 'c8000000-0000-4000-8000-000000000006'$q$,
         '23514', null, null),
        (104, 'cajera1', 'Poner un motivo a una cita sin cancelarla: rechazado',
         $q$update appointments set cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (105, 'cajera1', 'Crear una cita programada con un motivo de cancelación: rechazado',
         $q$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, cancellation_reason_id) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', '2027-06-09 10:00-07', '2027-06-09 10:40-07', 'c1000000-0000-4000-8000-000000000004', 'c3200000-0000-4000-8000-000000000001')$q$,
         '42501', null, null),
        (106, 'barbero1', 'Barbero cancela a nombre de otra persona: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001', cancelled_by = 'c1000000-0000-4000-8000-000000000004' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (107, 'cajera1', 'Cajero en turno cancela a nombre de otra persona: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001', cancelled_by = 'c1000000-0000-4000-8000-000000000002' where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (108, 'barbero1', 'Desactivar un motivo no cambia las citas ya canceladas: se sigue leyendo',
         $q$select 1 from appointments a join cancellation_reasons r on r.id = a.cancellation_reason_id where a.id = 'c8000000-0000-4000-8000-000000000001' and r.name = 'Motivo de prueba (05)'$q$,
         'ok', $q$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000002', cancellation_reason_id = 'c3200000-0000-4000-8000-000000000001' where id = 'c8000000-0000-4000-8000-000000000001';
            update cancellation_reasons set is_active = false where id = 'c3200000-0000-4000-8000-000000000001'$q$,
         $q$update appointments set notes = 'La base sí puede corregirla' where id = 'c8000000-0000-4000-8000-000000000001' returning true$q$),
        (109, 'cajera2', 'Cajero que no abrió el turno ve las citas de todos los barberos con el turno de la tienda abierto (0019)',
         $q$select * from appointments where id = 'c8000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null)
      ) as c(n, usuario, descripcion, sentencia, esperado, preparar, verificar)
      order by c.n
    loop
      begin
        if prueba.preparar is not null then
          execute prueba.preparar;
        end if;
        perform set_config('request.jwt.claims',
          json_build_object('sub', prueba.usuario_id, 'role', 'authenticated')::text, true);
        set local role authenticated;
        begin
          execute prueba.sentencia;
          get diagnostics v_filas = row_count;
          v_resultado := case when v_filas = 0 then '0 filas' else 'ok' end;
        exception when others then
          v_resultado := sqlstate;
        end;
        reset role;
        if v_resultado = 'ok' and prueba.verificar is not null then
          execute prueba.verificar into v_ok;
          if not coalesce(v_ok, false) then
            v_resultado := 'ok, pero la verificación falló';
          end if;
        end if;
        -- Deshace lo de esta prueba (datos, rol y claims).
        raise exception using errcode = 'P0098', message = 'deshacer prueba';
      exception
        when sqlstate 'P0098' then null;
      end;
      v_res := v_res || "is"(v_resultado, prueba.esperado, prueba.descripcion);
    end loop;

    -- =========================================================================
    -- 06 · Catálogo, encargado, nombre completo y motivos (157 pruebas). Datos propios:
    --      ids b…, julio 2027. A (27) restricciones, B (130) por rol, cada una en su
    --      propia subtransacción que siempre se deshace.
    -- =========================================================================
    -- Si en el proyecto hay un turno abierto, se cierra (se deshace al final): solo
    -- puede haber uno, y aquí se abre el de la cajera en turno.
    update cash_shifts set status = 'closed', closed_at = now() where status = 'open';

    insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data) values
      ('00000000-0000-0000-0000-000000000000', 'b1000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'catalogo.encargado@example.com', '{"full_name":"Encargado Catálogo"}'),
      ('00000000-0000-0000-0000-000000000000', 'b1000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'catalogo.admin@example.com', '{"full_name":"Admin Catálogo"}'),
      ('00000000-0000-0000-0000-000000000000', 'b1000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'catalogo.cajera1@example.com', '{"full_name":"Cajera En Turno Catálogo"}'),
      ('00000000-0000-0000-0000-000000000000', 'b1000000-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'catalogo.cajera2@example.com', '{"full_name":"Cajera Sin Turno Catálogo"}'),
      ('00000000-0000-0000-0000-000000000000', 'b1000000-0000-4000-8000-000000000005', 'authenticated', 'authenticated', 'catalogo.barbero1@example.com', '{"full_name":"Barbero Uno Catálogo"}'),
      ('00000000-0000-0000-0000-000000000000', 'b1000000-0000-4000-8000-000000000006', 'authenticated', 'authenticated', 'catalogo.barbero2@example.com', '{"full_name":"Barbero Dos Catálogo"}'),
      ('00000000-0000-0000-0000-000000000000', 'b1000000-0000-4000-8000-000000000007', 'authenticated', 'authenticated', 'catalogo.encbarbero@example.com', '{"full_name":"Encargado Barbero Catálogo"}'),
      ('00000000-0000-0000-0000-000000000000', 'b1000000-0000-4000-8000-000000000008', 'authenticated', 'authenticated', 'catalogo.sinrol@example.com', '{"full_name":"Sin Rol Catálogo"}'),
      ('00000000-0000-0000-0000-000000000000', 'b1000000-0000-4000-8000-000000000009', 'authenticated', 'authenticated', 'catalogo.encinactivo@example.com', '{"full_name":"Encargado Inactivo Catálogo"}');

    -- 0012 ya creó los perfiles; esto solo asegura el nombre.
    insert into profiles (id, full_name) values
      ('b1000000-0000-4000-8000-000000000001', 'Encargado Catálogo'),
      ('b1000000-0000-4000-8000-000000000002', 'Admin Catálogo'),
      ('b1000000-0000-4000-8000-000000000003', 'Cajera En Turno Catálogo'),
      ('b1000000-0000-4000-8000-000000000004', 'Cajera Sin Turno Catálogo'),
      ('b1000000-0000-4000-8000-000000000005', 'Barbero Uno Catálogo'),
      ('b1000000-0000-4000-8000-000000000006', 'Barbero Dos Catálogo'),
      ('b1000000-0000-4000-8000-000000000007', 'Encargado Barbero Catálogo'),
      ('b1000000-0000-4000-8000-000000000008', 'Sin Rol Catálogo'),
      ('b1000000-0000-4000-8000-000000000009', 'Encargado Inactivo Catálogo')
      on conflict (id) do update set full_name = excluded.full_name;

    insert into profile_roles (profile_id, role_id)
    select p.id::uuid, r.id
    from (values
      ('b1000000-0000-4000-8000-000000000001', 'manager'),
      ('b1000000-0000-4000-8000-000000000002', 'admin'),
      ('b1000000-0000-4000-8000-000000000003', 'cashier'),
      ('b1000000-0000-4000-8000-000000000004', 'cashier'),
      ('b1000000-0000-4000-8000-000000000005', 'barber'),
      ('b1000000-0000-4000-8000-000000000006', 'barber'),
      ('b1000000-0000-4000-8000-000000000007', 'manager'),
      ('b1000000-0000-4000-8000-000000000007', 'barber'),
      ('b1000000-0000-4000-8000-000000000009', 'manager')
    ) as p(id, code)
    join roles r on r.code = p.code;

    update profiles set is_active = false where id = 'b1000000-0000-4000-8000-000000000009';

    insert into barbers (id, profile_id, display_name, commission_rate) values
      ('b2000000-0000-4000-8000-000000000001', 'b1000000-0000-4000-8000-000000000005', 'Barbero Uno (catálogo)',       55),
      ('b2000000-0000-4000-8000-000000000002', 'b1000000-0000-4000-8000-000000000006', 'Barbero Dos (catálogo)',       55),
      ('b2000000-0000-4000-8000-000000000003', 'b1000000-0000-4000-8000-000000000007', 'Encargado Barbero (catálogo)', 55);

    -- Sección 1: activa con un servicio activo. 2: activa y vacía. 3: inactiva con
    -- un servicio inactivo.
    insert into service_sections (id, name, sort_order, is_active) values
      ('b3100000-0000-4000-8000-000000000001', 'Barba (catálogo)',    50, true),
      ('b3100000-0000-4000-8000-000000000002', 'Vacía (catálogo)',    51, true),
      ('b3100000-0000-4000-8000-000000000003', 'Inactiva (catálogo)', 52, false);

    insert into services (id, name, price, duration_minutes, is_active, section_id) values
      ('b3000000-0000-4000-8000-000000000001', 'Barba (catálogo)',  120, 20, true,  'b3100000-0000-4000-8000-000000000001'),
      ('b3000000-0000-4000-8000-000000000002', 'Retiro (catálogo)',  90, 20, false, 'b3100000-0000-4000-8000-000000000003');

    insert into customers (id, full_name, phone, created_by) values
      ('b4000000-0000-4000-8000-000000000001', 'Cliente Catálogo', '5550199601', 'b1000000-0000-4000-8000-000000000003');

    insert into daily_closings (id, business_date) values
      ('b6000000-0000-4000-8000-000000000001', '2027-07-05');

    insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, status, opened_at, opening_float) values
      ('b7000000-0000-4000-8000-000000000001', 'b6000000-0000-4000-8000-000000000001', 'b1000000-0000-4000-8000-000000000003',
       'morning', 'open', '2027-07-05 09:00-07', 500);

    -- Motivos de cancelación propios, activos.
    insert into cancellation_reasons (id, code, name, sort_order) values
      ('b3200000-0000-4000-8000-000000000001', 'prueba_06',   'Motivo de prueba (06)', 90),
      ('b3200000-0000-4000-8000-000000000002', 'prueba_06_b', 'Otro de prueba (06)',   91);

    -- Citas 1 (barbero 1) y 2 (barbero 2) programadas; 3 cancelada.
    insert into appointments (id, customer_id, barber_id, scheduled_at, ends_at, status, cancelled_at, cancelled_by, cancellation_reason_id, created_by) values
      ('b8000000-0000-4000-8000-000000000001', 'b4000000-0000-4000-8000-000000000001', 'b2000000-0000-4000-8000-000000000001', '2027-07-06 10:00-07', '2027-07-06 10:20-07', 'scheduled', null, null, null, 'b1000000-0000-4000-8000-000000000003'),
      ('b8000000-0000-4000-8000-000000000002', 'b4000000-0000-4000-8000-000000000001', 'b2000000-0000-4000-8000-000000000002', '2027-07-06 10:00-07', '2027-07-06 10:20-07', 'scheduled', null, null, null, 'b1000000-0000-4000-8000-000000000003'),
      ('b8000000-0000-4000-8000-000000000003', 'b4000000-0000-4000-8000-000000000001', 'b2000000-0000-4000-8000-000000000002', '2027-07-06 12:00-07', '2027-07-06 12:20-07', 'cancelled', now(), 'b1000000-0000-4000-8000-000000000003', 'b3200000-0000-4000-8000-000000000001', 'b1000000-0000-4000-8000-000000000003');

    insert into appointment_services (appointment_id, service_id, quoted_price)
    select a::uuid, 'b3000000-0000-4000-8000-000000000001', 120
    from unnest(array['b8000000-0000-4000-8000-000000000001', 'b8000000-0000-4000-8000-000000000002', 'b8000000-0000-4000-8000-000000000003']) as a;

    -- A. Restricciones de secciones, servicios, clientes y motivos (27)
    v_res := v_res || "is"(
      (select string_agg(v.name, ', ' order by v.name) from services v join service_sections s on s.id = v.section_id
       where s.name = 'Cortes' and v.id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')),
      'Corte grande, Corte mediano',
      'Los dos cortes reales están en la sección Cortes');
    v_res := v_res || throws_ok(
      $$insert into services (name, price, duration_minutes) values ('Sin sección (06)', 100, 20)$$,
      '23502', null, 'Servicio sin sección: rechazado');
    v_res := v_res || throws_ok(
      $$insert into service_sections (name) values ('  BARBA (Catálogo) ')$$,
      '23505', null, 'Sección con el mismo nombre en mayúsculas y con espacios: rechazada');
    v_res := v_res || throws_ok(
      $$insert into service_sections (name) values ('   ')$$,
      '23514', null, 'Sección sin nombre: rechazada');
    v_res := v_res || throws_ok(
      $$insert into service_sections (name, sort_order) values ('Orden negativo (06)', -1)$$,
      '23514', null, 'Sección con orden negativo: rechazada');
    v_res := v_res || throws_ok(
      $$update service_sections set is_active = false where id = 'b3100000-0000-4000-8000-000000000001'$$,
      '23514', null, 'Desactivar una sección con servicios activos: rechazado');
    v_res := v_res || throws_ok(
      $$insert into services (name, price, duration_minutes, section_id) values ('En inactiva (06)', 100, 20, 'b3100000-0000-4000-8000-000000000003')$$,
      '23514', null, 'Servicio activo en una sección inactiva: rechazado');
    v_res := v_res || throws_ok(
      $$update services set is_active = true where id = 'b3000000-0000-4000-8000-000000000002'$$,
      '23514', null, 'Reactivar un servicio de una sección inactiva: rechazado');
    v_res := v_res || throws_ok(
      $$update services set section_id = 'b3100000-0000-4000-8000-000000000003' where id = 'b3000000-0000-4000-8000-000000000001'$$,
      '23514', null, 'Mover un servicio activo a una sección inactiva: rechazado');
    v_res := v_res || lives_ok(
      $$update services set price = 95 where id = 'b3000000-0000-4000-8000-000000000002'$$,
      'Corregir un servicio inactivo de una sección inactiva: permitido');
    v_res := v_res || throws_ok(
      $$insert into customers (full_name, phone, created_by) values ('Ana', '5550199611', 'b1000000-0000-4000-8000-000000000003')$$,
      '23514', null, 'Cliente con una sola palabra: rechazado');
    v_res := v_res || throws_ok(
      $$insert into customers (full_name, phone, created_by) values ('  Ana   ', '5550199612', 'b1000000-0000-4000-8000-000000000003')$$,
      '23514', null, 'Cliente con una palabra y espacios: rechazado');
    v_res := v_res || lives_ok(
      $$insert into customers (full_name, phone, created_by) values ('Ana López', '5550199613', 'b1000000-0000-4000-8000-000000000003')$$,
      'Cliente con nombre y apellido: permitido');
    v_res := v_res || "is"(
      (select not convalidated from pg_constraint where conname = 'customers_full_name_two_words_chk'),
      true,
      'La regla de nombre y apellido no revisa a los clientes anteriores (NOT VALID)');
    v_res := v_res || "is"(
      (select string_agg(action, ', ') from audit_logs where table_name = 'service_sections' and record_id = 'b3100000-0000-4000-8000-000000000001'),
      'insert',
      'Las secciones quedan en la bitácora');
    v_res := v_res || ok(
      (select array_agg(code) from cancellation_reasons) @> array['reprogramado', 'no_show', 'cancelo_aviso', 'barbero_no_disponible', 'barberia_no_atiende', 'duplicada', 'otro'],
      'Los siete motivos de cancelación iniciales existen');
    v_res := v_res || throws_ok(
      $$insert into cancellation_reasons (code, name) values ('prueba_06', 'Código repetido (06)')$$,
      '23505', null, 'Motivo con un código repetido: rechazado');
    v_res := v_res || throws_ok(
      $$insert into cancellation_reasons (code, name) values ('prueba_06_c', ' MOTIVO de prueba (06) ')$$,
      '23505', null, 'Motivo con el mismo nombre en mayúsculas y con espacios: rechazado');
    v_res := v_res || throws_ok(
      $$insert into cancellation_reasons (code, name) values ('Con Espacios', 'Código inválido (06)')$$,
      '23514', null, 'Motivo con un código con mayúsculas o espacios: rechazado');
    v_res := v_res || throws_ok(
      $$insert into cancellation_reasons (code, name) values ('prueba_06_c', '   ')$$,
      '23514', null, 'Motivo sin nombre: rechazado');
    v_res := v_res || "is"(
      (select string_agg(action, ', ') from audit_logs where table_name = 'cancellation_reasons' and record_id = 'b3200000-0000-4000-8000-000000000001'),
      'insert',
      'Los motivos de cancelación quedan en la bitácora');
    -- Con solo dos activos, se desactivan uno tras otro. Antes se guarda qué motivos
    -- estaban activos (los reales de 0017 y los de esta prueba) para dejarlos igual
    -- al terminar: si no, las secciones siguientes del mismo script (07, 08)
    -- encontrarían los motivos reales inactivos.
    create temp table cbc_motivos_activos_06 on commit drop as
      select id from cancellation_reasons where is_active;
    update cancellation_reasons set is_active = (id in ('b3200000-0000-4000-8000-000000000001', 'b3200000-0000-4000-8000-000000000002'));
    v_res := v_res || lives_ok(
      $$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$$,
      'Desactivar un motivo mientras quede otro activo: permitido');
    v_res := v_res || throws_ok(
      $$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000002'$$,
      '23514', 'Debe quedar al menos un motivo de cancelación activo.', 'Desactivar enseguida el último motivo activo: rechazado, con mensaje claro');
    v_res := v_res || "is"(
      (select string_agg(id::text, ', ') from cancellation_reasons where is_active),
      'b3200000-0000-4000-8000-000000000002',
      'Después del rechazo, el último motivo sigue activo');
    v_res := v_res || throws_ok(
      $$update cancellation_reasons set is_active = false$$,
      '23514', 'Debe quedar al menos un motivo de cancelación activo.', 'Desactivar todos los motivos de una vez: rechazado');
    v_res := v_res || lives_ok(
      $$update cancellation_reasons set name = 'Inactivo renombrado (06)' where id = 'b3200000-0000-4000-8000-000000000001'$$,
      'Corregir un motivo inactivo mientras quede otro activo: permitido');
    -- Restaura los motivos activos de antes de la prueba y el nombre del motivo propio.
    update cancellation_reasons set name = 'Motivo de prueba (06)' where id = 'b3200000-0000-4000-8000-000000000001';
    update cancellation_reasons set is_active = (id in (select id from cbc_motivos_activos_06));
    v_res := v_res || ok(
      (select array_agg(id order by id) from cancellation_reasons where is_active)
      = (select array_agg(id order by id) from cbc_motivos_activos_06),
      'Al terminar, los motivos activos quedan como antes de la prueba (los reales de 0017 siguen activos)');
    drop table cbc_motivos_activos_06;

    -- B. Con sesión, por rol (130)
    for prueba in
      select c.descripcion, c.sentencia, c.esperado, c.preparar, c.verificar,
        case c.usuario
          when 'encargado'   then 'b1000000-0000-4000-8000-000000000001'
          when 'admin'       then 'b1000000-0000-4000-8000-000000000002'
          when 'cajera1'     then 'b1000000-0000-4000-8000-000000000003'
          when 'cajera2'     then 'b1000000-0000-4000-8000-000000000004'
          when 'barbero1'    then 'b1000000-0000-4000-8000-000000000005'
          when 'barbero2'    then 'b1000000-0000-4000-8000-000000000006'
          when 'encbarbero'  then 'b1000000-0000-4000-8000-000000000007'
          when 'sinrol'      then 'b1000000-0000-4000-8000-000000000008'
          when 'encinactivo' then 'b1000000-0000-4000-8000-000000000009'
        end::uuid as usuario_id
      from (values
        -- ---------------------------------------------------------------------------
        -- Secciones: administrador y encargado
        -- ---------------------------------------------------------------------------
        (1, 'encargado', 'Encargado lee las secciones: permitido',
         $q$select * from service_sections$q$,
         'ok', null, null),
        (2, 'encargado', 'Encargado crea una sección: permitido',
         $q$insert into service_sections (name, sort_order) values ('Faciales (06)', 60)$q$,
         'ok', null, $q$select is_active and sort_order = 60 from service_sections where name = 'Faciales (06)'$q$),
        (3, 'encargado', 'Encargado cambia nombre y orden de una sección: permitido',
         $q$update service_sections set name = 'Barba y bigote (06)', sort_order = 5 where id = 'b3100000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (4, 'encargado', 'Encargado desactiva una sección sin servicios activos: permitido',
         $q$update service_sections set is_active = false where id = 'b3100000-0000-4000-8000-000000000002'$q$,
         'ok', null, $q$select not is_active from service_sections where id = 'b3100000-0000-4000-8000-000000000002'$q$),
        (5, 'encargado', 'Encargado desactiva una sección con servicios activos: rechazado',
         $q$update service_sections set is_active = false where id = 'b3100000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (6, 'encargado', 'Encargado borra una sección: rechazado',
         $q$delete from service_sections where id = 'b3100000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (7, 'encargado', 'Encargado elige el id de una sección: rechazado',
         $q$insert into service_sections (id, name) values ('b3100000-0000-4000-8000-000000000009', 'Con id (06)')$q$,
         '42501', null, null),
        (8, 'admin', 'Administrador crea una sección: permitido',
         $q$insert into service_sections (name, sort_order) values ('Faciales (06)', 60)$q$,
         'ok', null, null),
        (9, 'admin', 'Administrador desactiva una sección sin servicios activos: permitido',
         $q$update service_sections set is_active = false where id = 'b3100000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (10, 'admin', 'Administrador borra una sección: rechazado',
         $q$delete from service_sections where id = 'b3100000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        -- ---------------------------------------------------------------------------
        -- Servicios: administrador y encargado
        -- ---------------------------------------------------------------------------
        (11, 'encargado', 'Encargado crea un servicio sin nivel: permitido',
         $q$insert into services (name, price, duration_minutes, section_id) values ('Cejas (06)', 80, 15, 'b3100000-0000-4000-8000-000000000001')$q$,
         'ok', null, $q$select level is null and is_active from services where name = 'Cejas (06)'$q$),
        (12, 'encargado', 'Encargado cambia un precio: permitido, y las citas conservan el costo informado',
         $q$update services set price = 150 where id = 'b3000000-0000-4000-8000-000000000001'$q$,
         'ok', null, $q$select (select price = 150 from services where id = 'b3000000-0000-4000-8000-000000000001') and (select quoted_price = 120 from appointment_services where appointment_id = 'b8000000-0000-4000-8000-000000000001')$q$),
        (13, 'encargado', 'Encargado cambia la sección de un servicio: permitido',
         $q$update services set section_id = 'b3100000-0000-4000-8000-000000000002' where id = 'b3000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (14, 'encargado', 'Encargado desactiva un servicio: permitido',
         $q$update services set is_active = false where id = 'b3000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (15, 'encargado', 'Encargado borra un servicio: rechazado',
         $q$delete from services where id = 'b3000000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (16, 'admin', 'Administrador desactiva un servicio: permitido',
         $q$update services set is_active = false where id = 'b3000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        -- ---------------------------------------------------------------------------
        -- Catálogo: los demás solo leen
        -- ---------------------------------------------------------------------------
        (17, 'cajera1', 'Cajero en turno lee las secciones: permitido',
         $q$select * from service_sections$q$,
         'ok', null, null),
        (18, 'cajera1', 'Cajero en turno crea una sección: rechazado',
         $q$insert into service_sections (name, sort_order) values ('Faciales (06)', 60)$q$,
         '42501', null, null),
        (19, 'cajera1', 'Cajero en turno modifica una sección: rechazado',
         $q$update service_sections set name = 'Cambiada (06)' where id = 'b3100000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (20, 'cajera1', 'Cajero en turno crea un servicio: rechazado',
         $q$insert into services (name, price, duration_minutes, section_id) values ('Cejas (06)', 80, 15, 'b3100000-0000-4000-8000-000000000001')$q$,
         '42501', null, null),
        (21, 'cajera1', 'Cajero en turno cambia un precio: rechazado',
         $q$update services set price = 150 where id = 'b3000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (22, 'cajera2', 'Cajero sin turno abierto en la tienda lee las secciones: permitido',
         $q$select * from service_sections$q$,
         'ok', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (23, 'cajera2', 'Cajero sin turno abierto en la tienda crea una sección: rechazado',
         $q$insert into service_sections (name, sort_order) values ('Faciales (06)', 60)$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (24, 'cajera2', 'Cajero sin turno abierto en la tienda modifica una sección: rechazado',
         $q$update service_sections set name = 'Cambiada (06)' where id = 'b3100000-0000-4000-8000-000000000001'$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (25, 'cajera2', 'Cajero sin turno abierto en la tienda crea un servicio: rechazado',
         $q$insert into services (name, price, duration_minutes, section_id) values ('Cejas (06)', 80, 15, 'b3100000-0000-4000-8000-000000000001')$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (26, 'cajera2', 'Cajero sin turno abierto en la tienda cambia un precio: rechazado',
         $q$update services set price = 150 where id = 'b3000000-0000-4000-8000-000000000001'$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (27, 'barbero1', 'Barbero lee las secciones: permitido',
         $q$select * from service_sections$q$,
         'ok', null, null),
        (28, 'barbero1', 'Barbero crea una sección: rechazado',
         $q$insert into service_sections (name, sort_order) values ('Faciales (06)', 60)$q$,
         '42501', null, null),
        (29, 'barbero1', 'Barbero modifica una sección: rechazado',
         $q$update service_sections set name = 'Cambiada (06)' where id = 'b3100000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (30, 'barbero1', 'Barbero crea un servicio: rechazado',
         $q$insert into services (name, price, duration_minutes, section_id) values ('Cejas (06)', 80, 15, 'b3100000-0000-4000-8000-000000000001')$q$,
         '42501', null, null),
        (31, 'barbero1', 'Barbero cambia un precio: rechazado',
         $q$update services set price = 150 where id = 'b3000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (32, 'sinrol', 'Usuario sin rol lee las secciones: no ve ninguna',
         $q$select * from service_sections$q$,
         '0 filas', null, null),
        (33, 'sinrol', 'Usuario sin rol lee los servicios: no ve ninguno',
         $q$select * from services$q$,
         '0 filas', null, null),
        (34, 'sinrol', 'Usuario sin rol crea una sección: rechazado',
         $q$insert into service_sections (name, sort_order) values ('Faciales (06)', 60)$q$,
         '42501', null, null),
        (35, 'sinrol', 'Usuario sin rol cambia un precio: rechazado',
         $q$update services set price = 150 where id = 'b3000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (36, 'encinactivo', 'Encargado con el perfil inactivo lee las secciones: no ve ninguna',
         $q$select * from service_sections$q$,
         '0 filas', null, null),
        (37, 'encinactivo', 'Encargado con el perfil inactivo lee los servicios: no ve ninguno',
         $q$select * from services$q$,
         '0 filas', null, null),
        (38, 'encinactivo', 'Encargado con el perfil inactivo crea una sección: rechazado',
         $q$insert into service_sections (name, sort_order) values ('Faciales (06)', 60)$q$,
         '42501', null, null),
        (39, 'encinactivo', 'Encargado con el perfil inactivo cambia un precio: rechazado',
         $q$update services set price = 150 where id = 'b3000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (40, 'cajera1', 'Un servicio de una sección nueva se puede agendar enseguida: permitido',
         $q$select public.create_appointment('b2000000-0000-4000-8000-000000000001', array['b3000000-0000-4000-8000-000000000009']::uuid[], 'b4000000-0000-4000-8000-000000000001', '2027-07-06 15:00-07')$q$,
         'ok', $q$with s as (insert into service_sections (name) values ('Faciales (06)') returning id) insert into services (id, name, price, duration_minutes, section_id) select 'b3000000-0000-4000-8000-000000000009', 'Limpieza (06)', 200, 30, id from s$q$, $q$select count(*) = 1 from appointments where barber_id = 'b2000000-0000-4000-8000-000000000001' and ends_at = '2027-07-06 15:30-07'$q$),
        -- ---------------------------------------------------------------------------
        -- Encargado: agenda completa, solo lectura
        -- ---------------------------------------------------------------------------
        (41, 'encargado', 'Encargado ve la cita de un barbero: permitido',
         $q$select * from appointments where id = 'b8000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (42, 'encargado', 'Encargado ve la cita de otro barbero: permitido',
         $q$select * from appointments where id = 'b8000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (43, 'encargado', 'Encargado ve una cita cancelada: permitido',
         $q$select * from appointments where id = 'b8000000-0000-4000-8000-000000000003'$q$,
         'ok', null, null),
        (44, 'encargado', 'Encargado ve los servicios de una cita: permitido',
         $q$select * from appointment_services where appointment_id = 'b8000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (45, 'encargado', 'Encargado lee la tabla barbers (tiene el porcentaje de comisión): no ve ninguno',
         $q$select commission_rate from barbers$q$,
         '0 filas', null, null),
        (46, 'encargado', 'Encargado ve quién canceló y cuándo',
         $q$select 1 from appointments a join public.list_appointment_cancellers(array['b8000000-0000-4000-8000-000000000003']::uuid[]) c on c.appointment_id = a.id where c.cancelled_by_name = 'Cajera En Turno Catálogo' and a.cancelled_at = now()$q$,
         'ok', null, null),
        (47, 'encargado', 'Encargado crea una cita (función): rechazado',
         $q$select public.create_appointment('b2000000-0000-4000-8000-000000000001', array['b3000000-0000-4000-8000-000000000001']::uuid[], 'b4000000-0000-4000-8000-000000000001', '2027-07-06 16:00-07')$q$,
         '42501', null, null),
        (48, 'encargado', 'Encargado crea una cita (tabla): rechazado',
         $q$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('b4000000-0000-4000-8000-000000000001', 'b2000000-0000-4000-8000-000000000001', '2027-07-06 16:00-07', '2027-07-06 16:20-07', 'b1000000-0000-4000-8000-000000000001')$q$,
         '42501', null, null),
        (49, 'encargado', 'Encargado registra un walk-in: rechazado',
         $q$select public.create_appointment('b2000000-0000-4000-8000-000000000001', array['b3000000-0000-4000-8000-000000000001']::uuid[], p_is_walk_in => true)$q$,
         '42501', null, null),
        (50, 'encargado', 'Encargado modifica una cita (función): rechazado',
         $q$select public.update_appointment('b8000000-0000-4000-8000-000000000001', 'b2000000-0000-4000-8000-000000000002', array['b3000000-0000-4000-8000-000000000001']::uuid[], 'b4000000-0000-4000-8000-000000000001')$q$,
         '42501', null, null),
        (51, 'encargado', 'Encargado modifica las notas de una cita: rechazado',
         $q$update appointments set notes = 'x' where id = 'b8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (52, 'encargado', 'Encargado inicia una cita: rechazado',
         $q$update appointments set status = 'in_progress' where id = 'b8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (53, 'encargado', 'Encargado cancela una cita: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'b3200000-0000-4000-8000-000000000001' where id = 'b8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (54, 'encargado', 'Encargado borra una cita: rechazado',
         $q$delete from appointments where id = 'b8000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (55, 'encargado', 'Encargado cambia el costo de un servicio de una cita: rechazado',
         $q$update appointment_services set quoted_price = 1 where appointment_id = 'b8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (56, 'encargado', 'Encargado agrega un servicio a una cita: rechazado',
         $q$insert into appointment_services (appointment_id, service_id, quoted_price) values ('b8000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', 170)$q$,
         '42501', null, null),
        (57, 'encargado', 'Encargado quita un servicio de una cita: rechazado',
         $q$delete from appointment_services where appointment_id = 'b8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (58, 'barbero1', 'El barbero sigue sin ver citas de otro barbero',
         $q$select * from appointments where id = 'b8000000-0000-4000-8000-000000000002'$q$,
         '0 filas', null, null),
        (59, 'encinactivo', 'Encargado con el perfil inactivo lee la agenda: no ve nada',
         $q$select * from appointments$q$,
         '0 filas', null, null),
        -- ---------------------------------------------------------------------------
        -- Encargado que también es barbero: suma ambos roles
        -- ---------------------------------------------------------------------------
        (60, 'encbarbero', 'Encargado y barbero ve la agenda de otro barbero: permitido',
         $q$select * from appointments where id = 'b8000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (61, 'encbarbero', 'Encargado y barbero crea una cita para sí mismo: permitido',
         $q$select public.create_appointment('b2000000-0000-4000-8000-000000000003', array['b3000000-0000-4000-8000-000000000001']::uuid[], 'b4000000-0000-4000-8000-000000000001', '2027-07-06 16:00-07')$q$,
         'ok', null, null),
        (62, 'encbarbero', 'Encargado y barbero crea una cita para otro barbero: rechazado (para él, ese barbero no existe)',
         $q$select public.create_appointment('b2000000-0000-4000-8000-000000000001', array['b3000000-0000-4000-8000-000000000001']::uuid[], 'b4000000-0000-4000-8000-000000000001', '2027-07-06 16:00-07')$q$,
         '23514', null, null),
        (63, 'encbarbero', 'Encargado y barbero cancela una cita ajena: rechazado',
         $q$update appointments set status = 'cancelled', cancellation_reason_id = 'b3200000-0000-4000-8000-000000000001' where id = 'b8000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        -- ---------------------------------------------------------------------------
        -- Encargado: clientes, solo lectura
        -- ---------------------------------------------------------------------------
        (64, 'encargado', 'Encargado busca clientes: permitido',
         $q$select * from customers where phone like '55501996%'$q$,
         'ok', null, null),
        (65, 'encargado', 'Encargado registra un cliente: rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Cliente Encargado', '5550199621', 'b1000000-0000-4000-8000-000000000001')$q$,
         '42501', null, null),
        (66, 'encargado', 'Encargado edita un cliente: rechazado',
         $q$update customers set notes = 'x' where id = 'b4000000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (67, 'encargado', 'Encargado borra un cliente: rechazado',
         $q$delete from customers where id = 'b4000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (68, 'cajera1', 'Cajero en turno deja a un cliente sin apellido: rechazado',
         $q$update customers set full_name = 'Ana' where id = 'b4000000-0000-4000-8000-000000000001'$q$,
         '23514', null, null),
        (69, 'cajera2', 'Cajero sin turno abierto en la tienda registra un cliente sin apellido: rechazado',
         $q$insert into customers (full_name, phone, created_by) values ('Ana', '5550199622', 'b1000000-0000-4000-8000-000000000004')$q$,
         '23514', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        -- ---------------------------------------------------------------------------
        -- Encargado: cuentas, roles y caja siguen cerrados
        -- ---------------------------------------------------------------------------
        (70, 'encargado', 'Encargado asigna el rol administrador: rechazado',
         $q$insert into profile_roles (profile_id, role_id) select 'b1000000-0000-4000-8000-000000000008', id from roles where code = 'admin'$q$,
         '42501', null, null),
        (71, 'encargado', 'Encargado asigna el rol encargado: rechazado',
         $q$insert into profile_roles (profile_id, role_id) select 'b1000000-0000-4000-8000-000000000008', id from roles where code = 'manager'$q$,
         '42501', null, null),
        (72, 'encargado', 'Encargado asigna el rol cajero: rechazado',
         $q$insert into profile_roles (profile_id, role_id) select 'b1000000-0000-4000-8000-000000000008', id from roles where code = 'cashier'$q$,
         '42501', null, null),
        (73, 'encargado', 'Encargado asigna el rol barbero: rechazado',
         $q$insert into profile_roles (profile_id, role_id) select 'b1000000-0000-4000-8000-000000000008', id from roles where code = 'barber'$q$,
         '42501', null, null),
        (74, 'encargado', 'Encargado quita el rol administrador: rechazado',
         $q$delete from profile_roles where profile_id = 'b1000000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (75, 'encargado', 'Encargado desactiva a un usuario: rechazado',
         $q$update profiles set is_active = false where id = 'b1000000-0000-4000-8000-000000000004'$q$,
         '42501', null, null),
        (76, 'encargado', 'Encargado lee el perfil de otra persona: no lo ve',
         $q$select * from profiles where id = 'b1000000-0000-4000-8000-000000000004'$q$,
         '0 filas', null, null),
        (77, 'encargado', 'Encargado cambia el porcentaje de un barbero: rechazado',
         $q$update barbers set commission_rate = 60 where id = 'b2000000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (78, 'encargado', 'Encargado lee los turnos de caja: no ve ninguno',
         $q$select * from cash_shifts$q$,
         '0 filas', null, null),
        -- ---------------------------------------------------------------------------
        -- Motivos de cancelación
        -- ---------------------------------------------------------------------------
        (79, 'encargado', 'Encargado lee los motivos de cancelación: permitido',
         $q$select * from cancellation_reasons$q$,
         'ok', null, null),
        (80, 'encargado', 'Encargado crea un motivo: permitido',
         $q$insert into cancellation_reasons (code, name, sort_order) values ('prueba_06_c', 'Motivo nuevo (06)', 95)$q$,
         'ok', null, $q$select is_active and sort_order = 95 from cancellation_reasons where code = 'prueba_06_c'$q$),
        (81, 'encargado', 'Encargado cambia nombre y orden de un motivo: permitido',
         $q$update cancellation_reasons set name = 'Cambiado (06)', sort_order = 96 where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (82, 'encargado', 'Encargado desactiva un motivo: permitido',
         $q$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         'ok', null, $q$select not is_active from cancellation_reasons where id = 'b3200000-0000-4000-8000-000000000001'$q$),
        (83, 'encargado', 'Encargado cambia el código de un motivo: rechazado',
         $q$update cancellation_reasons set code = 'cambiado_06' where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (84, 'encargado', 'Encargado borra un motivo: rechazado',
         $q$delete from cancellation_reasons where id = 'b3200000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (85, 'admin', 'Administrador lee los motivos de cancelación: permitido',
         $q$select * from cancellation_reasons$q$,
         'ok', null, null),
        (86, 'admin', 'Administrador crea un motivo: permitido',
         $q$insert into cancellation_reasons (code, name, sort_order) values ('prueba_06_c', 'Motivo nuevo (06)', 95)$q$,
         'ok', null, $q$select is_active and sort_order = 95 from cancellation_reasons where code = 'prueba_06_c'$q$),
        (87, 'admin', 'Administrador cambia nombre y orden de un motivo: permitido',
         $q$update cancellation_reasons set name = 'Cambiado (06)', sort_order = 96 where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (88, 'admin', 'Administrador desactiva un motivo: permitido',
         $q$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         'ok', null, $q$select not is_active from cancellation_reasons where id = 'b3200000-0000-4000-8000-000000000001'$q$),
        (89, 'admin', 'Administrador cambia el código de un motivo: rechazado',
         $q$update cancellation_reasons set code = 'cambiado_06' where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '42501', null, null),
        (90, 'admin', 'Administrador borra un motivo: rechazado',
         $q$delete from cancellation_reasons where id = 'b3200000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (91, 'cajera1', 'Cajero en turno lee los motivos de cancelación: permitido',
         $q$select * from cancellation_reasons$q$,
         'ok', null, null),
        (92, 'cajera1', 'Cajero en turno crea un motivo: rechazado',
         $q$insert into cancellation_reasons (code, name, sort_order) values ('prueba_06_c', 'Motivo nuevo (06)', 95)$q$,
         '42501', null, null),
        (93, 'cajera1', 'Cajero en turno edita un motivo: rechazado',
         $q$update cancellation_reasons set name = 'Cambiado (06)', sort_order = 96 where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (94, 'cajera1', 'Cajero en turno desactiva un motivo: rechazado',
         $q$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (95, 'cajera1', 'Cajero en turno borra un motivo: rechazado',
         $q$delete from cancellation_reasons where id = 'b3200000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (96, 'cajera2', 'Cajero sin turno abierto en la tienda lee los motivos de cancelación: permitido',
         $q$select * from cancellation_reasons$q$,
         'ok', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (97, 'cajera2', 'Cajero sin turno abierto en la tienda crea un motivo: rechazado',
         $q$insert into cancellation_reasons (code, name, sort_order) values ('prueba_06_c', 'Motivo nuevo (06)', 95)$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (98, 'cajera2', 'Cajero sin turno abierto en la tienda edita un motivo: rechazado',
         $q$update cancellation_reasons set name = 'Cambiado (06)', sort_order = 96 where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (99, 'cajera2', 'Cajero sin turno abierto en la tienda desactiva un motivo: rechazado',
         $q$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (100, 'cajera2', 'Cajero sin turno abierto en la tienda borra un motivo: rechazado',
         $q$delete from cancellation_reasons where id = 'b3200000-0000-4000-8000-000000000002'$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (101, 'barbero1', 'Barbero lee los motivos de cancelación: permitido',
         $q$select * from cancellation_reasons$q$,
         'ok', null, null),
        (102, 'barbero1', 'Barbero crea un motivo: rechazado',
         $q$insert into cancellation_reasons (code, name, sort_order) values ('prueba_06_c', 'Motivo nuevo (06)', 95)$q$,
         '42501', null, null),
        (103, 'barbero1', 'Barbero edita un motivo: rechazado',
         $q$update cancellation_reasons set name = 'Cambiado (06)', sort_order = 96 where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (104, 'barbero1', 'Barbero desactiva un motivo: rechazado',
         $q$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (105, 'barbero1', 'Barbero borra un motivo: rechazado',
         $q$delete from cancellation_reasons where id = 'b3200000-0000-4000-8000-000000000002'$q$,
         '42501', null, null),
        (106, 'sinrol', 'Usuario sin rol lee los motivos de cancelación: no ve ninguno',
         $q$select * from cancellation_reasons$q$,
         '0 filas', null, null),
        (107, 'sinrol', 'Usuario sin rol crea un motivo: rechazado',
         $q$insert into cancellation_reasons (code, name, sort_order) values ('prueba_06_c', 'Motivo nuevo (06)', 95)$q$,
         '42501', null, null),
        (108, 'sinrol', 'Usuario sin rol edita un motivo: rechazado',
         $q$update cancellation_reasons set name = 'Cambiado (06)', sort_order = 96 where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        (109, 'encinactivo', 'Encargado con el perfil inactivo lee los motivos de cancelación: no ve ninguno',
         $q$select * from cancellation_reasons$q$,
         '0 filas', null, null),
        (110, 'encinactivo', 'Encargado con el perfil inactivo crea un motivo: rechazado',
         $q$insert into cancellation_reasons (code, name, sort_order) values ('prueba_06_c', 'Motivo nuevo (06)', 95)$q$,
         '42501', null, null),
        (111, 'encinactivo', 'Encargado con el perfil inactivo edita un motivo: rechazado',
         $q$update cancellation_reasons set name = 'Cambiado (06)', sort_order = 96 where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '0 filas', null, null),
        -- ---------------------------------------------------------------------------
        -- Nombres de los barberos y quién canceló
        -- ---------------------------------------------------------------------------
        (112, 'encargado', 'Encargado pide los nombres de los barberos: recibe a los de los demás',
         $q$select 1 from public.list_barber_names() b where b.barber_id = 'b2000000-0000-4000-8000-000000000002' and b.display_name = 'Barbero Dos (catálogo)'$q$,
         'ok', null, null),
        (113, 'encargado', 'La lista de nombres no incluye a un barbero inactivo',
         $q$select * from public.list_barber_names() b where b.barber_id = 'b2000000-0000-4000-8000-000000000002'$q$,
         '0 filas', $q$update barbers set is_active = false where id = 'b2000000-0000-4000-8000-000000000002'$q$, null),
        (114, 'encargado', 'Encargado pide por id el nombre de un barbero inactivo (citas pasadas): permitido',
         $q$select * from public.list_barber_names(array['b2000000-0000-4000-8000-000000000002']::uuid[])$q$,
         'ok', $q$update barbers set is_active = false where id = 'b2000000-0000-4000-8000-000000000002'$q$, null),
        (115, 'cajera1', 'Cajero en turno pide los nombres de los barberos: permitido',
         $q$select * from public.list_barber_names() b where b.barber_id = 'b2000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (116, 'barbero1', 'Barbero pide los nombres de los barberos: recibe el suyo',
         $q$select * from public.list_barber_names() b where b.barber_id = 'b2000000-0000-4000-8000-000000000001'$q$,
         'ok', null, null),
        (117, 'barbero1', 'Barbero pide los nombres de los barberos: no recibe otros',
         $q$select * from public.list_barber_names(array['b2000000-0000-4000-8000-000000000002', 'b2000000-0000-4000-8000-000000000003']::uuid[])$q$,
         '0 filas', null, null),
        (118, 'encbarbero', 'Encargado y barbero lee en barbers los porcentajes de los demás: no ve ninguno',
         $q$select commission_rate from barbers where id <> 'b2000000-0000-4000-8000-000000000003'$q$,
         '0 filas', null, null),
        (119, 'cajera2', 'Cajero sin turno abierto en la tienda pide los nombres de los barberos: rechazado',
         $q$select * from public.list_barber_names()$q$,
         '42501', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (120, 'sinrol', 'Usuario sin rol pide los nombres de los barberos: rechazado',
         $q$select * from public.list_barber_names()$q$,
         '42501', null, null),
        (121, 'encinactivo', 'Encargado con el perfil inactivo pide los nombres de los barberos: rechazado',
         $q$select * from public.list_barber_names()$q$,
         '42501', null, null),
        (122, 'encinactivo', 'Encargado con el perfil inactivo pide quién canceló: rechazado',
         $q$select * from public.list_appointment_cancellers(array['b8000000-0000-4000-8000-000000000003']::uuid[])$q$,
         '42501', null, null),
        (123, 'encbarbero', 'Encargado y barbero ve quién canceló la cita de otro barbero: permitido',
         $q$select 1 from public.list_appointment_cancellers(array['b8000000-0000-4000-8000-000000000003']::uuid[]) c where c.cancelled_by_name = 'Cajera En Turno Catálogo'$q$,
         'ok', null, null),
        -- ---------------------------------------------------------------------------
        -- Siempre queda un motivo activo; comisiones para el cajero en turno
        -- ---------------------------------------------------------------------------
        (124, 'encargado', 'Encargado desactiva el último motivo activo: rechazado por la base',
         $q$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '23514', $q$update cancellation_reasons set is_active = (id = 'b3200000-0000-4000-8000-000000000001')$q$, null),
        (125, 'admin', 'Administrador desactiva el último motivo activo: rechazado por la base',
         $q$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         '23514', $q$update cancellation_reasons set is_active = (id = 'b3200000-0000-4000-8000-000000000001')$q$, null),
        (126, 'encargado', 'Encargado desactiva un motivo y queda otro activo: permitido',
         $q$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$q$,
         'ok', $q$update cancellation_reasons set is_active = (id in ('b3200000-0000-4000-8000-000000000001', 'b3200000-0000-4000-8000-000000000002'))$q$, $q$select count(*) = 1 from cancellation_reasons where is_active$q$),
        (127, 'cajera1', 'Cajero en turno lee los porcentajes de comisión de los barberos (pago semanal): permitido',
         $q$select commission_rate from barbers where id = 'b2000000-0000-4000-8000-000000000002' and commission_rate = 55$q$,
         'ok', null, null),
        (128, 'cajera2', 'Cajero sin turno abierto en la tienda lee los porcentajes de comisión: no ve ninguno',
         $q$select commission_rate from barbers$q$,
         '0 filas', $q$update cash_shifts set status = 'closed', closed_at = now() where status = 'open'$q$, null),
        (129, 'cajera2', 'Cajero que no abrió el turno pide los nombres de los barberos con el turno de la tienda abierto: permitido (0019)',
         $q$select * from public.list_barber_names() b where b.barber_id = 'b2000000-0000-4000-8000-000000000002'$q$,
         'ok', null, null),
        (130, 'cajera2', 'Cajero que no abrió el turno lee los porcentajes de comisión con el turno de la tienda abierto: permitido (0019)',
         $q$select commission_rate from barbers where id = 'b2000000-0000-4000-8000-000000000002' and commission_rate = 55$q$,
         'ok', null, null)
      ) as c(n, usuario, descripcion, sentencia, esperado, preparar, verificar)
      order by c.n
    loop
      begin
        if prueba.preparar is not null then
          execute prueba.preparar;
        end if;
        perform set_config('request.jwt.claims',
          json_build_object('sub', prueba.usuario_id, 'role', 'authenticated')::text, true);
        set local role authenticated;
        begin
          execute prueba.sentencia;
          get diagnostics v_filas = row_count;
          v_resultado := case when v_filas = 0 then '0 filas' else 'ok' end;
        exception when others then
          v_resultado := sqlstate;
        end;
        reset role;
        if v_resultado = 'ok' and prueba.verificar is not null then
          execute prueba.verificar into v_ok;
          if not coalesce(v_ok, false) then
            v_resultado := 'ok, pero la verificación falló';
          end if;
        end if;
        -- Deshace lo de esta prueba (datos, rol y claims).
        raise exception using errcode = 'P0098', message = 'deshacer prueba';
      exception
        when sqlstate 'P0098' then null;
      end;
      v_res := v_res || "is"(v_resultado, prueba.esperado, prueba.descripcion);
    end loop;

    -- =========================================================================
    -- 07 · Usuarios y roles (78 pruebas). Datos propios: ids a7…, agosto 2027.
    --      A (28) estructura y reglas como postgres (el trigger de roles, también
    --      con la sesión del encargado y del administrador); B (50) por rol, cada
    --      una en su propia subtransacción que siempre se deshace.
    -- =========================================================================
    insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data) values
      ('00000000-0000-0000-0000-000000000000', 'a7100000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'usuarios.admin1@example.com', '{"full_name":"Admin Uno Usuarios"}'),
      ('00000000-0000-0000-0000-000000000000', 'a7100000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'usuarios.admin2@example.com', '{"full_name":"Admin Dos Usuarios"}'),
      ('00000000-0000-0000-0000-000000000000', 'a7100000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'usuarios.encargado@example.com', '{"full_name":"Encargado Usuarios"}'),
      ('00000000-0000-0000-0000-000000000000', 'a7100000-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'usuarios.cajera@example.com', '{"full_name":"Cajera Usuarios"}'),
      ('00000000-0000-0000-0000-000000000000', 'a7100000-0000-4000-8000-000000000005', 'authenticated', 'authenticated', 'usuarios.barbero@example.com', '{"full_name":"Barbero Usuarios"}'),
      ('00000000-0000-0000-0000-000000000000', 'a7100000-0000-4000-8000-000000000006', 'authenticated', 'authenticated', 'usuarios.sinrol@example.com', '{"full_name":"Sin Rol Usuarios"}'),
      ('00000000-0000-0000-0000-000000000000', 'a7100000-0000-4000-8000-000000000007', 'authenticated', 'authenticated', 'usuarios.admininactivo@example.com', '{"full_name":"Admin Inactivo Usuarios"}'),
      ('00000000-0000-0000-0000-000000000000', 'a7100000-0000-4000-8000-000000000008', 'authenticated', 'authenticated', 'usuarios.objetivo@example.com', '{"full_name":"Objetivo Usuarios"}');

    -- 0012 ya creó los perfiles; esto solo asegura el nombre.
    insert into profiles (id, full_name) values
      ('a7100000-0000-4000-8000-000000000001', 'Admin Uno Usuarios'),
      ('a7100000-0000-4000-8000-000000000002', 'Admin Dos Usuarios'),
      ('a7100000-0000-4000-8000-000000000003', 'Encargado Usuarios'),
      ('a7100000-0000-4000-8000-000000000004', 'Cajera Usuarios'),
      ('a7100000-0000-4000-8000-000000000005', 'Barbero Usuarios'),
      ('a7100000-0000-4000-8000-000000000006', 'Sin Rol Usuarios'),
      ('a7100000-0000-4000-8000-000000000007', 'Admin Inactivo Usuarios'),
      ('a7100000-0000-4000-8000-000000000008', 'Objetivo Usuarios')
      on conflict (id) do update set full_name = excluded.full_name;

    insert into profile_roles (profile_id, role_id)
    select p.id::uuid, r.id
    from (values
      ('a7100000-0000-4000-8000-000000000001', 'admin'),
      ('a7100000-0000-4000-8000-000000000002', 'admin'),
      ('a7100000-0000-4000-8000-000000000003', 'manager'),
      ('a7100000-0000-4000-8000-000000000004', 'cashier'),
      ('a7100000-0000-4000-8000-000000000005', 'barber'),
      ('a7100000-0000-4000-8000-000000000007', 'admin')
    ) as p(id, code)
    join roles r on r.code = p.code;

    update profiles set is_active = false where id = 'a7100000-0000-4000-8000-000000000007';

    insert into barbers (id, profile_id, display_name, commission_rate) values
      ('a7200000-0000-4000-8000-000000000001', 'a7100000-0000-4000-8000-000000000005', 'Barbero (usuarios)', 55);

    insert into customers (id, full_name, phone, created_by) values
      ('a7400000-0000-4000-8000-000000000001', 'Cliente Usuarios', '5550199701', 'a7100000-0000-4000-8000-000000000001');

    insert into appointments (id, customer_id, barber_id, scheduled_at, ends_at, status, created_by) values
      ('a7800000-0000-4000-8000-000000000001', 'a7400000-0000-4000-8000-000000000001', 'a7200000-0000-4000-8000-000000000001',
       '2027-08-02 10:00-07', '2027-08-02 10:20-07', 'scheduled', 'a7100000-0000-4000-8000-000000000001');

    -- =============================================================================
    -- A. Estructura y reglas de la base, como postgres (28 pruebas)
    -- =============================================================================
    v_res := v_res || has_column('public', 'profile_roles', 'is_active', 'profile_roles tiene is_active');
    v_res := v_res || col_not_null('public', 'profile_roles', 'is_active', 'profile_roles.is_active es obligatorio');
    v_res := v_res || ok(
      (select column_default from information_schema.columns
       where table_schema = 'public' and table_name = 'profile_roles' and column_name = 'is_active') = 'true',
      'Un rol nuevo nace activo');

    update profile_roles set is_active = false
    where profile_id = 'a7100000-0000-4000-8000-000000000004';
    v_res := v_res || ok(not public.has_role('a7100000-0000-4000-8000-000000000004', 'cashier'),
      'has_role ignora un rol desactivado');
    update profile_roles set is_active = true
    where profile_id = 'a7100000-0000-4000-8000-000000000004';
    v_res := v_res || ok(public.has_role('a7100000-0000-4000-8000-000000000004', 'cashier'),
      'has_role vuelve a contar el rol reactivado');

    v_res := v_res || throws_ok(
      $$delete from profile_roles where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
      '42501', null, 'Borrar un rol (aun sin sesión): rechazado, se desactiva');

    v_res := v_res || throws_ok(
      $$update profile_roles set role_id = (select id from roles where code = 'manager')
        where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
      '42501', null, 'Cambiar qué rol es una fila: rechazado');

    v_res := v_res || throws_ok(
      $$update profile_roles set is_active = false where role_id = (select id from roles where code = 'admin')$$,
      '23514', null, 'Quitar el rol a todos los administradores (sin sesión): rechazado por la base');

    v_res := v_res || throws_ok(
      $$update profiles set is_active = false
        where id in (select pr.profile_id from profile_roles pr join roles r on r.id = pr.role_id where r.code = 'admin')$$,
      '23514', null, 'Desactivar a todos los administradores (sin sesión): rechazado por la base');

    v_res := v_res || lives_ok(
      $$update profile_roles set is_active = false
        where profile_id = 'a7100000-0000-4000-8000-000000000002'
          and role_id = (select id from roles where code = 'admin')$$,
      'Quitar el rol a un administrador cuando queda otro activo: permitido');
    update profile_roles set is_active = true
    where profile_id = 'a7100000-0000-4000-8000-000000000002';

    -- El trigger exige al administrador para CUALQUIER rol, aunque la tabla tuviera
    -- permiso de escritura: aquí escribe postgres (con privilegios) pero con la
    -- sesión del encargado, así que lo único que rechaza es el trigger.
    perform set_config('request.jwt.claims',
      json_build_object('sub', 'a7100000-0000-4000-8000-000000000003', 'role', 'authenticated')::text, true);

    v_res := v_res || throws_ok(
      $$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'admin'$$,
      '42501', null, 'Trigger: el encargado asigna administrador (aun con permiso en la tabla): rechazado');
    v_res := v_res || throws_ok(
      $$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'manager'$$,
      '42501', null, 'Trigger: el encargado asigna encargado (aun con permiso en la tabla): rechazado');
    v_res := v_res || throws_ok(
      $$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'cashier'$$,
      '42501', null, 'Trigger: el encargado asigna cajero (aun con permiso en la tabla): rechazado');
    v_res := v_res || throws_ok(
      $$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'barber'$$,
      '42501', null, 'Trigger: el encargado asigna barbero (aun con permiso en la tabla): rechazado');
    v_res := v_res || throws_ok(
      $$update profile_roles set is_active = false where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
      '42501', null, 'Trigger: el encargado quita el rol cajero (aun con permiso en la tabla): rechazado');

    -- Con la sesión del administrador, el mismo cambio sí pasa (y se deja como estaba).
    perform set_config('request.jwt.claims',
      json_build_object('sub', 'a7100000-0000-4000-8000-000000000001', 'role', 'authenticated')::text, true);

    v_res := v_res || lives_ok(
      $$update profile_roles set is_active = false where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
      'Trigger: el administrador quita el rol cajero: permitido');
    v_res := v_res || lives_ok(
      $$update profile_roles set is_active = true where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
      'Trigger: el administrador vuelve a asignar el rol cajero: permitido');

    perform set_config('request.jwt.claims', '', true);

    v_res := v_res || ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.list_users()'::regprocedure),
      'list_users es SECURITY DEFINER con search_path vacío');
    v_res := v_res || ok(not has_function_privilege('anon', 'public.list_users()', 'execute'),
      'anon no tiene EXECUTE en list_users');
    v_res := v_res || ok(has_function_privilege('authenticated', 'public.list_users()', 'execute'),
      'authenticated tiene EXECUTE en list_users (valida el rol por dentro)');

    v_res := v_res || ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.set_user_roles(uuid, text[], text)'::regprocedure),
      'set_user_roles es SECURITY DEFINER con search_path vacío');
    v_res := v_res || ok(not has_function_privilege('anon', 'public.set_user_roles(uuid, text[], text)', 'execute'),
      'anon no tiene EXECUTE en set_user_roles');
    v_res := v_res || ok(has_function_privilege('authenticated', 'public.set_user_roles(uuid, text[], text)', 'execute'),
      'authenticated tiene EXECUTE en set_user_roles (valida el rol por dentro)');

    v_res := v_res || ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.set_user_active(uuid, boolean)'::regprocedure),
      'set_user_active es SECURITY DEFINER con search_path vacío');
    v_res := v_res || ok(not has_function_privilege('anon', 'public.set_user_active(uuid, boolean)', 'execute'),
      'anon no tiene EXECUTE en set_user_active');
    v_res := v_res || ok(has_function_privilege('authenticated', 'public.set_user_active(uuid, boolean)', 'execute'),
      'authenticated tiene EXECUTE en set_user_active (valida el rol por dentro)');

    v_res := v_res || "is"(
      (select string_agg(p.proname::text, ', ' order by p.proname)
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute')),
      'abrir_turno, autorizar_descuento, cerrar_turno, cobrar_cita, create_appointment, list_appointment_cancellers, list_barber_names, list_users, resumen_turno, set_user_active, set_user_roles, update_appointment',
      'authenticated no puede ejecutar ninguna otra función de public');

    v_res := v_res || ok(
      not exists (
        select 1
        from unnest(array['profiles', 'profile_roles', 'roles', 'barbers']) as tabla(nombre)
        where has_table_privilege('authenticated', format('public.%I', tabla.nombre), 'insert, update, delete, truncate')
           or has_any_column_privilege('authenticated', format('public.%I', tabla.nombre), 'insert, update')),
      'Cuentas, roles y barberos siguen sin escritura directa desde la API');

    -- =============================================================================
    -- B. Con sesión, por rol (50 pruebas)
    -- =============================================================================
    for prueba in
      select c.descripcion, c.sentencia, c.esperado, c.preparar, c.verificar,
        case c.usuario
          when 'admin1'        then 'a7100000-0000-4000-8000-000000000001'
          when 'admin2'        then 'a7100000-0000-4000-8000-000000000002'
          when 'encargado'     then 'a7100000-0000-4000-8000-000000000003'
          when 'cajera'        then 'a7100000-0000-4000-8000-000000000004'
          when 'barbero'       then 'a7100000-0000-4000-8000-000000000005'
          when 'sinrol'        then 'a7100000-0000-4000-8000-000000000006'
          when 'admininactivo' then 'a7100000-0000-4000-8000-000000000007'
        end::uuid as usuario_id
      from (values
      -- ---------------------------------------------------------------------------
      -- Lista de usuarios: solo administrador activo
      -- ---------------------------------------------------------------------------
      (1, 'admin1', 'Administrador lista usuarios: ve correo, estado y roles',
       $q$select 1 from public.list_users() u where u.profile_id = 'a7100000-0000-4000-8000-000000000008' and u.email = 'usuarios.objetivo@example.com' and u.is_active and u.role_codes = '{}'$q$,
       'ok', null, null),
      (2, 'admin1', 'Administrador lista usuarios: ve la ficha de barbero',
       $q$select 1 from public.list_users() u where u.profile_id = 'a7100000-0000-4000-8000-000000000005' and u.role_codes = '{barber}' and u.barber_display_name = 'Barbero (usuarios)' and u.barber_is_active$q$,
       'ok', null, null),
      (3, 'admin1', 'La lista muestra inactivo a un usuario desactivado',
       $q$select 1 from public.list_users() u where u.profile_id = 'a7100000-0000-4000-8000-000000000008' and not u.is_active$q$,
       'ok', $q$update profiles set is_active = false where id = 'a7100000-0000-4000-8000-000000000008'$q$, null),
      (4, 'admin1', 'La lista no incluye roles desactivados',
       $q$select 1 from public.list_users() u where u.profile_id = 'a7100000-0000-4000-8000-000000000004' and u.role_codes = '{}'$q$,
       'ok', $q$update profile_roles set is_active = false where profile_id = 'a7100000-0000-4000-8000-000000000004'$q$, null),
      (5, 'encargado', 'Encargado lista usuarios: rechazado',
       $q$select * from public.list_users()$q$, '42501', null, null),
      (6, 'cajera', 'Cajero lista usuarios: rechazado',
       $q$select * from public.list_users()$q$, '42501', null, null),
      (7, 'barbero', 'Barbero lista usuarios: rechazado',
       $q$select * from public.list_users()$q$, '42501', null, null),
      (8, 'sinrol', 'Usuario sin rol lista usuarios: rechazado',
       $q$select * from public.list_users()$q$, '42501', null, null),
      (9, 'admininactivo', 'Administrador con el perfil inactivo lista usuarios: rechazado',
       $q$select * from public.list_users()$q$, '42501', null, null),
      -- ---------------------------------------------------------------------------
      -- Asignar roles: solo administrador (por RPC; nunca directo en la tabla)
      -- ---------------------------------------------------------------------------
      (10, 'admin1', 'Administrador asigna cajero y barbero: crea la ficha con el nombre para la agenda',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['cashier', 'barber'], 'Objetivo Agenda')$q$,
       'ok', null,
       $q$select public.has_role('a7100000-0000-4000-8000-000000000008', 'cashier') and public.has_role('a7100000-0000-4000-8000-000000000008', 'barber')
            and exists (select 1 from barbers where profile_id = 'a7100000-0000-4000-8000-000000000008' and display_name = 'Objetivo Agenda' and is_active and commission_rate = 55)$q$),
      (11, 'admin1', 'Administrador asigna administrador y encargado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['admin', 'manager'])$q$,
       'ok', null,
       $q$select public.has_role('a7100000-0000-4000-8000-000000000008', 'admin') and public.has_role('a7100000-0000-4000-8000-000000000008', 'manager')$q$),
      (12, 'admin1', 'Asignar dos veces el mismo rol no duplica la fila',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['cashier', 'cashier'])$q$,
       'ok', $q$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'cashier'$q$,
       $q$select count(*) = 1 from profile_roles where profile_id = 'a7100000-0000-4000-8000-000000000008'$q$),
      (13, 'admin1', 'Sin nombre para la agenda, la ficha toma el nombre del usuario',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['barber'], '   ')$q$,
       'ok', null,
       $q$select exists (select 1 from barbers where profile_id = 'a7100000-0000-4000-8000-000000000008' and display_name = 'Objetivo Usuarios')$q$),
      (14, 'admin1', 'Rol desconocido: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['superusuario'])$q$,
       '22023', null, null),
      (15, 'admin1', 'Usuario que no existe: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000099', array['cashier'])$q$,
       'P0002', null, null),
      (16, 'admin1', 'Nombre para la agenda de más de 60 caracteres: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['barber'], repeat('x', 61))$q$,
       '23514', null, null),
      (17, 'encargado', 'Encargado asigna el rol administrador: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['admin'])$q$,
       '42501', null, null),
      (18, 'encargado', 'Encargado asigna el rol encargado: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['manager'])$q$,
       '42501', null, null),
      (19, 'encargado', 'Encargado asigna el rol cajero: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['cashier'])$q$,
       '42501', null, null),
      (20, 'cajera', 'Cajero asigna el rol administrador: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['admin'])$q$,
       '42501', null, null),
      (21, 'barbero', 'Barbero asigna el rol encargado: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['manager'])$q$,
       '42501', null, null),
      (22, 'sinrol', 'Usuario sin rol se asigna a sí mismo administrador: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000006', array['admin'])$q$,
       '42501', null, null),
      (23, 'admininactivo', 'Administrador con el perfil inactivo asigna administrador: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['admin'])$q$,
       '42501', null, null),
      (24, 'encargado', 'Encargado inserta directo el rol administrador: rechazado',
       $q$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'admin'$q$,
       '42501', null, null),
      (25, 'admin1', 'Administrador inserta directo en profile_roles: rechazado (solo por la función)',
       $q$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'manager'$q$,
       '42501', null, null),
      (26, 'encargado', 'Encargado borra roles: rechazado',
       $q$delete from profile_roles where profile_id = 'a7100000-0000-4000-8000-000000000002'$q$,
       '42501', null, null),
      -- ---------------------------------------------------------------------------
      -- Quitar roles: se desactivan, no se borran
      -- ---------------------------------------------------------------------------
      (27, 'admin1', 'Administrador quita el rol administrador a otro: se desactiva, la fila queda',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000002', array[]::text[])$q$,
       'ok', null,
       $q$select not public.has_role('a7100000-0000-4000-8000-000000000002', 'admin')
            and exists (select 1 from profile_roles pr join roles r on r.id = pr.role_id
                        where pr.profile_id = 'a7100000-0000-4000-8000-000000000002' and r.code = 'admin' and not pr.is_active)$q$),
      (28, 'admin1', 'Administrador se quita su propio rol de administrador: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000001', array['cashier'])$q$,
       '23514', null, null),
      (29, 'admin1', 'Quitar barbero: la ficha se desactiva, no se borra, y la cita se conserva',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000005', array[]::text[])$q$,
       'ok', null,
       $q$select exists (select 1 from barbers where id = 'a7200000-0000-4000-8000-000000000001' and not is_active)
            and exists (select 1 from profile_roles where profile_id = 'a7100000-0000-4000-8000-000000000005' and not is_active)
            and exists (select 1 from appointments where id = 'a7800000-0000-4000-8000-000000000001')$q$),
      (30, 'admin1', 'Volver a marcar barbero: reactiva la misma ficha, con el nombre nuevo y sin tocar el porcentaje',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000005', array['barber'], 'Barbero Renombrado')$q$,
       'ok',
       $q$with r as (update profile_roles set is_active = false where profile_id = 'a7100000-0000-4000-8000-000000000005' returning 1)
          update barbers set is_active = false, commission_rate = 60 where id = 'a7200000-0000-4000-8000-000000000001'$q$,
       $q$select public.has_role('a7100000-0000-4000-8000-000000000005', 'barber')
            and (select count(*) = 1 from barbers where profile_id = 'a7100000-0000-4000-8000-000000000005')
            and exists (select 1 from barbers where id = 'a7200000-0000-4000-8000-000000000001' and is_active and display_name = 'Barbero Renombrado' and commission_rate = 60)$q$),
      -- ---------------------------------------------------------------------------
      -- Desactivar y reactivar usuarios
      -- ---------------------------------------------------------------------------
      (31, 'admin1', 'Administrador se desactiva a sí mismo: rechazado',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000001', false)$q$,
       '23514', null, null),
      (32, 'admin1', 'Administrador desactiva a otro administrador: permitido y pierde el rol',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000002', false)$q$,
       'ok', null,
       $q$select not public.has_role('a7100000-0000-4000-8000-000000000002', 'admin')
            and exists (select 1 from profiles where id = 'a7100000-0000-4000-8000-000000000002' and not is_active)$q$),
      (33, 'admin1', 'Desactivar a un barbero: conserva perfil, ficha y citas; la ficha queda inactiva',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000005', false)$q$,
       'ok', null,
       $q$select not public.has_role('a7100000-0000-4000-8000-000000000005', 'barber')
            and exists (select 1 from profiles where id = 'a7100000-0000-4000-8000-000000000005' and not is_active)
            and exists (select 1 from barbers where id = 'a7200000-0000-4000-8000-000000000001' and not is_active)
            and exists (select 1 from profile_roles where profile_id = 'a7100000-0000-4000-8000-000000000005' and is_active)
            and exists (select 1 from appointments where id = 'a7800000-0000-4000-8000-000000000001')$q$),
      (34, 'admin1', 'Reactivar a un barbero: vuelve su ficha y su rol cuenta',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000005', true)$q$,
       'ok',
       $q$with p as (update profiles set is_active = false where id = 'a7100000-0000-4000-8000-000000000005' returning 1)
          update barbers set is_active = false where id = 'a7200000-0000-4000-8000-000000000001'$q$,
       $q$select public.has_role('a7100000-0000-4000-8000-000000000005', 'barber')
            and exists (select 1 from barbers where id = 'a7200000-0000-4000-8000-000000000001' and is_active)$q$),
      (35, 'admin1', 'Desactivar a un usuario que no existe: rechazado',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000099', false)$q$,
       'P0002', null, null),
      (36, 'admin1', 'Administrador desactiva directo en profiles: rechazado (solo por la función)',
       $q$update profiles set is_active = false where id = 'a7100000-0000-4000-8000-000000000008'$q$,
       '42501', null, null),
      (37, 'encargado', 'Encargado desactiva a un usuario: rechazado',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000008', false)$q$,
       '42501', null, null),
      (38, 'cajera', 'Cajero desactiva a un usuario: rechazado',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000008', false)$q$,
       '42501', null, null),
      (39, 'sinrol', 'Usuario sin rol desactiva al administrador: rechazado',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000001', false)$q$,
       '42501', null, null),
      (40, 'admininactivo', 'Administrador con el perfil inactivo se reactiva a sí mismo: rechazado',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000007', true)$q$,
       '42501', null, null),
      (41, 'barbero', 'Barbero desactivado ya no puede consultar la agenda',
       $q$select * from public.list_barber_names()$q$,
       '42501', $q$update profiles set is_active = false where id = 'a7100000-0000-4000-8000-000000000005'$q$, null),
      -- ---------------------------------------------------------------------------
      -- Reactivar y el último administrador (sin sesión: sección A)
      -- ---------------------------------------------------------------------------
      (42, 'admin1', 'Reactivar a un usuario sin rol barbero no le crea ficha de barbero',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000008', true)$q$,
       'ok', $q$update profiles set is_active = false where id = 'a7100000-0000-4000-8000-000000000008'$q$,
       $q$select exists (select 1 from profiles where id = 'a7100000-0000-4000-8000-000000000008' and is_active)
            and not exists (select 1 from barbers where profile_id = 'a7100000-0000-4000-8000-000000000008')$q$),
      (43, 'admin1', 'Desactivar a otro administrador cuando hay más de uno: permitido',
       $q$select public.set_user_active('a7100000-0000-4000-8000-000000000002', false)$q$,
       'ok', null,
       $q$select exists (
            select 1 from profile_roles pr join roles r on r.id = pr.role_id join profiles p on p.id = pr.profile_id
            where r.code = 'admin' and pr.is_active and p.is_active)$q$),
      -- ---------------------------------------------------------------------------
      -- El encargado no asigna ni quita NINGÚN rol (tampoco cajero ni barbero)
      -- ---------------------------------------------------------------------------
      (44, 'encargado', 'Encargado asigna el rol barbero: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000008', array['barber'], 'Objetivo Agenda')$q$,
       '42501', null, null),
      (45, 'encargado', 'Encargado quita el rol cajero: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000004', array[]::text[])$q$,
       '42501', null, null),
      (46, 'encargado', 'Encargado quita el rol barbero: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000005', array[]::text[])$q$,
       '42501', null, null),
      (47, 'encargado', 'Encargado se agrega a sí mismo el rol cajero: rechazado',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000003', array['manager', 'cashier'])$q$,
       '42501', null, null),
      (48, 'encargado', 'Encargado inserta directo el rol cajero: rechazado',
       $q$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'cashier'$q$,
       '42501', null, null),
      (49, 'encargado', 'Encargado reactiva directo un rol cajero: rechazado',
       $q$update profile_roles set is_active = true where profile_id = 'a7100000-0000-4000-8000-000000000004'$q$,
       '42501', $q$update profile_roles set is_active = false where profile_id = 'a7100000-0000-4000-8000-000000000004'$q$, null),
      (50, 'admin1', 'Administrador quita el rol cajero: permitido',
       $q$select public.set_user_roles('a7100000-0000-4000-8000-000000000004', array[]::text[])$q$,
       'ok', null,
       $q$select not public.has_role('a7100000-0000-4000-8000-000000000004', 'cashier')$q$)
      ) as c(n, usuario, descripcion, sentencia, esperado, preparar, verificar)
      order by c.n
    loop
      begin
        if prueba.preparar is not null then
          execute prueba.preparar;
        end if;
        perform set_config('request.jwt.claims',
          json_build_object('sub', prueba.usuario_id, 'role', 'authenticated')::text, true);
        set local role authenticated;
        begin
          execute prueba.sentencia;
          get diagnostics v_filas = row_count;
          v_resultado := case when v_filas = 0 then '0 filas' else 'ok' end;
        exception when others then
          v_resultado := sqlstate;
        end;
        reset role;
        if v_resultado = 'ok' and prueba.verificar is not null then
          execute prueba.verificar into v_ok;
          if not coalesce(v_ok, false) then
            v_resultado := 'ok, pero la verificación falló';
          end if;
        end if;
        -- Deshace lo de esta prueba (datos, rol y claims).
        raise exception using errcode = 'P0098', message = 'deshacer prueba';
      exception
        when sqlstate 'P0098' then null;
      end;
      v_res := v_res || "is"(v_resultado, prueba.esperado, prueba.descripcion);
    end loop;

    -- =========================================================================
    -- 08 · Cobro de citas y turnos de caja (84 pruebas). Datos propios: ids a8…,
    --      septiembre 2027. Los pasos se acumulan (cobros → esperado → cierre):
    --      cada throws_ok/lives_ok corre en su propio savepoint y todo se
    --      deshace al final con el resto del script.
    -- =========================================================================
    -- -----------------------------------------------------------------------------
    -- Datos de la prueba (como postgres)
    -- -----------------------------------------------------------------------------
    -- Si hay un turno abierto, se cierra (se deshace al final).
    update cash_shifts set status = 'closed', closed_at = now() where status = 'open';

    insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data) values
      ('00000000-0000-0000-0000-000000000000', 'a8100000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'cobro.dueno@example.com',   '{"full_name":"Dueño Cobro"}'),
      ('00000000-0000-0000-0000-000000000000', 'a8100000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'cobro.barbero@example.com', '{"full_name":"Barbero Cobro"}'),
      ('00000000-0000-0000-0000-000000000000', 'a8100000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'cobro.cajera1@example.com', '{"full_name":"Cajera Uno Cobro"}'),
      ('00000000-0000-0000-0000-000000000000', 'a8100000-0000-4000-8000-000000000004', 'authenticated', 'authenticated', 'cobro.cajera2@example.com', '{"full_name":"Cajera Dos Cobro"}');

    -- 0012 ya creó los perfiles; esto solo asegura el nombre.
    insert into profiles (id, full_name) values
      ('a8100000-0000-4000-8000-000000000001', 'Dueño Cobro'),
      ('a8100000-0000-4000-8000-000000000002', 'Barbero Cobro'),
      ('a8100000-0000-4000-8000-000000000003', 'Cajera Uno Cobro'),
      ('a8100000-0000-4000-8000-000000000004', 'Cajera Dos Cobro')
      on conflict (id) do update set full_name = excluded.full_name;

    -- Dueño: admin + barber (P5). Barbero: barber. Cajeras: cashier.
    insert into profile_roles (profile_id, role_id)
    select p.id::uuid, r.id
    from (values
      ('a8100000-0000-4000-8000-000000000001', 'admin'),
      ('a8100000-0000-4000-8000-000000000001', 'barber'),
      ('a8100000-0000-4000-8000-000000000002', 'barber'),
      ('a8100000-0000-4000-8000-000000000003', 'cashier'),
      ('a8100000-0000-4000-8000-000000000004', 'cashier')
    ) as p(id, code)
    join roles r on r.code = p.code;

    insert into barbers (id, profile_id, display_name, commission_rate) values
      ('a8200000-0000-4000-8000-000000000001', 'a8100000-0000-4000-8000-000000000002', 'Barbero (cobro)', 55),
      ('a8200000-0000-4000-8000-000000000002', 'a8100000-0000-4000-8000-000000000001', 'Dueño (cobro)', 100);

    insert into services (id, name, price, level, duration_minutes, section_id) values
      ('a8300000-0000-4000-8000-000000000001', 'Corte grande (prueba cobro)',  170, 'large',  40, '31000000-0000-4000-8000-000000000001'),
      ('a8300000-0000-4000-8000-000000000002', 'Corte mediano (prueba cobro)', 100, 'medium', 40, '31000000-0000-4000-8000-000000000001');

    insert into customers (id, full_name, phone, created_by) values
      ('a8400000-0000-4000-8000-000000000001', 'Cliente Cobro', '5550199801', 'a8100000-0000-4000-8000-000000000001');

    insert into daily_closings (id, business_date) values
      ('a8600000-0000-4000-8000-000000000001', '2027-09-06'),
      ('a8600000-0000-4000-8000-000000000002', '2027-09-07');

    -- Turno abierto de la cajera 1, fondo inicial $500.
    insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, status, opened_at, opening_float) values
      ('a8700000-0000-4000-8000-000000000001', 'a8600000-0000-4000-8000-000000000001',
       'a8100000-0000-4000-8000-000000000003', 'morning', 'open', '2027-09-06 08:00-07', 500);

    -- Citas del lunes 6 de septiembre de 2027 (cada una a otra hora: sin traslapes).
    --   1 terminada, barbero 55 %, corte grande   → cobro válido en efectivo
    --   2 en curso                                 → no se cobra
    --   3 cancelada                                → no se cobra
    --   4 terminada, el dueño (100 %), corte grande
    --   5 terminada, barbero, corte mediano        → propina sin comisión
    --   6 terminada, barbero, corte grande         → descuento del administrador
    --   7 terminada, barbero, corte grande         → tarjeta con cargo pagado en efectivo
    --   8 terminada, barbero, corte grande         → pago mixto
    --   9 terminada, barbero, corte mediano        → se intenta cobrar sin turno
    --  10 terminada, barbero, corte mediano        → la cajera 2 cobra en el turno de la tienda
    insert into appointments (id, customer_id, barber_id, scheduled_at, ends_at, status, started_at, finished_at,
                              cancelled_at, cancelled_by, cancellation_reason_id, created_by) values
      ('a8800000-0000-4000-8000-000000000001', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001',
       '2027-09-06 09:00-07', '2027-09-06 09:40-07', 'completed', '2027-09-06 09:00-07', '2027-09-06 09:40-07', null, null, null, 'a8100000-0000-4000-8000-000000000003'),
      ('a8800000-0000-4000-8000-000000000002', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001',
       '2027-09-06 10:00-07', '2027-09-06 10:40-07', 'in_progress', '2027-09-06 10:00-07', null, null, null, null, 'a8100000-0000-4000-8000-000000000003'),
      ('a8800000-0000-4000-8000-000000000003', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001',
       '2027-09-06 11:00-07', '2027-09-06 11:40-07', 'cancelled', null, null, '2027-09-06 08:30-07', 'a8100000-0000-4000-8000-000000000003',
       (select id from public.cancellation_reasons where is_active order by sort_order limit 1), 'a8100000-0000-4000-8000-000000000003'),
      ('a8800000-0000-4000-8000-000000000004', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000002',
       '2027-09-06 09:00-07', '2027-09-06 09:40-07', 'completed', '2027-09-06 09:00-07', '2027-09-06 09:40-07', null, null, null, 'a8100000-0000-4000-8000-000000000003'),
      ('a8800000-0000-4000-8000-000000000005', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001',
       '2027-09-06 12:00-07', '2027-09-06 12:40-07', 'completed', '2027-09-06 12:00-07', '2027-09-06 12:40-07', null, null, null, 'a8100000-0000-4000-8000-000000000003'),
      ('a8800000-0000-4000-8000-000000000006', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001',
       '2027-09-06 13:00-07', '2027-09-06 13:40-07', 'completed', '2027-09-06 13:00-07', '2027-09-06 13:40-07', null, null, null, 'a8100000-0000-4000-8000-000000000003'),
      ('a8800000-0000-4000-8000-000000000007', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001',
       '2027-09-06 14:00-07', '2027-09-06 14:40-07', 'completed', '2027-09-06 14:00-07', '2027-09-06 14:40-07', null, null, null, 'a8100000-0000-4000-8000-000000000003'),
      ('a8800000-0000-4000-8000-000000000008', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001',
       '2027-09-06 15:00-07', '2027-09-06 15:40-07', 'completed', '2027-09-06 15:00-07', '2027-09-06 15:40-07', null, null, null, 'a8100000-0000-4000-8000-000000000003'),
      ('a8800000-0000-4000-8000-000000000009', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001',
       '2027-09-06 16:00-07', '2027-09-06 16:40-07', 'completed', '2027-09-06 16:00-07', '2027-09-06 16:40-07', null, null, null, 'a8100000-0000-4000-8000-000000000003'),
      ('a8800000-0000-4000-8000-000000000010', 'a8400000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001',
       '2027-09-06 17:00-07', '2027-09-06 17:40-07', 'completed', '2027-09-06 17:00-07', '2027-09-06 17:40-07', null, null, null, 'a8100000-0000-4000-8000-000000000003');

    insert into appointment_services (appointment_id, service_id, quoted_price) values
      ('a8800000-0000-4000-8000-000000000001', 'a8300000-0000-4000-8000-000000000001', 170),
      ('a8800000-0000-4000-8000-000000000002', 'a8300000-0000-4000-8000-000000000001', 170),
      ('a8800000-0000-4000-8000-000000000003', 'a8300000-0000-4000-8000-000000000001', 170),
      ('a8800000-0000-4000-8000-000000000004', 'a8300000-0000-4000-8000-000000000001', 170),
      ('a8800000-0000-4000-8000-000000000005', 'a8300000-0000-4000-8000-000000000002', 100),
      ('a8800000-0000-4000-8000-000000000006', 'a8300000-0000-4000-8000-000000000001', 170),
      ('a8800000-0000-4000-8000-000000000007', 'a8300000-0000-4000-8000-000000000001', 170),
      ('a8800000-0000-4000-8000-000000000008', 'a8300000-0000-4000-8000-000000000001', 170),
      ('a8800000-0000-4000-8000-000000000009', 'a8300000-0000-4000-8000-000000000002', 100),
      ('a8800000-0000-4000-8000-000000000010', 'a8300000-0000-4000-8000-000000000002', 100);

    -- =============================================================================
    -- A. Estructura (13 pruebas)
    -- =============================================================================
    v_res := v_res || has_table('public', 'appointment_payments', 'Existe la tabla de cobros appointment_payments');
    v_res := v_res || has_table('public', 'appointment_discounts', 'Existe la tabla de descuentos appointment_discounts');
    v_res := v_res || has_table('public', 'cash_settings', 'Existe la tabla de configuración cash_settings');
    v_res := v_res || "is"((select card_fee from cash_settings where id), 3::numeric,
      'El cargo por tarjeta configurado es $3');
    v_res := v_res || has_column('public', 'cash_shifts', 'opening_float', 'cash_shifts tiene el fondo inicial (opening_float)');
    v_res := v_res || has_column('public', 'cash_shifts', 'expected_cash', 'cash_shifts tiene el efectivo esperado');
    v_res := v_res || has_column('public', 'cash_shifts', 'counted_cash', 'cash_shifts tiene el efectivo contado');
    v_res := v_res || has_column('public', 'cash_shifts', 'cash_difference', 'cash_shifts tiene la diferencia');
    v_res := v_res || has_column('public', 'cash_shifts', 'closed_by', 'cash_shifts tiene quién cerró');
    v_res := v_res || ok(
      (select indexdef ilike 'create unique index%(status)%where%open%'
       from pg_indexes where schemaname = 'public' and indexname = 'cash_shifts_one_open_idx'),
      'Índice único: un solo turno abierto en toda la tienda');
    v_res := v_res || ok(
      to_regclass('public.cash_shifts_one_open_per_cashier_idx') is null,
      'No hay índice de turno abierto por cajero');
    v_res := v_res || ok(public.has_role('a8100000-0000-4000-8000-000000000001', 'admin')
          and public.has_role('a8100000-0000-4000-8000-000000000001', 'barber'),
      'Datos: el dueño tiene los roles admin y barber');
    v_res := v_res || ok(not public.has_role('a8100000-0000-4000-8000-000000000003', 'admin'),
      'Datos: la cajera no es administradora');

    -- =============================================================================
    -- B. Cobros y descuentos con sesión (25 pruebas)
    -- =============================================================================

    -- B.1 Cajera 1, la que abrió el turno de la tienda.
    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000003","role":"authenticated"}', true);
    set local role authenticated;

    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000002', '[{"method":"cash"}]')$$,
      '23514', 'Solo se cobra una cita terminada.',
      'Cobrar una cita que no ha terminado (en curso): rechazado');
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000003', '[{"method":"cash"}]')$$,
      '23514', 'Una cita cancelada no se cobra.',
      'Cobrar una cita cancelada: rechazado');
    v_res := v_res || lives_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000001', '[{"method":"cash"}]')$$,
      'Cobro válido: cita terminada, cajera en turno, efectivo');
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000001', '[{"method":"cash"}]')$$,
      '23514', 'La cita ya está cobrada.',
      'Cobrar dos veces la misma cita: rechazado');
    v_res := v_res || lives_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000004', '[{"method":"cash"}]')$$,
      'Cobro de una cita del dueño');
    v_res := v_res || lives_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000005', '[{"method":"transfer","tip":30}]')$$,
      'Cobro por transferencia con propina de $30');
    v_res := v_res || lives_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000007', '[{"method":"card","card_fee_method":"cash","terminal_voucher":"000123"}]')$$,
      'Cobro con tarjeta y cargo por tarjeta pagado en efectivo');
    v_res := v_res || lives_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000008', '[{"method":"cash","amount":100,"tip":10},{"method":"card","amount":70,"terminal_voucher":"000124"}]')$$,
      'Pago mixto: $100 + $10 de propina en efectivo y $70 con tarjeta');
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"card"}]')$$,
      '23514', 'El cobro con tarjeta necesita el número de recibo de la terminal.',
      'Cobro con tarjeta sin número de recibo de la terminal: rechazado');
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"card","terminal_voucher":"   "}]')$$,
      '23514', 'El cobro con tarjeta necesita el número de recibo de la terminal.',
      'Cobro con tarjeta con recibo en blanco: rechazado');
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash","amount":99.50},{"method":"transfer","amount":70.50}]')$$,
      '23514', null,
      'Monto del servicio con centavos: rechazado (pesos enteros)');
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash","amount":100}]')$$,
      '23514', null,
      'Cobro que no suma el precio: rechazado');
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash","amount":100},{"method":"cash","amount":70}]')$$,
      '23514', 'Un pago mixto usa dos formas de pago distintas.',
      'Pago mixto con la misma forma de pago dos veces: rechazado');
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash","tip":10.50}]')$$,
      '23514', null,
      'Propina con centavos: rechazada (pesos enteros)');
    v_res := v_res || throws_ok(
      $$select public.autorizar_descuento('a8800000-0000-4000-8000-000000000006', 20, 'Cliente frecuente')$$,
      '42501', 'Solo el administrador autoriza descuentos.',
      'Descuento registrado por la cajera: rechazado');
    v_res := v_res || throws_ok(
      $$insert into public.appointment_payments (appointment_id, cash_shift_id, barber_id, method, service_amount, total_amount, commission_rate, commission_amount, charged_by)
        values ('a8800000-0000-4000-8000-000000000006', 'a8700000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001', 'cash', 170, 170, 55, 94, 'a8100000-0000-4000-8000-000000000003')$$,
      '42501', null,
      'La cajera no inserta cobros directamente (solo con cobrar_cita)');
    v_res := v_res || throws_ok(
      $$update public.cash_shifts set status = 'closed', closed_at = now() where id = 'a8700000-0000-4000-8000-000000000001'$$,
      '42501', null,
      'La cajera no cierra su turno con UPDATE directo (solo con cerrar_turno)');
    v_res := v_res || throws_ok(
      $$select public.abrir_turno('afternoon', 500.50)$$,
      '23514', null,
      'Abrir turno con fondo inicial con centavos: rechazado');
    reset role;

    -- B.2 Cajera 2: no abrió el turno, pero cobra en el turno de la tienda.
    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000004","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || lives_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000010', '[{"method":"card","terminal_voucher":"000125"}]')$$,
      'Otra cajera cobra con tarjeta en el turno abierto de la tienda');
    reset role;

    -- B.3 Barbero (sin rol de cajero ni de administrador).
    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000002","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash"}]')$$,
      '42501', null,
      'El barbero no cobra');
    v_res := v_res || throws_ok(
      $$select public.abrir_turno('afternoon', 500)$$,
      '42501', null,
      'El barbero no abre turno');
    reset role;

    -- B.4 Dueño (administrador, sin turno propio).
    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000001","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || lives_ok(
      $$select public.autorizar_descuento('a8800000-0000-4000-8000-000000000006', 20, 'Cliente frecuente')$$,
      'Descuento de $20 registrado por el administrador en sesión: permitido');
    v_res := v_res || throws_ok(
      $$select public.autorizar_descuento('a8800000-0000-4000-8000-000000000006', 10, 'Otro más')$$,
      '23505', null,
      'Un segundo descuento para la misma cita: rechazado');
    v_res := v_res || lives_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash"}]')$$,
      'El administrador cobra la cita con descuento (en el turno abierto de la barbería)');
    v_res := v_res || throws_ok(
      $$select public.autorizar_descuento('a8800000-0000-4000-8000-000000000001', 10, 'Tarde')$$,
      '23514', null,
      'Descuento de una cita ya cobrada: rechazado');
    reset role;

    -- =============================================================================
    -- C. Importes guardados (como postgres) (28 pruebas)
    -- =============================================================================
    -- Cita 1: corte grande $170, barbero al 55 % → $93.50 → $94.
    v_res := v_res || "is"((select status from appointments where id = 'a8800000-0000-4000-8000-000000000001'), 'paid',
      'La cita cobrada pasa a paid');
    v_res := v_res || "is"((select service_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000001'), 170::numeric,
      'El precio del servicio se guarda en el cobro ($170)');
    v_res := v_res || "is"((select commission_rate from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000001'), 55::numeric,
      'Barbero: comisión al 55 %');
    v_res := v_res || "is"((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000001'), 94::numeric,
      'Comisión 55 % de $170 redondeada a pesos enteros: $94');
    v_res := v_res || "is"((select charged_by from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000001'),
      'a8100000-0000-4000-8000-000000000003'::uuid,
      'El cobro guarda quién cobró');
    v_res := v_res || "is"((select status from appointments where id = 'a8800000-0000-4000-8000-000000000002'), 'in_progress',
      'La cita en curso sigue sin cobrar');

    -- Cita 4: el dueño se lleva el 100 %.
    v_res := v_res || "is"((select commission_rate from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000004'), 100::numeric,
      'Dueño: comisión al 100 %');
    v_res := v_res || "is"((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000004'), 170::numeric,
      'Comisión 100 % del dueño: $170');

    -- Cita 5: propina sin comisión.
    v_res := v_res || "is"((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000005'), 55::numeric,
      'Propina sin comisión: 55 % de $100 = $55 (no cuenta la propina)');
    v_res := v_res || "is"((select total_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000005'), 130::numeric,
      'Total con propina: $130');
    v_res := v_res || "is"((select cash_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000005'), 0::numeric,
      'La transferencia no entra al efectivo');

    -- Cita 6: descuento del administrador. La comisión sigue sobre el precio (P9).
    v_res := v_res || "is"((select discount_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000006'), 20::numeric,
      'El cobro aplica el descuento autorizado ($20)');
    v_res := v_res || "is"((select total_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000006'), 150::numeric,
      'Total con descuento: $150');
    v_res := v_res || "is"((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000006'), 94::numeric,
      'Comisión sobre el precio sin descuento (P9): $94');
    v_res := v_res || "is"((select cash_shift_id from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000006'),
      'a8700000-0000-4000-8000-000000000001'::uuid,
      'El cobro del administrador queda en el turno abierto');
    v_res := v_res || "is"((select authorized_by from appointment_discounts where appointment_id = 'a8800000-0000-4000-8000-000000000006'),
      'a8100000-0000-4000-8000-000000000001'::uuid,
      'El descuento queda a nombre del administrador que lo autorizó');

    -- Cita 7: tarjeta, cargo de $3 pagado en efectivo, sin comisión.
    v_res := v_res || "is"((select card_fee from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000007'), 3::numeric,
      'Cargo por tarjeta de $3 en el cobro con tarjeta');
    v_res := v_res || "is"((select cash_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000007'), 3::numeric,
      'El cargo por tarjeta pagado en efectivo entra al efectivo ($3)');
    v_res := v_res || "is"((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000007'), 94::numeric,
      'El cargo por tarjeta no genera comisión ($94)');

    -- Cita 8: pago mixto, dos cobros separados.
    v_res := v_res || "is"((select count(*)::integer from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000008'), 2,
      'Pago mixto: dos cobros separados');
    v_res := v_res || "is"((select sum(commission_amount) from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000008'), 94::numeric,
      'Pago mixto: la comisión total es la del precio completo ($94)');
    v_res := v_res || "is"((select card_fee_method from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000008' and method = 'card'), 'card',
      'Pago mixto: el cargo por tarjeta pagado con tarjeta no entra al efectivo');
    v_res := v_res || "is"((select terminal_voucher from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000008' and method = 'card'), '000124',
      'Pago mixto: el cobro con tarjeta guarda su número de recibo');

    -- Cita 10: la cajera 2 cobró en el turno de la tienda, aunque no lo abrió.
    v_res := v_res || "is"((select cash_shift_id from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000010'),
      'a8700000-0000-4000-8000-000000000001'::uuid,
      'El cobro de otra cajera queda en el turno abierto de la tienda');
    v_res := v_res || "is"((select charged_by from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000010'),
      'a8100000-0000-4000-8000-000000000004'::uuid,
      'El cobro queda a nombre de la cajera que cobró');
    v_res := v_res || throws_ok(
      $$insert into appointment_payments (appointment_id, cash_shift_id, barber_id, method, service_amount, total_amount, commission_rate, commission_amount, charged_by)
        values ('a8800000-0000-4000-8000-000000000009', 'a8700000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001', 'card', 100, 100, 55, 55, 'a8100000-0000-4000-8000-000000000003')$$,
      '23514', null,
      'La base exige el recibo en un cobro con tarjeta (ni como postgres se guarda sin él)');

    -- Los cobros no se editan ni se borran.
    v_res := v_res || throws_ok(
      $$update appointment_payments set tip_amount = 0 where appointment_id = 'a8800000-0000-4000-8000-000000000005'$$,
      'P0001', null, 'Un cobro no se modifica (ni como postgres)');
    v_res := v_res || throws_ok(
      $$delete from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000005'$$,
      'P0001', null, 'Un cobro no se borra (ni como postgres)');

    -- =============================================================================
    -- D. Cierre de turno (12 pruebas)
    -- =============================================================================
    -- Esperado = 500 de fondo + 170 (cita 1) + 170 (cita 4) + 0 (transferencia)
    --          + 150 (cita 6) + 3 (cargo en efectivo, cita 7) + 110 (cita 8)
    --          + 0 (cita 10, tarjeta) = 1103.
    v_res := v_res || "is"(public.calcular_efectivo_esperado('a8700000-0000-4000-8000-000000000001'), 1103::numeric,
      'Esperado = fondo inicial + cobros en efectivo + cargo por tarjeta pagado en efectivo ($1,103)');

    -- El barbero no cierra turnos.
    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000002","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || throws_ok(
      $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1103)$$,
      '42501', null,
      'El barbero no cierra el turno');
    reset role;

    -- La cajera 1 (la que abrió) intenta cerrar con $3 de faltante y sin nota.
    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000003","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || throws_ok(
      $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1100)$$,
      '23514', null,
      'Cierre con diferencia y sin nota: rechazado');
    v_res := v_res || throws_ok(
      $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1100.50, 'Con centavos')$$,
      '23514', null,
      'Efectivo contado con centavos: rechazado');
    reset role;

    -- La cajera 2 (no lo abrió) lo cierra con nota: permitido.
    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000004","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || lives_ok(
      $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1100, 'Faltan $3 del cambio')$$,
      'Otra cajera cierra el turno de la tienda, con diferencia y con nota: permitido');
    reset role;

    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000003","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || throws_ok(
      $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1103)$$,
      '23514', 'Un turno cerrado no se modifica.',
      'Cerrar otra vez un turno cerrado: rechazado');
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000009', '[{"method":"cash"}]')$$,
      '23514', 'No hay un turno de caja abierto para registrar el cobro.',
      'Sin turno abierto en la tienda, la cajera no cobra');
    reset role;

    -- El administrador tampoco cobra si no hay turno abierto.
    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000001","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || throws_ok(
      $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000009', '[{"method":"cash"}]')$$,
      '23514', 'No hay un turno de caja abierto para registrar el cobro.',
      'Sin turno abierto en la tienda, el administrador no cobra');
    reset role;

    v_res := v_res || results_eq(
      $$select status, expected_cash, counted_cash, cash_difference, closed_by
        from cash_shifts where id = 'a8700000-0000-4000-8000-000000000001'$$,
      $$values ('closed'::text, 1103::numeric(12,2), 1100::numeric(12,2), -3::numeric(12,2),
                'a8100000-0000-4000-8000-000000000004'::uuid)$$,
      'Turno cerrado: esperado $1,103, contado $1,100, diferencia −$3 y closed_by = la cajera que cerró');

    v_res := v_res || throws_ok(
      $$update cash_shifts set opening_float = 0 where id = 'a8700000-0000-4000-8000-000000000001'$$,
      '23514', 'Un turno cerrado no se modifica.',
      'Un turno cerrado no se edita (ni como postgres)');

    -- Un solo turno abierto en toda la tienda.
    insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, opening_float) values
      ('a8700000-0000-4000-8000-000000000002', 'a8600000-0000-4000-8000-000000000002',
       'a8100000-0000-4000-8000-000000000003', 'morning', 500);
    v_res := v_res || throws_ok(
      $$insert into cash_shifts (daily_closing_id, cashier_id, shift_type, opening_float)
        values ('a8600000-0000-4000-8000-000000000002', 'a8100000-0000-4000-8000-000000000004', 'afternoon', 500)$$,
      '23505', null,
      'Con el turno de la tienda abierto, otra cajera no abre un segundo turno');
    v_res := v_res || throws_ok(
      $$delete from cash_shifts where id = 'a8700000-0000-4000-8000-000000000002'$$,
      '42501', null,
      'Un turno no se borra (ni como postgres)');

    -- =============================================================================
    -- E. Resumen del turno (0020): cajero en turno o administrador (6 pruebas)
    -- =============================================================================
    -- Sin turno abierto en la tienda (se cierra el turno 2 como postgres).
    update cash_shifts set status = 'closed', closed_at = now()
    where id = 'a8700000-0000-4000-8000-000000000002';

    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000004","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || throws_ok(
      $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
      '42501', null,
      'Cajero activo SIN turno abierto pide el resumen de un turno cerrado (conoce el id): rechazado');
    reset role;

    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000001","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || lives_ok(
      $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
      'El administrador ve el resumen sin turno abierto en la tienda');
    reset role;

    -- Se abre otra vez el turno de la tienda (lo abre la cajera 1).
    insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, opening_float) values
      ('a8700000-0000-4000-8000-000000000003', 'a8600000-0000-4000-8000-000000000002',
       'a8100000-0000-4000-8000-000000000003', 'afternoon', 500);

    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000004","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || lives_ok(
      $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
      'Cajero en turno (no abrió el turno de la tienda) ve el resumen de un turno cerrado');
    v_res := v_res || "is"((select r.expected_cash from public.resumen_turno('a8700000-0000-4000-8000-000000000001') r), 1103::numeric,
      'El resumen que ve el cajero en turno trae el esperado guardado ($1,103)');
    reset role;

    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000001","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || lives_ok(
      $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
      'El administrador ve el resumen con turno abierto en la tienda');
    reset role;

    perform set_config('request.jwt.claims',
      '{"sub":"a8100000-0000-4000-8000-000000000002","role":"authenticated"}', true);
    set local role authenticated;
    v_res := v_res || throws_ok(
      $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
      '42501', null,
      'El barbero no ve el resumen del turno, aunque esté abierto el de la tienda');
    reset role;

    perform set_config('request.jwt.claims', '', true);

    v_res := v_res || array(select * from finish());

    -- Deshace TODO lo anterior (datos, rol, search_path). v_res se conserva.
    raise exception using errcode = 'P0099', message = 'deshacer datos de prueba';
  exception
    when sqlstate 'P0099' then null;
  end;

  select count(*) filter (where r ~ '^(not )?ok'),
         array_agg(r) filter (where r ~ '^not ok')
  into v_total, v_fallas
  from unnest(v_res) as r;

  if v_fallas is not null or v_total <> 993 then
    raise exception E'Pruebas: % ejecutadas de 993, % fallidas.\n%',
      v_total, coalesce(cardinality(v_fallas), 0), array_to_string(v_fallas, E'\n');
  end if;
end;
$pruebas$;

rollback;

-- Solo se llega aquí si las 993 pruebas pasaron.
select 'OK: 993 pruebas pasaron (01 RLS: 305, 02 negocio: 21, 03 permisos: 135, 04 clientes y servicios: 53, 05 agenda: 160, 06 catálogo: 157, 07 usuarios: 78, 08 cobro y turnos: 84); no se guardó ningún dato.' as resultado;
