-- =============================================================================
-- Datos de prueba de Chacho Barber Cloud (Sprint 4)
--
-- SOLO PARA ENTORNOS DE PRUEBA. Todos los datos son ficticios: nombres "Prueba",
-- correos @example.com y teléfonos inventados (555-01xx).
--
-- Idempotente: IDs fijos + ON CONFLICT DO NOTHING. Se puede correr varias veces.
-- Se ejecuta como postgres (SQL Editor o `supabase db reset`), que es dueño de
-- las tablas y no está limitado por RLS.
--
-- Requiere las migraciones 0001 a 0017.
--
-- Escenario de caja (Sprint 4; horas escritas con desfase -06, que siguen siendo
-- instantes válidos. La barbería está en America/Mazatlan, -07: las citas de la
-- sección 9 usan ese desfase):
--   * Lunes 2026-11-30: turno de mañana + tarde, entrega de turno, 5 tickets
--     (uno con descuento, uno anulado), propinas, una recarga, una compra y
--     cierre del día CUADRADO (esperado = contado = $620).
--   * Domingo 2026-12-06: turno único, 1 ticket, pago de la cajera ($300),
--     liquidación semanal de "Barbero Prueba Uno" y cierre cuadrado ($285).
--
-- Liquidación de Barbero Prueba Uno (semana 2026-11-30 a 2026-12-06):
--     comisión ticket V01 ...............  $94   (170 × 55% = 93.50 → 94)
--     comisión ticket V03 (anulado) .....  $94
--     reversión por anulación de V03 .... −$94
--     propina V01 .......................  $30
--     saldo a favor semana anterior .....  $15
--     recarga (préstamo) ................ −$50
--     total .............................  $89  → se pagan $85, quedan $4 pendientes
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Usuarios de Supabase Auth (ids fijos) y perfiles.
--
-- Se insertan directo en auth.users: funciona en el SQL Editor y en
-- `supabase db reset`, y alcanza para las llaves foráneas de profiles.
-- Los usuarios NO tienen contraseña (encrypted_password = ''), así que no
-- pueden iniciar sesión. Si en el Sprint 6 hace falta iniciar sesión con
-- ellos, conviene crearlos desde el panel de Auth o con la Admin API
-- (auth.admin.createUser) usando estos mismos ids. Las columnas *_token se
-- llenan con '' porque Supabase Auth falla al leer NULL en ellas.
-- -----------------------------------------------------------------------------
do $$
declare
  u record;
begin
  for u in
    select * from (values
      ('10000000-0000-4000-8000-000000000001'::uuid, 'dueno.prueba@example.com',          'Dueño Prueba'),
      ('10000000-0000-4000-8000-000000000002'::uuid, 'barbero1.prueba@example.com',       'Barbero Prueba Uno'),
      ('10000000-0000-4000-8000-000000000003'::uuid, 'barbero2.prueba@example.com',       'Barbero Prueba Dos'),
      ('10000000-0000-4000-8000-000000000004'::uuid, 'barbero3.prueba@example.com',       'Barbero Prueba Tres'),
      ('10000000-0000-4000-8000-000000000005'::uuid, 'barbero4.prueba@example.com',       'Barbero Prueba Cuatro'),
      ('10000000-0000-4000-8000-000000000006'::uuid, 'cajera.manana.prueba@example.com',  'Cajera Mañana Prueba'),
      ('10000000-0000-4000-8000-000000000007'::uuid, 'cajera.tarde.prueba@example.com',   'Cajera Tarde Prueba'),
      ('10000000-0000-4000-8000-000000000008'::uuid, 'cajero.domingo.prueba@example.com', 'Cajero Domingo Prueba')
    ) as t(id, email, full_name)
  loop
    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, recovery_token, email_change_token_new, email_change
    ) values (
      '00000000-0000-0000-0000-000000000000', u.id, 'authenticated', 'authenticated',
      u.email, '', now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      jsonb_build_object('full_name', u.full_name),
      now(), now(), '', '', '', ''
    )
    on conflict (id) do nothing;

    insert into public.profiles (id, full_name)
    values (u.id, u.full_name)
    on conflict do nothing;
  end loop;
