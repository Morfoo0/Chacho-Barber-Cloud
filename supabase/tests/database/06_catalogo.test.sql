-- =============================================================================
-- Prueba: catálogo, encargado, nombre completo y motivos de
-- cancelación (migración 0017).
--
--   A. Restricciones de secciones, servicios, clientes y motivos (como postgres).
--   B. Con sesión, como usuarios REALES de la API (SET LOCAL ROLE
--      authenticated + request.jwt.claims, como PostgREST), cada prueba en su
--      propia subtransacción que SIEMPRE se deshace (como en 03).
--
-- Resultado de cada intento en B:
--   'ok'       → se hizo y afectó al menos una fila (y pasó la verificación)
--   '0 filas'  → RLS ocultó las filas: no se leyó ni se modificó nada
--   '42501'    → permiso denegado (sin privilegio o política)
--   '23514'    → CHECK o trigger: sección con servicios activos, o sin apellido
--
-- Sin sesión (anon) lo prueba 01_rls_sin_sesion.test.sql, tabla por tabla.
--
-- Datos propios (ids b…, julio de 2027, correos @example.com, teléfonos
-- 555-01996xx); no depende de seed.sql, pero sí de la sección Cortes que crea
-- 0017 y de los dos cortes de 0014. Todo se deshace con ROLLBACK.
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
select plan(157);

-- -----------------------------------------------------------------------------
-- Datos de la prueba (como postgres)
-- -----------------------------------------------------------------------------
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

