-- =============================================================================
-- Pruebas pgTAP para pegar COMPLETAS en el SQL Editor de Supabase (rol postgres).
-- SOLO en el proyecto de prueba. No deja datos.
--
-- Contiene las mismas pruebas que supabase/tests/database/01_rls_sin_sesion.test.sql
-- (266) y 02_negocio.test.sql (21): 287 en total.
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
--   * Si las 287 pruebas pasan, la última fila dice "OK: ...".
--   * Si alguna falla, el bloque termina con un error que lista las pruebas
--     fallidas, y no se llega a la fila "OK".
-- =============================================================================
create extension if not exists pgtap with schema extensions;

begin;

do $pruebas$
declare
  -- Las 29 tablas del modelo (orden alfabético).
  v_tablas text[] := array[
      'appointment_services', 'appointments', 'audit_logs', 'barber_deductions',
      'barber_pending_balances', 'barber_settlements', 'barbers', 'cash_movements',
      'cash_shifts', 'cashier_pay_rates', 'cashier_payments', 'commissions',
      'customers', 'daily_closings', 'inventory_movements', 'products',
      'profile_roles', 'profiles', 'purchase_items', 'purchases',
      'roles', 'sale_discounts', 'sale_items', 'sale_payments',
      'sales', 'services', 'shift_handoffs', 'suppliers',
      'tips'
  ];
  v_res    text[] := '{}';  -- salida de cada prueba; sobrevive al rollback interno
  v_total  int;
  v_fallas text[];
  t        text;
begin
  -- Sub-bloque: todo lo que pase aquí se deshace al final (ver EXCEPTION).
  begin
    set local search_path = public, extensions;
    perform plan(287);

    -- =========================================================================
    -- 01 · RLS: sin sesión (anon) y con sesión sin políticas (authenticated)
    --      no se puede leer ni escribir ninguna tabla (266 pruebas)
    -- =========================================================================
    v_res := v_res || "is"(
      (select array_agg(c.relname::text order by c.relname)
       from pg_class c join pg_namespace n on n.oid = c.relnamespace
       where n.nspname = 'public' and c.relkind = 'r'),
      v_tablas,
      'public tiene exactamente las 29 tablas del modelo');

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
      v_res := v_res || throws_ok(format('insert into public.%1$I select * from public.%1$I where false', t), '42501', null,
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

    set local role authenticated;
    foreach t in array v_tablas loop
      v_res := v_res || throws_ok(format('select * from public.%I', t), '42501', null,
                                  format('authenticated no puede leer %s', t));
      v_res := v_res || throws_ok(format('insert into public.%1$I select * from public.%1$I where false', t), '42501', null,
                                  format('authenticated no puede insertar en %s', t));
      v_res := v_res || throws_ok(format('update public.%I set id = id where false', t), '42501', null,
                                  format('authenticated no puede modificar %s', t));
      v_res := v_res || throws_ok(format('delete from public.%I where false', t), '42501', null,
                                  format('authenticated no puede borrar %s', t));
    end loop;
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

    insert into services (id, name, price) values
      ('e3000000-0000-4000-8000-000000000001', 'Corte grande (test)',  170),
      ('e3000000-0000-4000-8000-000000000002', 'Corte mediano (test)', 100);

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
        values ('Otro', '5550199001', 'e1000000-0000-4000-8000-000000000002')$$,
      '23505', null, 'Teléfono de cliente duplicado: rechazado');

    v_res := v_res || throws_ok(
      $$insert into sale_payments (sale_id, method, amount)
        values ('e8000000-0000-4000-8000-000000000002', 'cash', -10)$$,
      '23514', null, 'Pago con monto negativo: rechazado');

    v_res := v_res || throws_ok(
      $$insert into services (name, price) values ('Servicio negativo (test)', -1)$$,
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

  if v_fallas is not null or v_total <> 287 then
    raise exception E'Pruebas: % ejecutadas de 287, % fallidas.\n%',
      v_total, coalesce(cardinality(v_fallas), 0), array_to_string(v_fallas, E'\n');
  end if;
end;
$pruebas$;

rollback;

-- Solo se llega aquí si las 287 pruebas pasaron.
select 'OK: 287 pruebas pasaron (01 RLS: 266, 02 negocio: 21); no se guardó ningún dato.' as resultado;