end;
$$;

-- Roles: el dueño es admin y barbero (P5); una persona, varios roles.
insert into public.profile_roles (profile_id, role_id, created_by)
select p.profile_id, r.id, '10000000-0000-4000-8000-000000000001'
from (values
  ('10000000-0000-4000-8000-000000000001'::uuid, 'admin'),
  ('10000000-0000-4000-8000-000000000001'::uuid, 'barber'),
  ('10000000-0000-4000-8000-000000000002'::uuid, 'barber'),
  ('10000000-0000-4000-8000-000000000003'::uuid, 'barber'),
  ('10000000-0000-4000-8000-000000000004'::uuid, 'barber'),
  ('10000000-0000-4000-8000-000000000005'::uuid, 'barber'),
  ('10000000-0000-4000-8000-000000000006'::uuid, 'cashier'),
  ('10000000-0000-4000-8000-000000000007'::uuid, 'cashier'),
  ('10000000-0000-4000-8000-000000000008'::uuid, 'cashier')
) as p(profile_id, role_code)
join public.roles r on r.code = p.role_code
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- 2. Catálogos
-- -----------------------------------------------------------------------------
-- 5 barberos: el dueño al 100% y cuatro al 55%.
insert into public.barbers (id, profile_id, display_name, commission_rate) values
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'Dueño Prueba',          100),
  ('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002', 'Barbero Prueba Uno',     55),
  ('20000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000003', 'Barbero Prueba Dos',     55),
  ('20000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000004', 'Barbero Prueba Tres',    55),
  ('20000000-0000-4000-8000-000000000005', '10000000-0000-4000-8000-000000000005', 'Barbero Prueba Cuatro',  55)
on conflict do nothing;

-- La sección "Cortes" la crea la migración 0017, y los dos servicios reales, la
-- 0014 (0015 les pone su duración), con estos mismos ids. Regla vigente:
-- Corte grande 40 minutos y Corte mediano 20. Se repiten aquí para
-- que el seed sea autosuficiente; con las migraciones aplicadas, estos insert no
-- hacen nada. section_id y duration_minutes son obligatorios aunque la fila ya
-- exista (PostgreSQL revisa NOT NULL antes que el conflicto), y el conflicto es
-- solo por id: un "Corte grande" con otro id daría error en vez de pasar en
-- silencio.
insert into public.service_sections (id, name, sort_order) values
  ('31000000-0000-4000-8000-000000000001', 'Cortes', 1)
on conflict (id) do nothing;

insert into public.services (id, name, price, level, duration_minutes, section_id) values
  ('30000000-0000-4000-8000-000000000001', 'Corte grande',  170, 'large', 40, '31000000-0000-4000-8000-000000000001'),
  ('30000000-0000-4000-8000-000000000002', 'Corte mediano', 100, 'medium', 20, '31000000-0000-4000-8000-000000000001')
on conflict (id) do nothing;

insert into public.products (id, name, sale_price) values
  ('40000000-0000-4000-8000-000000000001', 'Cera para cabello (prueba)', 120)
on conflict do nothing;

insert into public.suppliers (id, name, phone) values
  ('41000000-0000-4000-8000-000000000001', 'Proveedor de Prueba', '5550100099')
on conflict do nothing;

-- 3 clientes con teléfonos distintos (inventados).
insert into public.customers (id, full_name, phone, created_by) values
  ('50000000-0000-4000-8000-000000000001', 'Cliente Prueba Uno',  '5550100001', '10000000-0000-4000-8000-000000000006'),
  ('50000000-0000-4000-8000-000000000002', 'Cliente Prueba Dos',  '5550100002', '10000000-0000-4000-8000-000000000006'),
  ('50000000-0000-4000-8000-000000000003', 'Cliente Prueba Tres', '5550100003', '10000000-0000-4000-8000-000000000007')
on conflict do nothing;

-- Tarifas de cajeros POR TURNO (P1): lunes a sábado $200; domingo $300.
insert into public.cashier_pay_rates (id, day_type, amount, effective_from, created_by) values
  ('42000000-0000-4000-8000-000000000001', 'monday_saturday', 200, '2026-01-01', '10000000-0000-4000-8000-000000000001'),
  ('42000000-0000-4000-8000-000000000002', 'sunday',          300, '2026-01-01', '10000000-0000-4000-8000-000000000001')
