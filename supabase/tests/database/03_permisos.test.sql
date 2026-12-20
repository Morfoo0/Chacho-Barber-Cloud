-- =============================================================================
-- Prueba: permisos por rol (migración 0013, Sprint 6).
--
-- Cada prueba se ejecuta como un usuario REAL de la API: SET LOCAL ROLE
-- authenticated + request.jwt.claims con su id (así lo hace PostgREST), nunca
-- como postgres. Cada prueba corre dentro de su propia subtransacción que
-- SIEMPRE se deshace (equivale a BEGIN ... ROLLBACK por prueba): ninguna ve lo
-- que hizo otra. Además, todo el archivo va dentro de BEGIN ... ROLLBACK.
--
-- Resultado de cada intento:
--   'ok'       → se hizo y afectó al menos una fila (y pasó la verificación)
--   '0 filas'  → RLS ocultó las filas: no se modificó nada (rechazado en silencio)
--   '42501'    → permiso denegado (sin privilegio, política o trigger)
--   '23505'    → valor duplicado (p. ej. un segundo turno abierto)
--
-- Datos propios (ids f…, abril de 2027, correos @example.com); no depende de
-- seed.sql. Ejecutar con:  supabase test db
-- En el SQL Editor: supabase/scripts/sql_editor_pruebas.sql (mismas pruebas).
--
-- "Cajero en turno" (desde 0019): cualquier cajero activo mientras el turno de
-- la tienda está abierto, lo haya abierto él u otro. Las pruebas de "cajero sin
-- turno" cierran antes el turno de la tienda (en su preparar).
-- =============================================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(135);

-- -----------------------------------------------------------------------------
-- Datos de la prueba (como postgres)
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- probar(): ejecuta una sentencia como un usuario de la API y la deshace.
--   p_preparar  (opcional) SQL que se corre ANTES como postgres.
--   p_verificar (opcional) consulta booleana que se corre DESPUÉS como
--               postgres, para comprobar qué quedó guardado.
-- Vive en pg_temp: desaparece al terminar la sesión.
-- -----------------------------------------------------------------------------
create function pg_temp.probar(
  p_descripcion text, p_usuario uuid, p_sentencia text, p_esperado text,
  p_preparar text, p_verificar text
) returns text
language plpgsql
as $$
declare
  v_resultado text;
  v_filas     bigint;
  v_ok        boolean;
begin
  begin
    if p_preparar is not null then
      execute p_preparar;
    end if;

    perform set_config('request.jwt.claims',
      json_build_object('sub', p_usuario, 'role', 'authenticated')::text, true);
    set local role authenticated;

    begin
      execute p_sentencia;
      get diagnostics v_filas = row_count;
      v_resultado := case when v_filas = 0 then '0 filas' else 'ok' end;
    exception when others then
      v_resultado := sqlstate;
    end;

    reset role;
    if v_resultado = 'ok' and p_verificar is not null then
      execute p_verificar into v_ok;
      if not coalesce(v_ok, false) then
        v_resultado := 'ok, pero la verificación falló';
      end if;
    end if;

    -- Deshace todo lo de esta prueba (datos, rol y claims).
    raise exception using errcode = 'P0098', message = 'deshacer prueba';
  exception
    when sqlstate 'P0098' then null;
  end;

  return "is"(v_resultado, p_esperado, p_descripcion);
end;
$$;

-- @pruebas-inicio 03_permisos
-- Una fila por prueba (secciones A a F escritas a mano + sección G generada),
-- ordenadas por número: se ejecutan en ese orden.
select pg_temp.probar(
  c.descripcion,
  case c.usuario
    when 'dueno'    then 'f1000000-0000-4000-8000-000000000001'
    when 'barbero1' then 'f1000000-0000-4000-8000-000000000002'
    when 'barbero2' then 'f1000000-0000-4000-8000-000000000003'
    when 'cajera1'  then 'f1000000-0000-4000-8000-000000000004'
    when 'cajera2'  then 'f1000000-0000-4000-8000-000000000005'
    when 'sinrol'   then 'f1000000-0000-4000-8000-000000000006'
  end::uuid,
  c.sentencia, c.esperado, c.preparar, c.verificar)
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
) as t(n, usuario, descripcion, sentencia, esperado, preparar, verificar)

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
) as c;
-- @pruebas-fin 03_permisos

select * from finish();
rollback;
