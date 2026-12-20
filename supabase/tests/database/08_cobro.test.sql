-- =============================================================================
-- Prueba: cobro de citas y turnos de caja (migraciones 0019 y 0020).
--
--   A. Estructura (como postgres).
--   B. Cobros y descuentos con sesión, como usuarios REALES de la API
--      (SET LOCAL ROLE authenticated + request.jwt.claims, como PostgREST).
--      Los pasos se acumulan (cobros → esperado → cierre), así que aquí no se
--      deshace cada prueba: throws_ok/lives_ok corren en su propio savepoint y
--      todo el archivo termina en ROLLBACK.
--   C. Comprobación de importes guardados (como postgres).
--   D. Cierre de turno (cualquier cajero o el administrador), turno cerrado,
--      cobro sin turno abierto y un solo turno abierto en la tienda.
--   E. resumen_turno (0020): solo el cajero en turno o el administrador.
--
-- Datos propios (ids a8…, septiembre de 2027, correos @example.com, teléfono
-- 555-0199801). No depende de seed.sql. Todo se deshace con ROLLBACK.
-- Usa public.has_role calificado y las tablas de 0005/0019:
--   cash_shifts (opening_float, expected_cash, counted_cash, cash_difference,
--   closed_by, closing_notes), appointment_payments, appointment_discounts y
--   cash_settings.
-- Ejecutar con:  supabase test db   (solo en local; no contra el proyecto remoto)
-- =============================================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(84);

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

-- @cuerpo-inicio 08_cobro
-- =============================================================================
-- A. Estructura (13 pruebas)
-- =============================================================================
select has_table('public', 'appointment_payments', 'Existe la tabla de cobros appointment_payments');
select has_table('public', 'appointment_discounts', 'Existe la tabla de descuentos appointment_discounts');
select has_table('public', 'cash_settings', 'Existe la tabla de configuración cash_settings');
select is((select card_fee from cash_settings where id), 3::numeric,
  'El cargo por tarjeta configurado es $3');
select has_column('public', 'cash_shifts', 'opening_float', 'cash_shifts tiene el fondo inicial (opening_float)');
select has_column('public', 'cash_shifts', 'expected_cash', 'cash_shifts tiene el efectivo esperado');
select has_column('public', 'cash_shifts', 'counted_cash', 'cash_shifts tiene el efectivo contado');
select has_column('public', 'cash_shifts', 'cash_difference', 'cash_shifts tiene la diferencia');
select has_column('public', 'cash_shifts', 'closed_by', 'cash_shifts tiene quién cerró');
select ok(
  (select indexdef ilike 'create unique index%(status)%where%open%'
   from pg_indexes where schemaname = 'public' and indexname = 'cash_shifts_one_open_idx'),
  'Índice único: un solo turno abierto en toda la tienda');
select ok(
  to_regclass('public.cash_shifts_one_open_per_cashier_idx') is null,
  'No hay índice de turno abierto por cajero');
select ok(public.has_role('a8100000-0000-4000-8000-000000000001', 'admin')
      and public.has_role('a8100000-0000-4000-8000-000000000001', 'barber'),
  'Datos: el dueño tiene los roles admin y barber');
select ok(not public.has_role('a8100000-0000-4000-8000-000000000003', 'admin'),
  'Datos: la cajera no es administradora');

-- =============================================================================
-- B. Cobros y descuentos con sesión (25 pruebas)
-- =============================================================================

-- B.1 Cajera 1, la que abrió el turno de la tienda.
select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000003","role":"authenticated"}', true);
set local role authenticated;

select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000002', '[{"method":"cash"}]')$$,
  '23514', 'Solo se cobra una cita terminada.',
  'Cobrar una cita que no ha terminado (en curso): rechazado');
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000003', '[{"method":"cash"}]')$$,
  '23514', 'Una cita cancelada no se cobra.',
  'Cobrar una cita cancelada: rechazado');