on conflict do nothing;

-- Una cita futura (no se cobra en este escenario).
insert into public.appointments (id, customer_id, barber_id, scheduled_at, ends_at, created_by) values
  ('43000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000003',
   '20000000-0000-4000-8000-000000000003', '2026-12-12 11:00-06', '2026-12-12 11:40-06', '10000000-0000-4000-8000-000000000006')
on conflict do nothing;

insert into public.appointment_services (id, appointment_id, service_id, quoted_price) values
  ('43100000-0000-4000-8000-000000000001', '43000000-0000-4000-8000-000000000001',
   '30000000-0000-4000-8000-000000000002', 100)
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- 3. Días y turnos
--
-- Cuadre del lunes (esperado = fondo inicial del primer turno
--   + pagos en efectivo de tickets pagados − salidas + entradas):
--   500 + (200 + 170 + 100) − (50 + 300) = 620
-- Cuadre del domingo: 500 + 170 − (300 + 85) = 285
-- Sobres: qué va en el de caja y en el de barberos está pendiente (P31); aquí
-- todo el efectivo va al sobre de caja. No hubo productos cobrados en efectivo.
-- -----------------------------------------------------------------------------
insert into public.daily_closings (
  id, business_date, folio, status, expected_cash_snapshot, counted_cash,
  envelope_register_amount, envelope_barbers_amount, envelope_products_amount,
  closed_at, closed_by, notes
) values
  ('60000000-0000-4000-8000-000000000001', '2026-11-30', 'PRUEBA-2026-11-30', 'closed', 620, 620,
   620, 0, 0, '2026-11-30 21:10-06', '10000000-0000-4000-8000-000000000001',
   'Día de prueba. Reparto de sobres provisional (P31).'),
  ('60000000-0000-4000-8000-000000000002', '2026-12-06', 'PRUEBA-2026-12-06', 'closed', 285, 285,
   285, 0, 0, '2026-12-06 18:10-06', '10000000-0000-4000-8000-000000000001',
   'Domingo de prueba. Reparto de sobres provisional (P31).')
on conflict do nothing;

insert into public.cash_shifts (
  id, daily_closing_id, cashier_id, shift_type, status, opened_at, opening_float, closed_at
) values
  ('70000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000001',
   '10000000-0000-4000-8000-000000000006', 'morning',   'closed', '2026-11-30 09:00-06', 500, '2026-11-30 15:00-06'),
  ('70000000-0000-4000-8000-000000000002', '60000000-0000-4000-8000-000000000001',
   '10000000-0000-4000-8000-000000000007', 'afternoon', 'closed', '2026-11-30 15:05-06', 650, '2026-11-30 21:00-06'),
  ('70000000-0000-4000-8000-000000000003', '60000000-0000-4000-8000-000000000002',
   '10000000-0000-4000-8000-000000000008', 'sunday',    'closed', '2026-12-06 10:00-06', 500, '2026-12-06 18:00-06')
on conflict do nothing;

