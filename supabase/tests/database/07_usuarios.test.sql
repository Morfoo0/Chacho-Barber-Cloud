-- =============================================================================
-- Prueba: usuarios y roles (migración 0018).
--
--   A. Estructura y reglas de la base (como postgres; el trigger de roles,
--      también con la sesión del encargado y del administrador).
--   B. Con sesión, como usuarios REALES de la API (SET LOCAL ROLE
--      authenticated + request.jwt.claims, como PostgREST), cada prueba en su
--      propia subtransacción que SIEMPRE se deshace (como en 03 y 06).
--
-- Resultado de cada intento en B:
--   'ok'       → se hizo y afectó al menos una fila (y pasó la verificación)
--   '0 filas'  → no devolvió ni modificó filas
--   '42501'    → permiso denegado (sin privilegio, política o rol)
--   '23514'    → regla de la base: último administrador, a sí mismo, nombre largo
--   '22023'    → rol desconocido
--   'P0002'    → el usuario no existe
--
-- Datos propios (ids a7…, agosto de 2027, correos @example.com, teléfono
-- 555-0199701). No depende de seed.sql. Todo se deshace con ROLLBACK.
-- Ejecutar con:  supabase test db   (solo en local; no contra el proyecto remoto)
-- =============================================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(78);

-- -----------------------------------------------------------------------------
-- Datos de la prueba (como postgres)
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- probar(): ejecuta una sentencia como un usuario de la API y la deshace.
-- Igual que en 03_permisos.test.sql y 06_catalogo.test.sql. Vive en pg_temp.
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

-- @cuerpo-inicio 07_usuarios
-- =============================================================================
-- A. Estructura y reglas de la base, como postgres (28 pruebas)
-- =============================================================================
select has_column('public', 'profile_roles', 'is_active', 'profile_roles tiene is_active');
select col_not_null('public', 'profile_roles', 'is_active', 'profile_roles.is_active es obligatorio');
select ok(
  (select column_default from information_schema.columns
   where table_schema = 'public' and table_name = 'profile_roles' and column_name = 'is_active') = 'true',
  'Un rol nuevo nace activo');

update profile_roles set is_active = false
where profile_id = 'a7100000-0000-4000-8000-000000000004';
select ok(not public.has_role('a7100000-0000-4000-8000-000000000004', 'cashier'),
  'has_role ignora un rol desactivado');
update profile_roles set is_active = true
where profile_id = 'a7100000-0000-4000-8000-000000000004';
select ok(public.has_role('a7100000-0000-4000-8000-000000000004', 'cashier'),
  'has_role vuelve a contar el rol reactivado');

select throws_ok(
  $$delete from profile_roles where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
  '42501', null, 'Borrar un rol (aun sin sesión): rechazado, se desactiva');

select throws_ok(
  $$update profile_roles set role_id = (select id from roles where code = 'manager')
    where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
  '42501', null, 'Cambiar qué rol es una fila: rechazado');

select throws_ok(
  $$update profile_roles set is_active = false where role_id = (select id from roles where code = 'admin')$$,
  '23514', null, 'Quitar el rol a todos los administradores (sin sesión): rechazado por la base');

select throws_ok(
  $$update profiles set is_active = false
    where id in (select pr.profile_id from profile_roles pr join roles r on r.id = pr.role_id where r.code = 'admin')$$,
  '23514', null, 'Desactivar a todos los administradores (sin sesión): rechazado por la base');

select lives_ok(
  $$update profile_roles set is_active = false
    where profile_id = 'a7100000-0000-4000-8000-000000000002'
      and role_id = (select id from roles where code = 'admin')$$,
  'Quitar el rol a un administrador cuando queda otro activo: permitido');
update profile_roles set is_active = true
where profile_id = 'a7100000-0000-4000-8000-000000000002';

-- El trigger exige al administrador para CUALQUIER rol, aunque la tabla tuviera
-- permiso de escritura: aquí escribe postgres (con privilegios) pero con la
-- sesión del encargado, así que lo único que rechaza es el trigger.
select set_config('request.jwt.claims',
  json_build_object('sub', 'a7100000-0000-4000-8000-000000000003', 'role', 'authenticated')::text, true);

select throws_ok(
  $$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'admin'$$,
  '42501', null, 'Trigger: el encargado asigna administrador (aun con permiso en la tabla): rechazado');
select throws_ok(
  $$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'manager'$$,
  '42501', null, 'Trigger: el encargado asigna encargado (aun con permiso en la tabla): rechazado');