select lives_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000001', '[{"method":"cash"}]')$$,
  'Cobro válido: cita terminada, cajera en turno, efectivo');
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000001', '[{"method":"cash"}]')$$,
  '23514', 'La cita ya está cobrada.',
  'Cobrar dos veces la misma cita: rechazado');
select lives_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000004', '[{"method":"cash"}]')$$,
  'Cobro de una cita del dueño');
select lives_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000005', '[{"method":"transfer","tip":30}]')$$,
  'Cobro por transferencia con propina de $30');
select lives_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000007', '[{"method":"card","card_fee_method":"cash","terminal_voucher":"000123"}]')$$,
  'Cobro con tarjeta y cargo por tarjeta pagado en efectivo');
select lives_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000008', '[{"method":"cash","amount":100,"tip":10},{"method":"card","amount":70,"terminal_voucher":"000124"}]')$$,
  'Pago mixto: $100 + $10 de propina en efectivo y $70 con tarjeta');
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"card"}]')$$,
  '23514', 'El cobro con tarjeta necesita el número de recibo de la terminal.',
  'Cobro con tarjeta sin número de recibo de la terminal: rechazado');
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"card","terminal_voucher":"   "}]')$$,
  '23514', 'El cobro con tarjeta necesita el número de recibo de la terminal.',
  'Cobro con tarjeta con recibo en blanco: rechazado');
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash","amount":99.50},{"method":"transfer","amount":70.50}]')$$,
  '23514', null,
  'Monto del servicio con centavos: rechazado (pesos enteros)');
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash","amount":100}]')$$,
  '23514', null,
  'Cobro que no suma el precio: rechazado');
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash","amount":100},{"method":"cash","amount":70}]')$$,
  '23514', 'Un pago mixto usa dos formas de pago distintas.',
  'Pago mixto con la misma forma de pago dos veces: rechazado');
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash","tip":10.50}]')$$,
  '23514', null,
  'Propina con centavos: rechazada (pesos enteros)');
select throws_ok(
  $$select public.autorizar_descuento('a8800000-0000-4000-8000-000000000006', 20, 'Cliente frecuente')$$,
  '42501', 'Solo el administrador autoriza descuentos.',
  'Descuento registrado por la cajera: rechazado');
select throws_ok(
  $$insert into public.appointment_payments (appointment_id, cash_shift_id, barber_id, method, service_amount, total_amount, commission_rate, commission_amount, charged_by)
    values ('a8800000-0000-4000-8000-000000000006', 'a8700000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001', 'cash', 170, 170, 55, 94, 'a8100000-0000-4000-8000-000000000003')$$,
  '42501', null,
  'La cajera no inserta cobros directamente (solo con cobrar_cita)');
select throws_ok(
  $$update public.cash_shifts set status = 'closed', closed_at = now() where id = 'a8700000-0000-4000-8000-000000000001'$$,
  '42501', null,
  'La cajera no cierra su turno con UPDATE directo (solo con cerrar_turno)');
select throws_ok(
  $$select public.abrir_turno('afternoon', 500.50)$$,
  '23514', null,
  'Abrir turno con fondo inicial con centavos: rechazado');
reset role;

-- B.2 Cajera 2: no abrió el turno, pero cobra en el turno de la tienda.
select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000004","role":"authenticated"}', true);
set local role authenticated;
select lives_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000010', '[{"method":"card","terminal_voucher":"000125"}]')$$,
  'Otra cajera cobra con tarjeta en el turno abierto de la tienda');
reset role;

-- B.3 Barbero (sin rol de cajero ni de administrador).
select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000002","role":"authenticated"}', true);
set local role authenticated;
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash"}]')$$,
  '42501', null,
  'El barbero no cobra');
select throws_ok(
  $$select public.abrir_turno('afternoon', 500)$$,
  '42501', null,
  'El barbero no abre turno');
reset role;