-- Entrega de turno: mañana: 500 + 200 (V01) − 50 (recarga) = 650.
-- withdrawn_amount queda nulo: la regla de retiro sigue pendiente (P12).
insert into public.shift_handoffs (
  id, from_shift_id, to_shift_id, delivered_amount, handoff_note, delivered_at,
  verified_amount, verified_at
) values (
  '80000000-0000-4000-8000-000000000001',
  '70000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000002',
  650, 'Entrego $650 en efectivo. Sin pendientes.', '2026-11-30 15:00-06',
  650, '2026-11-30 15:05-06'
)
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- 4. Movimientos de caja (salidas)
-- -----------------------------------------------------------------------------
insert into public.cash_movements (id, cash_shift_id, movement_type, amount, description, created_by, created_at) values
  ('71000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001', 'barber_loan',       50,
   'Recarga a Barbero Prueba Uno',              '10000000-0000-4000-8000-000000000006', '2026-11-30 11:00-06'),
  ('71000000-0000-4000-8000-000000000002', '70000000-0000-4000-8000-000000000002', 'purchase',         300,
   'Compra de cera (prueba)',                   '10000000-0000-4000-8000-000000000007', '2026-11-30 16:00-06'),
  ('71000000-0000-4000-8000-000000000003', '70000000-0000-4000-8000-000000000003', 'cashier_payment',  300,
   'Pago del turno de domingo',                 '10000000-0000-4000-8000-000000000001', '2026-12-06 18:00-06'),
  ('71000000-0000-4000-8000-000000000004', '70000000-0000-4000-8000-000000000003', 'barber_settlement', 85,
   'Liquidación semanal de Barbero Prueba Uno', '10000000-0000-4000-8000-000000000001', '2026-12-06 17:30-06')
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- 5. Tickets
--   V01 mañana  corte grande (Uno)     efectivo 200 = 170 + propina 30
--   V02 mañana  corte mediano (Dos) con descuento $20 + cera $120, tarjeta 200
--   V03 mañana  corte grande (Uno)     tarjeta 170 → ANULADO con motivo
--   V04 tarde   corte grande (dueño)   efectivo 170
--   V05 tarde   corte mediano (Tres)   efectivo 100 + tarjeta 20 (propina)
--   V06 domingo corte grande (Cuatro)  efectivo 170
-- V03 se pagó con tarjeta para que la anulación no mueva efectivo: qué pasa
-- con el dinero de un ticket anulado sigue pendiente (P32).
-- -----------------------------------------------------------------------------
insert into public.sales (
  id, cash_shift_id, customer_id, status, paid_at, voided_at, voided_by, void_reason, created_by, created_at
) values
  ('90000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001',
   'paid',   '2026-11-30 10:30-06', null, null, null, '10000000-0000-4000-8000-000000000006', '2026-11-30 10:00-06'),
  ('90000000-0000-4000-8000-000000000002', '70000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000002',
   'paid',   '2026-11-30 12:00-06', null, null, null, '10000000-0000-4000-8000-000000000006', '2026-11-30 11:30-06'),
  ('90000000-0000-4000-8000-000000000003', '70000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000003',
   'voided', '2026-11-30 13:00-06', '2026-11-30 14:00-06', '10000000-0000-4000-8000-000000000001',
   'Cobro duplicado (prueba)', '10000000-0000-4000-8000-000000000006', '2026-11-30 12:30-06'),
  ('90000000-0000-4000-8000-000000000004', '70000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001',
   'paid',   '2026-11-30 17:00-06', null, null, null, '10000000-0000-4000-8000-000000000007', '2026-11-30 16:30-06'),
  ('90000000-0000-4000-8000-000000000005', '70000000-0000-4000-8000-000000000002', null,
   'paid',   '2026-11-30 19:00-06', null, null, null, '10000000-0000-4000-8000-000000000007', '2026-11-30 18:30-06'),
  ('90000000-0000-4000-8000-000000000006', '70000000-0000-4000-8000-000000000003', '50000000-0000-4000-8000-000000000002',
   'paid',   '2026-12-06 12:00-06', null, null, null, '10000000-0000-4000-8000-000000000008', '2026-12-06 11:30-06')
on conflict do nothing;

-- unit_price = precio de catálogo SIN descuento (base de la comisión).
insert into public.sale_items (id, sale_id, item_type, service_id, product_id, barber_id, quantity, unit_price) values
  ('91000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001', 'service',
   '30000000-0000-4000-8000-000000000001', null, '20000000-0000-4000-8000-000000000002', 1, 170),
  ('91000000-0000-4000-8000-000000000002', '90000000-0000-4000-8000-000000000002', 'service',
   '30000000-0000-4000-8000-000000000002', null, '20000000-0000-4000-8000-000000000003', 1, 100),
  ('91000000-0000-4000-8000-000000000003', '90000000-0000-4000-8000-000000000002', 'product',
   null, '40000000-0000-4000-8000-000000000001', null, 1, 120),
  ('91000000-0000-4000-8000-000000000004', '90000000-0000-4000-8000-000000000003', 'service',
   '30000000-0000-4000-8000-000000000001', null, '20000000-0000-4000-8000-000000000002', 1, 170),
  ('91000000-0000-4000-8000-000000000005', '90000000-0000-4000-8000-000000000004', 'service',
   '30000000-0000-4000-8000-000000000001', null, '20000000-0000-4000-8000-000000000001', 1, 170),
  ('91000000-0000-4000-8000-000000000006', '90000000-0000-4000-8000-000000000005', 'service',
   '30000000-0000-4000-8000-000000000002', null, '20000000-0000-4000-8000-000000000004', 1, 100),
  ('91000000-0000-4000-8000-000000000007', '90000000-0000-4000-8000-000000000006', 'service',
   '30000000-0000-4000-8000-000000000001', null, '20000000-0000-4000-8000-000000000005', 1, 170)
