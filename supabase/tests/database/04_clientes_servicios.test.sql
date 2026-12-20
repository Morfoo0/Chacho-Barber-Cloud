-- =============================================================================
-- Prueba: clientes y servicios (migraciones 0014, 0016 y 0017).
--
--   A. Restricciones y catálogo real (como postgres).
--   B. Sin sesión (anon): ningún acceso a clientes ni servicios.
--   C. Con sesión, como usuarios REALES de la API (SET LOCAL ROLE
--      authenticated + request.jwt.claims, como PostgREST), cada prueba en su
--      propia subtransacción que SIEMPRE se deshace (como en 03).
--
-- Resultado de cada intento en C:
--   'ok'       → se hizo y afectó al menos una fila (y pasó la verificación)
--   '0 filas'  → RLS ocultó las filas: no se leyó ni se modificó nada
--   '42501'    → permiso denegado (sin privilegio o política)
--   '23505'    → teléfono duplicado
--   '23514'    → CHECK rechazado (teléfono o precio inválido)
--
-- Datos propios (ids d…, mayo de 2027, correos @example.com, teléfonos
-- 555-01994xx); no depende de seed.sql, pero sí de los dos servicios reales
-- que carga 0014 (ids 30000000-…-01 y -02). Todo se deshace con ROLLBACK.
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
select plan(53);

-- -----------------------------------------------------------------------------
-- Datos de la prueba (como postgres)
-- -----------------------------------------------------------------------------
-- Si en el proyecto hay un turno abierto, se cierra (se deshace al final): solo
-- puede haber uno, y aquí se abre el de la cajera en turno.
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

-- @cuerpo-inicio 04_clientes_servicios
-- =============================================================================
-- A. Restricciones y catálogo real (6 pruebas, como postgres)
-- =============================================================================
select "is"(
  (select format('%s|%s|%s', name, price::int, level) from services where id = '30000000-0000-4000-8000-000000000001'),
  'Corte grande|170|large',
  'Catálogo real: Corte grande, $170, nivel Grande');

select "is"(
  (select format('%s|%s|%s', name, price::int, level) from services where id = '30000000-0000-4000-8000-000000000002'),
  'Corte mediano|100|medium',
  'Catálogo real: Corte mediano, $100, nivel Mediano');

select throws_ok(
  $$insert into services (name, price, level, duration_minutes, section_id) values ('Servicio negativo (04)', -1, 'large', 40, '31000000-0000-4000-8000-000000000001')$$,
  '23514', null, 'Precio de servicio negativo: rechazado');

select throws_ok(
  $$insert into services (name, price, level, duration_minutes, section_id) values ('Servicio con centavos (04)', 170.50, 'large', 40, '31000000-0000-4000-8000-000000000001')$$,
  '23514', null, 'Precio de servicio con centavos ($170.50): rechazado');

select throws_ok(
  $$insert into services (name, price, level, duration_minutes, section_id) values ('Servicio nivel inválido (04)', 150, 'chico', 40, '31000000-0000-4000-8000-000000000001')$$,
  '23514', null, 'Nivel de servicio distinto de Grande/Mediano: rechazado');

select lives_ok(
  $$insert into services (name, price, duration_minutes, section_id) values ('Servicio sin nivel (04)', 150, 40, '31000000-0000-4000-8000-000000000001')$$,
  'Servicio sin nivel: permitido desde 0017 (no todos son cortes)');

-- =============================================================================
-- B. Sin sesión (anon): ningún acceso (5 pruebas)
-- =============================================================================
set local role anon;

select throws_ok($$select * from public.customers$$, '42501', null,
                 'anon no puede leer clientes');
select throws_ok($$insert into public.customers (full_name, phone, created_by) values ('Anon', '5550199499', gen_random_uuid())$$,
                 '42501', null, 'anon no puede dar de alta clientes');
select throws_ok($$update public.customers set full_name = full_name$$, '42501', null,
                 'anon no puede editar clientes');
select throws_ok($$delete from public.customers$$, '42501', null,
                 'anon no puede borrar clientes');
select throws_ok($$select * from public.services$$, '42501', null,
                 'anon no puede leer servicios');

reset role;

-- =============================================================================
-- C. Con sesión, por rol (42 pruebas)
-- =============================================================================
select pg_temp.probar(
  c.descripcion,
  case c.usuario
    when 'dueno'   then 'd1000000-0000-4000-8000-000000000001'
    when 'barbero' then 'd1000000-0000-4000-8000-000000000002'
    when 'cajera1' then 'd1000000-0000-4000-8000-000000000003'
    when 'cajera2' then 'd1000000-0000-4000-8000-000000000004'
    when 'sinrol'  then 'd1000000-0000-4000-8000-000000000005'
    when 'admin'   then 'd1000000-0000-4000-8000-000000000006'
  end::uuid,
  c.sentencia, c.esperado, c.preparar, c.verificar)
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
order by c.n;
-- @cuerpo-fin 04_clientes_servicios

select * from finish();
rollback;
