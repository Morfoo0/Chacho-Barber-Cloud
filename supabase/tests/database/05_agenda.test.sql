-- =============================================================================
-- Prueba: agenda (migración 0015, Sprint 8) y cancelaciones (0017).
--
--   A. Restricciones, traslapes y estados (como postgres).
--   B. Fuera de horario según la hora de inicio, en America/Mazatlan.
--   C. Privilegios de las cuatro funciones llamables por RPC.
--   D. Sin sesión (anon): ningún acceso.
--   E. Con sesión, como usuarios REALES de la API (SET LOCAL ROLE
--      authenticated + request.jwt.claims, como PostgREST), cada prueba en su
--      propia subtransacción que SIEMPRE se deshace (como en 03 y 04).
--
-- Resultado de cada intento en E:
--   'ok'       → se hizo y afectó al menos una fila (y pasó la verificación)
--   '0 filas'  → RLS ocultó las filas: no se leyó ni se modificó nada
--   '42501'    → permiso denegado (sin privilegio, política, trigger o función)
--   '23P01'    → traslape con otra cita del mismo barbero
--   '23514'    → dato o cambio de estado no permitido
--   'P0002'    → la cita no existe
--
-- Datos propios (ids c…, junio de 2027, correos @example.com, teléfono
-- 5550199501); no depende de seed.sql, pero sí de los dos servicios reales que
-- carga 0014. Todo se deshace con ROLLBACK.
-- Ejecutar con:  supabase test db
-- En el SQL Editor: supabase/scripts/sql_editor_pruebas.sql (mismas pruebas).
--
-- "Cajero en turno" (desde 0019): cualquier cajero activo mientras el turno de
-- la tienda está abierto, lo haya abierto él u otro. Las pruebas de "cajero sin
-- turno" cierran antes el turno de la tienda (en su preparar).
-- =============================================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(160);

-- -----------------------------------------------------------------------------
-- Datos de la prueba (como postgres)
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- probar(): ejecuta una sentencia como un usuario de la API y la deshace.
-- Igual que en 03_permisos.test.sql. Vive en pg_temp.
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

    raise exception using errcode = 'P0098', message = 'deshacer prueba';
  exception
    when sqlstate 'P0098' then null;
  end;

  return "is"(v_resultado, p_esperado, p_descripcion);
end;
$$;

-- @cuerpo-inicio 05_agenda
-- =============================================================================
-- A. Restricciones, traslapes y estados (16 pruebas)
-- =============================================================================
select "is"(
  (select string_agg(format('%s|%s', name, duration_minutes), ', ' order by name) from services
   where id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')),
  'Corte grande|40, Corte mediano|20',
  'Catálogo real: corte grande 40 min y corte mediano 20 min');

select throws_ok(
  $$insert into services (name, price, level, duration_minutes, section_id) values ('Duración cero (05)', 100, 'large', 0, '31000000-0000-4000-8000-000000000001')$$,
  '23514', null, 'Servicio con duración 0: rechazado');

select throws_ok(
  $$insert into services (name, price, level, section_id) values ('Sin duración (05)', 100, 'large', '31000000-0000-4000-8000-000000000001')$$,
  '23502', null, 'Servicio sin duración: rechazado');

select lives_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 10:00-07', '2027-06-08 10:40-07', 'c1000000-0000-4000-8000-000000000004')$$,
  'Cita válida (10:00 a 10:40): permitida');

select throws_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 10:20-07', '2027-06-08 11:00-07', 'c1000000-0000-4000-8000-000000000004')$$,
  '23P01', null, 'Traslape del mismo barbero (10:20 sobre 10:00-10:40): rechazado');

select throws_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 09:30-07', '2027-06-08 11:30-07', 'c1000000-0000-4000-8000-000000000004')$$,
  '23P01', null, 'Traslape que envuelve a otra cita: rechazado');

select lives_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 10:40-07', '2027-06-08 11:20-07', 'c1000000-0000-4000-8000-000000000004')$$,
  'Cita seguida (10:40, justo al terminar la anterior): permitida');