on conflict do nothing;

-- Descuento autorizado por el dueño (rol admin). No cambia la comisión.
insert into public.sale_discounts (id, sale_item_id, amount, reason, authorized_by, authorized_at, created_by) values
  ('92000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000002', 20,
   'Promoción de prueba', '10000000-0000-4000-8000-000000000001', '2026-11-30 11:55-06',
   '10000000-0000-4000-8000-000000000006')
on conflict do nothing;

-- Pagos = líneas − descuentos + propinas.
insert into public.sale_payments (id, sale_id, method, amount, terminal_voucher) values
  ('93000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001', 'cash', 200, null),
  ('93000000-0000-4000-8000-000000000002', '90000000-0000-4000-8000-000000000002', 'card', 200, 'PRUEBA-0001'),
  ('93000000-0000-4000-8000-000000000003', '90000000-0000-4000-8000-000000000003', 'card', 170, 'PRUEBA-0002'),
  ('93000000-0000-4000-8000-000000000004', '90000000-0000-4000-8000-000000000004', 'cash', 170, null),
  ('93000000-0000-4000-8000-000000000005', '90000000-0000-4000-8000-000000000005', 'cash', 100, null),
  ('93000000-0000-4000-8000-000000000006', '90000000-0000-4000-8000-000000000005', 'card',  20, 'PRUEBA-0003'),
  ('93000000-0000-4000-8000-000000000007', '90000000-0000-4000-8000-000000000006', 'cash', 170, null)
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- 6. Liquidación semanal de Barbero Prueba Uno (va antes que las filas que
--    liga). Total $89; se pagan $85 y $4 quedan como saldo pendiente.
-- -----------------------------------------------------------------------------
insert into public.barber_settlements (
  id, barber_id, period_start, period_end, paid_amount, paid_at, paid_by, cash_movement_id, notes
) values (
  '94000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002',
  '2026-11-30', '2026-12-06', 85, '2026-12-06 17:30-06', '10000000-0000-4000-8000-000000000001',
  '71000000-0000-4000-8000-000000000004', 'Total $89: se pagan $85 y $4 quedan pendientes (prueba).'
)
on conflict do nothing;

insert into public.tips (id, sale_id, barber_id, method, amount, settlement_id) values
  ('95000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001',
   '20000000-0000-4000-8000-000000000002', 'cash', 30, '94000000-0000-4000-8000-000000000001'),
  ('95000000-0000-4000-8000-000000000002', '90000000-0000-4000-8000-000000000005',
   '20000000-0000-4000-8000-000000000004', 'card', 20, null)
on conflict do nothing;

-- Comisiones: 55% (o 100% el dueño) sobre el precio SIN descuento, en pesos
-- enteros: 170 → 94, 100 → 55. Una sentencia por fila para que la reversión
-- encuentre a su comisión original.
insert into public.commissions (id, sale_item_id, entry_type, reverses_commission_id, base_amount, commission_rate, amount, earned_at, settlement_id) values
  ('96000000-0000-4000-8000-000000000001', '91000000-0000-4000-8000-000000000001', 'earned', null, 170,  55,  94,
   '2026-11-30 10:30-06', '94000000-0000-4000-8000-000000000001')