-- @cuerpo-inicio 06_catalogo
-- =============================================================================
-- A. Restricciones de secciones, servicios, clientes y motivos (27 pruebas)
-- =============================================================================
select "is"(
  (select string_agg(v.name, ', ' order by v.name) from services v join service_sections s on s.id = v.section_id
   where s.name = 'Cortes' and v.id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')),
  'Corte grande, Corte mediano',
  'Los dos cortes reales están en la sección Cortes');

select throws_ok(
  $$insert into services (name, price, duration_minutes) values ('Sin sección (06)', 100, 20)$$,
  '23502', null, 'Servicio sin sección: rechazado');

select throws_ok(
  $$insert into service_sections (name) values ('  BARBA (Catálogo) ')$$,
  '23505', null, 'Sección con el mismo nombre en mayúsculas y con espacios: rechazada');

select throws_ok(
  $$insert into service_sections (name) values ('   ')$$,
  '23514', null, 'Sección sin nombre: rechazada');

select throws_ok(
  $$insert into service_sections (name, sort_order) values ('Orden negativo (06)', -1)$$,
  '23514', null, 'Sección con orden negativo: rechazada');

select throws_ok(
  $$update service_sections set is_active = false where id = 'b3100000-0000-4000-8000-000000000001'$$,
  '23514', null, 'Desactivar una sección con servicios activos: rechazado');

select throws_ok(
  $$insert into services (name, price, duration_minutes, section_id) values ('En inactiva (06)', 100, 20, 'b3100000-0000-4000-8000-000000000003')$$,
  '23514', null, 'Servicio activo en una sección inactiva: rechazado');

select throws_ok(
  $$update services set is_active = true where id = 'b3000000-0000-4000-8000-000000000002'$$,
  '23514', null, 'Reactivar un servicio de una sección inactiva: rechazado');

select throws_ok(
  $$update services set section_id = 'b3100000-0000-4000-8000-000000000003' where id = 'b3000000-0000-4000-8000-000000000001'$$,
  '23514', null, 'Mover un servicio activo a una sección inactiva: rechazado');

select lives_ok(
  $$update services set price = 95 where id = 'b3000000-0000-4000-8000-000000000002'$$,
  'Corregir un servicio inactivo de una sección inactiva: permitido');

select throws_ok(
  $$insert into customers (full_name, phone, created_by) values ('Ana', '5550199611', 'b1000000-0000-4000-8000-000000000003')$$,
  '23514', null, 'Cliente con una sola palabra: rechazado');

select throws_ok(
  $$insert into customers (full_name, phone, created_by) values ('  Ana   ', '5550199612', 'b1000000-0000-4000-8000-000000000003')$$,
  '23514', null, 'Cliente con una palabra y espacios: rechazado');

select lives_ok(
  $$insert into customers (full_name, phone, created_by) values ('Ana López', '5550199613', 'b1000000-0000-4000-8000-000000000003')$$,
  'Cliente con nombre y apellido: permitido');

select "is"(
  (select not convalidated from pg_constraint where conname = 'customers_full_name_two_words_chk'),
  true,
  'La regla de nombre y apellido no revisa a los clientes anteriores (NOT VALID)');

select "is"(
  (select string_agg(action, ', ') from audit_logs where table_name = 'service_sections' and record_id = 'b3100000-0000-4000-8000-000000000001'),
  'insert',
  'Las secciones quedan en la bitácora');

select ok(
  (select array_agg(code) from cancellation_reasons) @> array['reprogramado', 'no_show', 'cancelo_aviso', 'barbero_no_disponible', 'barberia_no_atiende', 'duplicada', 'otro'],
  'Los siete motivos de cancelación iniciales existen');

select throws_ok(
  $$insert into cancellation_reasons (code, name) values ('prueba_06', 'Código repetido (06)')$$,
  '23505', null, 'Motivo con un código repetido: rechazado');

select throws_ok(
  $$insert into cancellation_reasons (code, name) values ('prueba_06_c', ' MOTIVO de prueba (06) ')$$,
  '23505', null, 'Motivo con el mismo nombre en mayúsculas y con espacios: rechazado');

select throws_ok(
  $$insert into cancellation_reasons (code, name) values ('Con Espacios', 'Código inválido (06)')$$,
  '23514', null, 'Motivo con un código con mayúsculas o espacios: rechazado');

select throws_ok(
  $$insert into cancellation_reasons (code, name) values ('prueba_06_c', '   ')$$,
  '23514', null, 'Motivo sin nombre: rechazado');

select "is"(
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

select lives_ok(
  $$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000001'$$,
  'Desactivar un motivo mientras quede otro activo: permitido');

select throws_ok(
  $$update cancellation_reasons set is_active = false where id = 'b3200000-0000-4000-8000-000000000002'$$,
  '23514', 'Debe quedar al menos un motivo de cancelación activo.', 'Desactivar enseguida el último motivo activo: rechazado, con mensaje claro');

select "is"(
  (select string_agg(id::text, ', ') from cancellation_reasons where is_active),
  'b3200000-0000-4000-8000-000000000002',
  'Después del rechazo, el último motivo sigue activo');

select throws_ok(
  $$update cancellation_reasons set is_active = false$$,
  '23514', 'Debe quedar al menos un motivo de cancelación activo.', 'Desactivar todos los motivos de una vez: rechazado');

select lives_ok(
  $$update cancellation_reasons set name = 'Inactivo renombrado (06)' where id = 'b3200000-0000-4000-8000-000000000001'$$,
  'Corregir un motivo inactivo mientras quede otro activo: permitido');

-- Restaura los motivos activos de antes de la prueba y el nombre del motivo propio.
update cancellation_reasons set name = 'Motivo de prueba (06)' where id = 'b3200000-0000-4000-8000-000000000001';
update cancellation_reasons set is_active = (id in (select id from cbc_motivos_activos_06));
select ok(
  (select array_agg(id order by id) from cancellation_reasons where is_active)
  = (select array_agg(id order by id) from cbc_motivos_activos_06),
  'Al terminar, los motivos activos quedan como antes de la prueba (los reales de 0017 siguen activos)');
drop table cbc_motivos_activos_06;

-- =============================================================================
-- B. Con sesión, por rol (130 pruebas)
-- =============================================================================
select pg_temp.probar(
  c.descripcion,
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
  end::uuid,
  c.sentencia, c.esperado, c.preparar, c.verificar)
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
order by c.n;
-- @cuerpo-fin 06_catalogo

select * from finish();
rollback;