select lives_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000003', '2027-06-08 10:20-07', '2027-06-08 11:00-07', 'c1000000-0000-4000-8000-000000000004')$$,
  'Misma hora con otro barbero: permitida');

select lives_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, status, cancelled_at, cancelled_by, cancellation_reason_id) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 14:00-07', '2027-06-08 14:40-07', 'c1000000-0000-4000-8000-000000000004', 'cancelled', now(), 'c1000000-0000-4000-8000-000000000004', 'c3200000-0000-4000-8000-000000000001');
    insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 14:00-07', '2027-06-08 14:40-07', 'c1000000-0000-4000-8000-000000000004')$$,
  'Sobre el lugar de una cita cancelada: permitida');

select throws_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values (null, 'c2000000-0000-4000-8000-000000000004', '2027-06-08 16:00-07', '2027-06-08 16:40-07', 'c1000000-0000-4000-8000-000000000004')$$,
  '23514', null, 'Cita normal sin cliente: rechazada');

select lives_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, is_walk_in, status, started_at) values (null, 'c2000000-0000-4000-8000-000000000004', '2027-06-08 16:00-07', '2027-06-08 16:40-07', 'c1000000-0000-4000-8000-000000000004', true, 'in_progress', '2027-06-08 16:00-07')$$,
  'Walk-in sin cliente: permitido');

select throws_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 18:00-07', '2027-06-08 18:00-07', 'c1000000-0000-4000-8000-000000000004')$$,
  '23514', null, 'Fin igual al inicio: rechazado');

select throws_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, status) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 18:00-07', '2027-06-08 18:40-07', 'c1000000-0000-4000-8000-000000000004', 'no_show')$$,
  '23514', null, 'Estado desconocido: rechazado');

select throws_ok(
  $$insert into appointments (customer_id, barber_id, scheduled_at, ends_at, created_by, status) values ('c4000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000004', '2027-06-08 18:00-07', '2027-06-08 18:40-07', 'c1000000-0000-4000-8000-000000000004', 'in_progress')$$,
  '23514', null, 'En curso sin hora real de inicio: rechazada');

select throws_ok(
  $$update appointments set status = 'cancelled', cancelled_at = now(), cancelled_by = 'c1000000-0000-4000-8000-000000000004' where id = 'c8000000-0000-4000-8000-000000000001'$$,
  '23514', null, 'Cancelar sin motivo: rechazado, también para el sistema');

select throws_ok(
  $$update appointments set status = 'completed' where id = 'c8000000-0000-4000-8000-000000000001'$$,
  '23514', null, 'Pasar de programada a terminada sin iniciarla: rechazado');

-- =============================================================================
-- B. Fuera de horario (9 pruebas)
-- =============================================================================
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
order by v.caso;

-- =============================================================================
-- C. Funciones llamables por RPC: privilegios (17 pruebas)
-- =============================================================================
select ok(not (select prosecdef from pg_proc where oid = 'public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)'::regprocedure),
  'create_appointment es SECURITY INVOKER');

select ok(not has_function_privilege('anon', 'public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)', 'execute'),
  'anon no tiene EXECUTE en create_appointment');

select ok(not exists (
    select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
    where p.oid = 'public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)'::regprocedure and x.grantee = 0),
  'PUBLIC no tiene EXECUTE en create_appointment');

select ok(has_function_privilege('authenticated', 'public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)', 'execute'),
  'authenticated tiene EXECUTE en create_appointment');

select ok(not (select prosecdef from pg_proc where oid = 'public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)'::regprocedure),
  'update_appointment es SECURITY INVOKER');

select ok(not has_function_privilege('anon', 'public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)', 'execute'),
  'anon no tiene EXECUTE en update_appointment');

select ok(not exists (
    select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
    where p.oid = 'public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)'::regprocedure and x.grantee = 0),
  'PUBLIC no tiene EXECUTE en update_appointment');

select ok(has_function_privilege('authenticated', 'public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)', 'execute'),
  'authenticated tiene EXECUTE en update_appointment');

select ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.list_appointment_cancellers(uuid[])'::regprocedure),
  'list_appointment_cancellers es SECURITY DEFINER con search_path vacío');