on conflict do nothing;
-- V02: corte mediano con $20 de descuento → la base sigue siendo 100 → $55.
insert into public.commissions (id, sale_item_id, entry_type, reverses_commission_id, base_amount, commission_rate, amount, earned_at, settlement_id) values
  ('96000000-0000-4000-8000-000000000002', '91000000-0000-4000-8000-000000000002', 'earned', null, 100,  55,  55,
   '2026-11-30 12:00-06', null)
on conflict do nothing;
-- V03: comisión ganada y luego revertida por la anulación (fila nueva, negativa).
insert into public.commissions (id, sale_item_id, entry_type, reverses_commission_id, base_amount, commission_rate, amount, earned_at, settlement_id) values
  ('96000000-0000-4000-8000-000000000003', '91000000-0000-4000-8000-000000000004', 'earned', null, 170,  55,  94,
   '2026-11-30 13:00-06', '94000000-0000-4000-8000-000000000001')
on conflict do nothing;
insert into public.commissions (id, sale_item_id, entry_type, reverses_commission_id, base_amount, commission_rate, amount, earned_at, settlement_id) values
  ('96000000-0000-4000-8000-000000000004', '91000000-0000-4000-8000-000000000004', 'reversal',
   '96000000-0000-4000-8000-000000000003', 170, 55, -94, '2026-11-30 14:00-06', '94000000-0000-4000-8000-000000000001')
on conflict do nothing;
-- V04: el dueño cobra el 100%.
insert into public.commissions (id, sale_item_id, entry_type, reverses_commission_id, base_amount, commission_rate, amount, earned_at, settlement_id) values
  ('96000000-0000-4000-8000-000000000005', '91000000-0000-4000-8000-000000000005', 'earned', null, 170, 100, 170,
   '2026-11-30 17:00-06', null)
on conflict do nothing;
insert into public.commissions (id, sale_item_id, entry_type, reverses_commission_id, base_amount, commission_rate, amount, earned_at, settlement_id) values
  ('96000000-0000-4000-8000-000000000006', '91000000-0000-4000-8000-000000000006', 'earned', null, 100,  55,  55,
   '2026-11-30 19:00-06', null)
on conflict do nothing;
insert into public.commissions (id, sale_item_id, entry_type, reverses_commission_id, base_amount, commission_rate, amount, earned_at, settlement_id) values
  ('96000000-0000-4000-8000-000000000007', '91000000-0000-4000-8000-000000000007', 'earned', null, 170,  55,  94,
   '2026-12-06 12:00-06', null)
on conflict do nothing;

-- Recarga = préstamo con concepto "recarga" (P13); se descuenta en la liquidación.
insert into public.barber_deductions (id, barber_id, deduction_type, amount, description, cash_movement_id, settlement_id, created_by, created_at) values
  ('97000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', 'recharge', 50,
   'Recarga (prueba)', '71000000-0000-4000-8000-000000000001', '94000000-0000-4000-8000-000000000001',
   '10000000-0000-4000-8000-000000000006', '2026-11-30 11:00-06')
on conflict do nothing;

-- Saldo a favor que viene de la semana anterior (aplicado en esta liquidación)
-- y el saldo nuevo que nace de esta liquidación ($89 − $85 = $4).
insert into public.barber_pending_balances (id, barber_id, amount, reason, origin_settlement_id, applied_settlement_id, created_by) values
  ('98000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', 15,
   'Saldo a favor de la semana anterior (prueba)', null, '94000000-0000-4000-8000-000000000001',
   '10000000-0000-4000-8000-000000000001'),
  ('98000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', 4,
   'Cambio pendiente de la liquidación (prueba)', '94000000-0000-4000-8000-000000000001', null,
   '10000000-0000-4000-8000-000000000001')
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- 7. Pago de cajeros: uno por turno, con la tarifa del tipo de turno.
--    Lunes: $200 por turno (pendientes; se pagan el sábado).
--    Domingo: $300, pagado el mismo día.
-- -----------------------------------------------------------------------------
insert into public.cashier_payments (id, cash_shift_id, pay_rate_id, amount, paid_at, paid_by, cash_movement_id) values
  ('99000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001',
   '42000000-0000-4000-8000-000000000001', 200, null, null, null),
  ('99000000-0000-4000-8000-000000000002', '70000000-0000-4000-8000-000000000002',
   '42000000-0000-4000-8000-000000000001', 200, null, null, null),
  ('99000000-0000-4000-8000-000000000003', '70000000-0000-4000-8000-000000000003',
   '42000000-0000-4000-8000-000000000002', 300, '2026-12-06 18:00-06', '10000000-0000-4000-8000-000000000001',
   '71000000-0000-4000-8000-000000000003')
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- 8. Inventario y compras. Existencia final de la cera: 3 + 5 − 1 = 7.
-- -----------------------------------------------------------------------------
insert into public.purchases (id, supplier_id, purchased_at, invoice_number, cash_movement_id, created_by) values
  ('9a000000-0000-4000-8000-000000000001', '41000000-0000-4000-8000-000000000001', '2026-11-30 16:00-06',
   'NOTA-PRUEBA-001', '71000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000007')