select throws_ok(
  $$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'cashier'$$,
  '42501', null, 'Trigger: el encargado asigna cajero (aun con permiso en la tabla): rechazado');
select throws_ok(
  $$insert into profile_roles (profile_id, role_id) select 'a7100000-0000-4000-8000-000000000008', id from roles where code = 'barber'$$,
  '42501', null, 'Trigger: el encargado asigna barbero (aun con permiso en la tabla): rechazado');
select throws_ok(
  $$update profile_roles set is_active = false where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
  '42501', null, 'Trigger: el encargado quita el rol cajero (aun con permiso en la tabla): rechazado');

-- Con la sesión del administrador, el mismo cambio sí pasa (y se deja como estaba).
select set_config('request.jwt.claims',
  json_build_object('sub', 'a7100000-0000-4000-8000-000000000001', 'role', 'authenticated')::text, true);

select lives_ok(
  $$update profile_roles set is_active = false where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
  'Trigger: el administrador quita el rol cajero: permitido');
select lives_ok(
  $$update profile_roles set is_active = true where profile_id = 'a7100000-0000-4000-8000-000000000004'$$,
  'Trigger: el administrador vuelve a asignar el rol cajero: permitido');

select set_config('request.jwt.claims', '', true);

select ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.list_users()'::regprocedure),
  'list_users es SECURITY DEFINER con search_path vacío');
select ok(not has_function_privilege('anon', 'public.list_users()', 'execute'),
  'anon no tiene EXECUTE en list_users');
select ok(has_function_privilege('authenticated', 'public.list_users()', 'execute'),
  'authenticated tiene EXECUTE en list_users (valida el rol por dentro)');

select ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.set_user_roles(uuid, text[], text)'::regprocedure),
  'set_user_roles es SECURITY DEFINER con search_path vacío');
select ok(not has_function_privilege('anon', 'public.set_user_roles(uuid, text[], text)', 'execute'),
  'anon no tiene EXECUTE en set_user_roles');
select ok(has_function_privilege('authenticated', 'public.set_user_roles(uuid, text[], text)', 'execute'),
  'authenticated tiene EXECUTE en set_user_roles (valida el rol por dentro)');

select ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid = 'public.set_user_active(uuid, boolean)'::regprocedure),
  'set_user_active es SECURITY DEFINER con search_path vacío');
select ok(not has_function_privilege('anon', 'public.set_user_active(uuid, boolean)', 'execute'),
  'anon no tiene EXECUTE en set_user_active');
select ok(has_function_privilege('authenticated', 'public.set_user_active(uuid, boolean)', 'execute'),
  'authenticated tiene EXECUTE en set_user_active (valida el rol por dentro)');

select "is"(
  (select string_agg(p.proname::text, ', ' order by p.proname)
   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute')),
  'abrir_turno, autorizar_descuento, cerrar_turno, cobrar_cita, create_appointment, list_appointment_cancellers, list_barber_names, list_users, resumen_turno, set_user_active, set_user_roles, update_appointment',
  'authenticated no puede ejecutar ninguna otra función de public');

select ok(
  not exists (
    select 1
    from unnest(array['profiles', 'profile_roles', 'roles', 'barbers']) as tabla(nombre)
    where has_table_privilege('authenticated', format('public.%I', tabla.nombre), 'insert, update, delete, truncate')
       or has_any_column_privilege('authenticated', format('public.%I', tabla.nombre), 'insert, update')),
  'Cuentas, roles y barberos siguen sin escritura directa desde la API');

-- =============================================================================
-- B. Con sesión, por rol (50 pruebas)
-- =============================================================================
select pg_temp.probar(
  c.descripcion,
  case c.usuario
    when 'admin1'        then 'a7100000-0000-4000-8000-000000000001'
    when 'admin2'        then 'a7100000-0000-4000-8000-000000000002'
    when 'encargado'     then 'a7100000-0000-4000-8000-000000000003'
    when 'cajera'        then 'a7100000-0000-4000-8000-000000000004'
    when 'barbero'       then 'a7100000-0000-4000-8000-000000000005'
    when 'sinrol'        then 'a7100000-0000-4000-8000-000000000006'
    when 'admininactivo' then 'a7100000-0000-4000-8000-000000000007'
  end::uuid,
  c.sentencia, c.esperado, c.preparar, c.verificar)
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
order by c.n;
-- @cuerpo-fin 07_usuarios

select * from finish();
rollback;