select ok(not has_function_privilege('anon', 'public.list_appointment_cancellers(uuid[])', 'execute'),
  'anon no tiene EXECUTE en list_appointment_cancellers');

select ok(not exists (
    select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
    where p.oid = 'public.list_appointment_cancellers(uuid[])'::regprocedure and x.grantee = 0),
  'PUBLIC no tiene EXECUTE en list_appointment_cancellers');

select ok(has_function_privilege('authenticated', 'public.list_appointment_cancellers(uuid[])', 'execute'),
  'authenticated tiene EXECUTE en list_appointment_cancellers (el rol se valida dentro)');

select ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.list_barber_names(uuid[])'::regprocedure),
  'list_barber_names es SECURITY DEFINER con search_path vacío');

select ok(not has_function_privilege('anon', 'public.list_barber_names(uuid[])', 'execute'),
  'anon no tiene EXECUTE en list_barber_names');

select ok(not exists (
    select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
    where p.oid = 'public.list_barber_names(uuid[])'::regprocedure and x.grantee = 0),
  'PUBLIC no tiene EXECUTE en list_barber_names');

select "is"(pg_get_function_result('public.list_barber_names(uuid[])'::regprocedure),
  'TABLE(barber_id uuid, display_name text)',
  'list_barber_names solo devuelve id y nombre, sin porcentajes');

select "is"(
  (select string_agg(p.proname::text, ', ' order by p.proname)
   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute')),
  'abrir_turno, autorizar_descuento, cerrar_turno, cobrar_cita, create_appointment, list_appointment_cancellers, list_barber_names, list_users, resumen_turno, set_user_active, set_user_roles, update_appointment',
  'authenticated no puede ejecutar ninguna otra función de public');

-- =============================================================================
-- D. Sin sesión (anon): ningún acceso (9 pruebas)
-- =============================================================================
set local role anon;

select throws_ok($$select * from public.appointments$$,
  '42501', null, 'anon no puede leer citas');
select throws_ok($$insert into public.appointments (customer_id) values (null)$$,
  '42501', null, 'anon no puede crear citas');
select throws_ok($$update public.appointments set status = 'cancelled'$$,
  '42501', null, 'anon no puede modificar ni cancelar citas');
select throws_ok($$delete from public.appointments$$,
  '42501', null, 'anon no puede borrar citas');
select throws_ok($$select * from public.appointment_services$$,
  '42501', null, 'anon no puede leer los servicios de las citas');
select throws_ok($$select public.create_appointment('c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001', '2027-06-09 10:00-07')$$,
  '42501', null, 'anon no puede llamar create_appointment');
select throws_ok($$select public.update_appointment('c8000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000002', array['c3000000-0000-4000-8000-000000000001']::uuid[], 'c4000000-0000-4000-8000-000000000001')$$,
  '42501', null, 'anon no puede llamar update_appointment');
select throws_ok($$select * from public.list_appointment_cancellers(array['c8000000-0000-4000-8000-000000000006']::uuid[])$$,
  '42501', null, 'anon no puede llamar list_appointment_cancellers');

select throws_ok($$select * from public.list_barber_names()$$,
  '42501', null, 'anon no puede llamar list_barber_names');

reset role;

-- =============================================================================
-- E. Con sesión, por rol (109 pruebas)
-- =============================================================================
select pg_temp.probar(
  c.descripcion,
  case c.usuario
    when 'dueno'    then 'c1000000-0000-4000-8000-000000000001'
    when 'barbero1' then 'c1000000-0000-4000-8000-000000000002'
    when 'barbero2' then 'c1000000-0000-4000-8000-000000000003'
    when 'cajera1'  then 'c1000000-0000-4000-8000-000000000004'
    when 'cajera2'  then 'c1000000-0000-4000-8000-000000000005'
    when 'sinrol'   then 'c1000000-0000-4000-8000-000000000006'
    when 'admin'    then 'c1000000-0000-4000-8000-000000000007'
  end::uuid,
  c.sentencia, c.esperado, c.preparar, c.verificar)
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
order by c.n;
-- @cuerpo-fin 05_agenda

select * from finish();
rollback;