on conflict do nothing;

insert into public.purchase_items (id, purchase_id, product_id, quantity, unit_cost) values
  ('9b000000-0000-4000-8000-000000000001', '9a000000-0000-4000-8000-000000000001',
   '40000000-0000-4000-8000-000000000001', 5, 60)
on conflict do nothing;

insert into public.inventory_movements (id, product_id, movement_type, quantity, sale_item_id, purchase_item_id, reason, created_by, created_at) values
  ('9c000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001', 'adjustment',  3,
   null, null, 'Inventario inicial (prueba)', '10000000-0000-4000-8000-000000000001', '2026-11-30 08:30-06'),
  ('9c000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000001', 'sale',       -1,
   '91000000-0000-4000-8000-000000000003', null, null, '10000000-0000-4000-8000-000000000006', '2026-11-30 12:00-06'),
  ('9c000000-0000-4000-8000-000000000003', '40000000-0000-4000-8000-000000000001', 'purchase',    5,
   null, '9b000000-0000-4000-8000-000000000001', null, '10000000-0000-4000-8000-000000000007', '2026-11-30 16:00-06')
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- 9. Agenda (Sprint 8). Citas ficticias; horas de America/Mazatlan (-07).
--
--   Sábado 2026-12-12 (pasado)
--     A02 Uno     17:00  empezó tarde (17:20) y terminó a las 18:00
--     A03 Tres    12:05  walk-in sin cliente, terminado antes (12:35)
--     A04 Cuatro  19:30  empezó a las 20:10: fuera de horario por hora real
--   Lunes 2026-12-14
--     A05 Dueño   09:00   A06 Uno 10:00   A07 Uno 10:40 (seguidas)
--     A08 Dos     10:00  cancelada con motivo; A09 ocupa ese mismo lugar
--     A10 Tres    20:30  fuera de horario   A11 Cuatro 13:15, dos servicios
--   Domingo 2026-12-20
--     A12 Dueño   11:00
--
-- "on conflict do nothing" también cubre la restricción de traslape: si en el
-- proyecto ya hay otra cita en ese lugar, la ficticia simplemente no se carga (y
-- por eso sus servicios se insertan solo si la cita existe).
-- -----------------------------------------------------------------------------
insert into public.appointments (
  id, customer_id, barber_id, scheduled_at, ends_at, status, is_walk_in, started_at, finished_at, notes, created_by
) values
  ('43000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002',
   '2026-12-12 17:00-07', '2026-12-12 17:40-07', 'completed', false, '2026-12-12 17:20-07', '2026-12-12 18:00-07',
   'Empezó tarde (prueba)', '10000000-0000-4000-8000-000000000007'),
  ('43000000-0000-4000-8000-000000000003', null, '20000000-0000-4000-8000-000000000004',
   '2026-12-12 12:05-07', '2026-12-12 12:35-07', 'completed', true, '2026-12-12 12:05-07', '2026-12-12 12:35-07',
   null, '10000000-0000-4000-8000-000000000006'),
  ('43000000-0000-4000-8000-000000000004', '50000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000005',
   '2026-12-12 19:30-07', '2026-12-12 20:10-07', 'completed', false, '2026-12-12 20:10-07', '2026-12-12 20:50-07',
   'Fuera de horario por hora real (prueba)', '10000000-0000-4000-8000-000000000007'),
  ('43000000-0000-4000-8000-000000000005', '50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
   '2026-12-14 09:00-07', '2026-12-14 09:40-07', 'scheduled', false, null, null, null, '10000000-0000-4000-8000-000000000006'),
  ('43000000-0000-4000-8000-000000000006', '50000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
   '2026-12-14 10:00-07', '2026-12-14 10:40-07', 'scheduled', false, null, null, null, '10000000-0000-4000-8000-000000000002'),
  ('43000000-0000-4000-8000-000000000007', '50000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000002',
   '2026-12-14 10:40-07', '2026-12-14 11:20-07', 'scheduled', false, null, null, null, '10000000-0000-4000-8000-000000000006'),
  ('43000000-0000-4000-8000-000000000009', '50000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000003',
   '2026-12-14 10:00-07', '2026-12-14 10:40-07', 'scheduled', false, null, null, null, '10000000-0000-4000-8000-000000000006'),
  ('43000000-0000-4000-8000-000000000010', '50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000004',
   '2026-12-14 20:30-07', '2026-12-14 21:10-07', 'scheduled', false, null, null, null, '10000000-0000-4000-8000-000000000007'),
  ('43000000-0000-4000-8000-000000000011', '50000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000005',
   '2026-12-14 13:15-07', '2026-12-14 14:35-07', 'scheduled', false, null, null, null, '10000000-0000-4000-8000-000000000006'),
  ('43000000-0000-4000-8000-000000000012', '50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
   '2026-12-20 11:00-07', '2026-12-20 11:40-07', 'scheduled', false, null, null, null, '10000000-0000-4000-8000-000000000008')