-- B.4 Dueño (administrador, sin turno propio).
select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select lives_ok(
  $$select public.autorizar_descuento('a8800000-0000-4000-8000-000000000006', 20, 'Cliente frecuente')$$,
  'Descuento de $20 registrado por el administrador en sesión: permitido');
select throws_ok(
  $$select public.autorizar_descuento('a8800000-0000-4000-8000-000000000006', 10, 'Otro más')$$,
  '23505', null,
  'Un segundo descuento para la misma cita: rechazado');
select lives_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000006', '[{"method":"cash"}]')$$,
  'El administrador cobra la cita con descuento (en el turno abierto de la barbería)');
select throws_ok(
  $$select public.autorizar_descuento('a8800000-0000-4000-8000-000000000001', 10, 'Tarde')$$,
  '23514', null,
  'Descuento de una cita ya cobrada: rechazado');
reset role;

-- =============================================================================
-- C. Importes guardados (como postgres) (28 pruebas)
-- =============================================================================
-- Cita 1: corte grande $170, barbero al 55 % → $93.50 → $94.
select is((select status from appointments where id = 'a8800000-0000-4000-8000-000000000001'), 'paid',
  'La cita cobrada pasa a paid');
select is((select service_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000001'), 170::numeric,
  'El precio del servicio se guarda en el cobro ($170)');
select is((select commission_rate from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000001'), 55::numeric,
  'Barbero: comisión al 55 %');
select is((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000001'), 94::numeric,
  'Comisión 55 % de $170 redondeada a pesos enteros: $94');
select is((select charged_by from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000001'),
  'a8100000-0000-4000-8000-000000000003'::uuid,
  'El cobro guarda quién cobró');
select is((select status from appointments where id = 'a8800000-0000-4000-8000-000000000002'), 'in_progress',
  'La cita en curso sigue sin cobrar');

-- Cita 4: el dueño se lleva el 100 %.
select is((select commission_rate from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000004'), 100::numeric,
  'Dueño: comisión al 100 %');
select is((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000004'), 170::numeric,
  'Comisión 100 % del dueño: $170');

-- Cita 5: propina sin comisión.
select is((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000005'), 55::numeric,
  'Propina sin comisión: 55 % de $100 = $55 (no cuenta la propina)');
select is((select total_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000005'), 130::numeric,
  'Total con propina: $130');
select is((select cash_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000005'), 0::numeric,
  'La transferencia no entra al efectivo');

-- Cita 6: descuento del administrador. La comisión sigue sobre el precio (P9).
select is((select discount_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000006'), 20::numeric,
  'El cobro aplica el descuento autorizado ($20)');
select is((select total_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000006'), 150::numeric,
  'Total con descuento: $150');
select is((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000006'), 94::numeric,
  'Comisión sobre el precio sin descuento (P9): $94');
select is((select cash_shift_id from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000006'),
  'a8700000-0000-4000-8000-000000000001'::uuid,
  'El cobro del administrador queda en el turno abierto');
select is((select authorized_by from appointment_discounts where appointment_id = 'a8800000-0000-4000-8000-000000000006'),
  'a8100000-0000-4000-8000-000000000001'::uuid,
  'El descuento queda a nombre del administrador que lo autorizó');

-- Cita 7: tarjeta, cargo de $3 pagado en efectivo, sin comisión.
select is((select card_fee from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000007'), 3::numeric,
  'Cargo por tarjeta de $3 en el cobro con tarjeta');
select is((select cash_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000007'), 3::numeric,
  'El cargo por tarjeta pagado en efectivo entra al efectivo ($3)');
select is((select commission_amount from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000007'), 94::numeric,
  'El cargo por tarjeta no genera comisión ($94)');

-- Cita 8: pago mixto, dos cobros separados.
select is((select count(*)::integer from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000008'), 2,
  'Pago mixto: dos cobros separados');
select is((select sum(commission_amount) from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000008'), 94::numeric,
  'Pago mixto: la comisión total es la del precio completo ($94)');
select is((select card_fee_method from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000008' and method = 'card'), 'card',
  'Pago mixto: el cargo por tarjeta pagado con tarjeta no entra al efectivo');
select is((select terminal_voucher from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000008' and method = 'card'), '000124',
  'Pago mixto: el cobro con tarjeta guarda su número de recibo');

-- Cita 10: la cajera 2 cobró en el turno de la tienda, aunque no lo abrió.
select is((select cash_shift_id from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000010'),
  'a8700000-0000-4000-8000-000000000001'::uuid,
  'El cobro de otra cajera queda en el turno abierto de la tienda');
select is((select charged_by from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000010'),
  'a8100000-0000-4000-8000-000000000004'::uuid,
  'El cobro queda a nombre de la cajera que cobró');
select throws_ok(
  $$insert into appointment_payments (appointment_id, cash_shift_id, barber_id, method, service_amount, total_amount, commission_rate, commission_amount, charged_by)
    values ('a8800000-0000-4000-8000-000000000009', 'a8700000-0000-4000-8000-000000000001', 'a8200000-0000-4000-8000-000000000001', 'card', 100, 100, 55, 55, 'a8100000-0000-4000-8000-000000000003')$$,
  '23514', null,
  'La base exige el recibo en un cobro con tarjeta (ni como postgres se guarda sin él)');

-- Los cobros no se editan ni se borran.
select throws_ok(
  $$update appointment_payments set tip_amount = 0 where appointment_id = 'a8800000-0000-4000-8000-000000000005'$$,
  'P0001', null, 'Un cobro no se modifica (ni como postgres)');
select throws_ok(
  $$delete from appointment_payments where appointment_id = 'a8800000-0000-4000-8000-000000000005'$$,
  'P0001', null, 'Un cobro no se borra (ni como postgres)');

-- =============================================================================
-- D. Cierre de turno (12 pruebas)
-- =============================================================================
-- Esperado = 500 de fondo + 170 (cita 1) + 170 (cita 4) + 0 (transferencia)
--          + 150 (cita 6) + 3 (cargo en efectivo, cita 7) + 110 (cita 8)
--          + 0 (cita 10, tarjeta) = 1103.
select is(public.calcular_efectivo_esperado('a8700000-0000-4000-8000-000000000001'), 1103::numeric,
  'Esperado = fondo inicial + cobros en efectivo + cargo por tarjeta pagado en efectivo ($1,103)');

-- El barbero no cierra turnos.
select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000002","role":"authenticated"}', true);
set local role authenticated;
select throws_ok(
  $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1103)$$,
  '42501', null,
  'El barbero no cierra el turno');
reset role;

-- La cajera 1 (la que abrió) intenta cerrar con $3 de faltante y sin nota.
select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000003","role":"authenticated"}', true);
set local role authenticated;
select throws_ok(
  $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1100)$$,
  '23514', null,
  'Cierre con diferencia y sin nota: rechazado');
select throws_ok(
  $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1100.50, 'Con centavos')$$,
  '23514', null,
  'Efectivo contado con centavos: rechazado');
reset role;

-- La cajera 2 (no lo abrió) lo cierra con nota: permitido.
select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000004","role":"authenticated"}', true);
set local role authenticated;
select lives_ok(
  $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1100, 'Faltan $3 del cambio')$$,
  'Otra cajera cierra el turno de la tienda, con diferencia y con nota: permitido');
reset role;

select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000003","role":"authenticated"}', true);
set local role authenticated;
select throws_ok(
  $$select * from public.cerrar_turno('a8700000-0000-4000-8000-000000000001', 1103)$$,
  '23514', 'Un turno cerrado no se modifica.',
  'Cerrar otra vez un turno cerrado: rechazado');
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000009', '[{"method":"cash"}]')$$,
  '23514', 'No hay un turno de caja abierto para registrar el cobro.',
  'Sin turno abierto en la tienda, la cajera no cobra');
reset role;

-- El administrador tampoco cobra si no hay turno abierto.
select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select throws_ok(
  $$select public.cobrar_cita('a8800000-0000-4000-8000-000000000009', '[{"method":"cash"}]')$$,
  '23514', 'No hay un turno de caja abierto para registrar el cobro.',
  'Sin turno abierto en la tienda, el administrador no cobra');
reset role;

select results_eq(
  $$select status, expected_cash, counted_cash, cash_difference, closed_by
    from cash_shifts where id = 'a8700000-0000-4000-8000-000000000001'$$,
  $$values ('closed'::text, 1103::numeric(12,2), 1100::numeric(12,2), -3::numeric(12,2),
            'a8100000-0000-4000-8000-000000000004'::uuid)$$,
  'Turno cerrado: esperado $1,103, contado $1,100, diferencia −$3 y closed_by = la cajera que cerró');

select throws_ok(
  $$update cash_shifts set opening_float = 0 where id = 'a8700000-0000-4000-8000-000000000001'$$,
  '23514', 'Un turno cerrado no se modifica.',
  'Un turno cerrado no se edita (ni como postgres)');

-- Un solo turno abierto en toda la tienda.
insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, opening_float) values
  ('a8700000-0000-4000-8000-000000000002', 'a8600000-0000-4000-8000-000000000002',
   'a8100000-0000-4000-8000-000000000003', 'morning', 500);
select throws_ok(
  $$insert into cash_shifts (daily_closing_id, cashier_id, shift_type, opening_float)
    values ('a8600000-0000-4000-8000-000000000002', 'a8100000-0000-4000-8000-000000000004', 'afternoon', 500)$$,
  '23505', null,
  'Con el turno de la tienda abierto, otra cajera no abre un segundo turno');
select throws_ok(
  $$delete from cash_shifts where id = 'a8700000-0000-4000-8000-000000000002'$$,
  '42501', null,
  'Un turno no se borra (ni como postgres)');
-- =============================================================================
-- E. Resumen del turno (0020): cajero en turno o administrador (6 pruebas)
-- =============================================================================
-- Sin turno abierto en la tienda (se cierra el turno 2 como postgres).
update cash_shifts set status = 'closed', closed_at = now()
where id = 'a8700000-0000-4000-8000-000000000002';

select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000004","role":"authenticated"}', true);
set local role authenticated;
select throws_ok(
  $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
  '42501', null,
  'Cajero activo SIN turno abierto pide el resumen de un turno cerrado (conoce el id): rechazado');
reset role;

select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select lives_ok(
  $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
  'El administrador ve el resumen sin turno abierto en la tienda');
reset role;

-- Se abre otra vez el turno de la tienda (lo abre la cajera 1).
insert into cash_shifts (id, daily_closing_id, cashier_id, shift_type, opening_float) values
  ('a8700000-0000-4000-8000-000000000003', 'a8600000-0000-4000-8000-000000000002',
   'a8100000-0000-4000-8000-000000000003', 'afternoon', 500);

select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000004","role":"authenticated"}', true);
set local role authenticated;
select lives_ok(
  $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
  'Cajero en turno (no abrió el turno de la tienda) ve el resumen de un turno cerrado');
select is((select r.expected_cash from public.resumen_turno('a8700000-0000-4000-8000-000000000001') r), 1103::numeric,
  'El resumen que ve el cajero en turno trae el esperado guardado ($1,103)');
reset role;

select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select lives_ok(
  $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
  'El administrador ve el resumen con turno abierto en la tienda');
reset role;

select set_config('request.jwt.claims',
  '{"sub":"a8100000-0000-4000-8000-000000000002","role":"authenticated"}', true);
set local role authenticated;
select throws_ok(
  $$select * from public.resumen_turno('a8700000-0000-4000-8000-000000000001')$$,
  '42501', null,
  'El barbero no ve el resumen del turno, aunque esté abierto el de la tienda');
reset role;
-- @cuerpo-fin 08_cobro

select * from finish();
rollback;