on conflict do nothing;

insert into public.appointments (
  id, customer_id, barber_id, scheduled_at, ends_at, status, cancelled_at, cancelled_by, cancellation_reason_id,
  cancellation_note, created_by
) values
  ('43000000-0000-4000-8000-000000000008', '50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003',
   '2026-12-14 10:00-07', '2026-12-14 10:40-07', 'cancelled', '2026-12-12 18:30-07',
   '10000000-0000-4000-8000-000000000007', '32000000-0000-4000-8000-000000000003', 'Avisó que no podrá venir (prueba)',
   '10000000-0000-4000-8000-000000000006')
on conflict do nothing;

insert into public.appointment_services (id, appointment_id, service_id, quoted_price)
select v.id::uuid, a.id, s.id, s.price
from (values
  ('43100000-0000-4000-8000-000000000002', '43000000-0000-4000-8000-000000000002', 'large'),
  ('43100000-0000-4000-8000-000000000003', '43000000-0000-4000-8000-000000000003', 'medium'),
  ('43100000-0000-4000-8000-000000000004', '43000000-0000-4000-8000-000000000004', 'large'),
  ('43100000-0000-4000-8000-000000000005', '43000000-0000-4000-8000-000000000005', 'large'),
  ('43100000-0000-4000-8000-000000000006', '43000000-0000-4000-8000-000000000006', 'medium'),
  ('43100000-0000-4000-8000-000000000007', '43000000-0000-4000-8000-000000000007', 'large'),
  ('43100000-0000-4000-8000-000000000008', '43000000-0000-4000-8000-000000000008', 'large'),
  ('43100000-0000-4000-8000-000000000009', '43000000-0000-4000-8000-000000000009', 'medium'),
  ('43100000-0000-4000-8000-000000000010', '43000000-0000-4000-8000-000000000010', 'large'),
  ('43100000-0000-4000-8000-000000000011', '43000000-0000-4000-8000-000000000011', 'large'),
  ('43100000-0000-4000-8000-000000000012', '43000000-0000-4000-8000-000000000011', 'medium'),
  ('43100000-0000-4000-8000-000000000013', '43000000-0000-4000-8000-000000000012', 'medium')
) as v(id, appointment_id, level)
join public.appointments a on a.id = v.appointment_id::uuid
join public.services s on s.id = case v.level
  when 'large' then '30000000-0000-4000-8000-000000000001'::uuid
  else '30000000-0000-4000-8000-000000000002'::uuid
end
on conflict do nothing;
