-- =============================================================================
-- 0018 · Usuarios y roles (Sprint 9)
--
-- Sobre lo que dejaron 0002, 0011, 0013 y 0017. Hasta aquí, cuentas y roles
-- estaban cerrados para todos desde la API (P30). Decisiones del Sprint 9:
--
--   Quién administra usuarios
--     * Solo el administrador (rol 'admin', perfil activo) lista usuarios,
--       asigna o quita roles y desactiva o reactiva usuarios. Vale para los
--       cuatro roles: administrador y encargado, y también cajero y barbero.
--     * El encargado (rol 'manager') NO asigna ni quita ningún rol, ni siquiera
--       cajero o barbero, y no ve la lista de usuarios. Si después se decide
--       que asigne cajero y barbero, se abre en una migración nueva.
--     * Las tablas profiles, profile_roles, roles y barbers SIGUEN sin GRANT de
--       escritura. Todo pasa por tres funciones RPC (SECURITY DEFINER) que
--       validan el rol por dentro: list_users, set_user_roles y
--       set_user_active.
--     * Además, triggers que se cumplen por cualquier vía (también si un día se
--       abre una tabla por error): con sesión, solo un administrador activo
--       asigna, quita o reactiva un rol, cualquiera de los cuatro.
--
--   Nada se borra
--     * profile_roles.is_active: quitar un rol lo desactiva (la fila y su
--       historia en audit_logs se conservan). has_role ignora los inactivos.
--       DELETE sobre profile_roles queda bloqueado por trigger.
--     * Quitar el rol barbero desactiva su ficha en barbers; marcarlo la crea o
--       la reactiva con el nombre que se muestra en la agenda. Una ficha nueva
--       toma el 55 % de comisión de los barberos (reglas de negocio); el
--       porcentaje de una ficha existente no se toca.
--     * Desactivar un usuario conserva sus datos y citas. has_role ya ignora
--       los perfiles inactivos (0002), así que pierde todo permiso en la base;
--       la app además cierra su sesión (proxy) y no lo deja entrar.
--
--   Siempre queda un administrador activo
--     * Ni la pantalla ni la base permiten desactivar o quitar el rol al último
--       administrador activo. Se revisa con un candado, como los motivos de
--       cancelación en 0017, para que dos cambios simultáneos no lo salten.
--     * Nadie se desactiva a sí mismo ni se quita su propio rol de
--       administrador (con sesión).
--
--   Sin sesión (SQL Editor, migraciones) no hay auth.uid(): se permite asignar
--   roles (así se da el primer acceso, ver supabase/scripts/
--   asignar_roles_carlos.sql), pero la regla del último administrador activo
--   se cumple siempre.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. profile_roles.is_active. Las filas existentes quedan activas.
-- -----------------------------------------------------------------------------
alter table public.profile_roles
  add column is_active boolean not null default true;

comment on column public.profile_roles.is_active is
  'Rol vigente. Quitar un rol lo desactiva; la fila no se borra (0018).';

-- has_role: igual que en 0011, además exige que el rol esté activo. CREATE OR
-- REPLACE conserva dueño y privilegios (EXECUTE sigue revocado a la API).
create or replace function public.has_role(p_profile_id uuid, p_role_code text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.profile_roles pr
    join public.roles r    on r.id = pr.role_id
    join public.profiles p on p.id = pr.profile_id
    where pr.profile_id = p_profile_id
      and r.code = p_role_code
      and pr.is_active
      and p.is_active
  );
$$;

comment on function public.has_role(uuid, text) is
  'true si el perfil está activo y tiene ese rol activo.';

-- -----------------------------------------------------------------------------
-- 2. Reglas de profile_roles por cualquier vía.
-- -----------------------------------------------------------------------------

-- Con sesión (API o RPC): solo un administrador activo asigna, quita o reactiva
-- un rol, de cualquiera de los cuatro (admin, manager, cashier, barber). Nadie
-- más, tampoco el encargado. Sin sesión (SQL Editor) se permite: es como se da
-- el primer acceso. A quién y qué rol no cambian nunca: para otro rol, otra fila.
create or replace function public.guard_profile_role_change()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if tg_op = 'UPDATE'
     and (new.profile_id, new.role_id) is distinct from (old.profile_id, old.role_id) then
    raise exception 'No se cambia a quién ni qué rol: se desactiva y se asigna otro.'
      using errcode = '42501';
  end if;

  if v_uid is not null
     and (tg_op = 'INSERT' or new.is_active is distinct from old.is_active)
     and not coalesce(private.current_has_role('admin'), false) then
    raise exception 'Solo el administrador asigna o quita roles: administrador, encargado, cajero o barbero.'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

create trigger profile_roles_guard_change
  before insert or update on public.profile_roles
  for each row execute function public.guard_profile_role_change();

-- Un rol no se borra: se desactiva.
create or replace function public.prevent_profile_role_delete()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Los roles no se borran: se desactivan.' using errcode = '42501';
end;
$$;

create trigger profile_roles_prevent_delete
  before delete on public.profile_roles
  for each row execute function public.prevent_profile_role_delete();

-- -----------------------------------------------------------------------------
-- 3. Siempre queda al menos un administrador activo, y nadie se desactiva ni se
--    quita su propio rol de administrador.
--
--   Corre después de desactivar un rol de profile_roles o un perfil. Solo
--   cuenta si lo desactivado era un administrador activo. El candado dura hasta
--   el fin de la transacción: quien desactiva a la vez a otro administrador
--   espera y, al contar, ya ve el cambio anterior (READ COMMITTED).
-- -----------------------------------------------------------------------------
create or replace function public.check_admin_continuity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid       uuid := (select auth.uid());
  v_was_admin boolean;
begin
  if tg_table_name = 'profiles' then
    if new.id = v_uid then
      raise exception 'No puedes desactivar tu propio usuario.'
        using errcode = '23514', hint = 'propio_usuario';
    end if;

    select exists (
      select 1
      from public.profile_roles pr
      join public.roles r on r.id = pr.role_id
      where pr.profile_id = new.id and pr.is_active and r.code = 'admin'
    ) into v_was_admin;
  else
    select r.code = 'admin' into v_was_admin
    from public.roles r
    where r.id = new.role_id;

    if v_was_admin and new.profile_id = v_uid then
      raise exception 'No puedes quitarte tu propio rol de administrador.'
        using errcode = '23514', hint = 'propio_admin';
    end if;

    -- Quitar el rol a un perfil ya inactivo no cambia cuántos administradores activos hay.
    if v_was_admin then
      select p.is_active into v_was_admin from public.profiles p where p.id = new.profile_id;
    end if;
  end if;

  if not coalesce(v_was_admin, false) then
    return null;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('public.admin_continuity', 0));

  if not exists (
    select 1
    from public.profile_roles pr
    join public.roles r    on r.id = pr.role_id
    join public.profiles p on p.id = pr.profile_id
    where r.code = 'admin' and pr.is_active and p.is_active
  ) then
    raise exception 'Debe quedar al menos un administrador activo.'
      using errcode = '23514', hint = 'ultimo_admin';
  end if;

  return null;
end;
$$;

create trigger profile_roles_check_admin_continuity
  after update of is_active on public.profile_roles
  for each row when (old.is_active and not new.is_active)
  execute function public.check_admin_continuity();

create trigger profiles_check_admin_continuity
  after update of is_active on public.profiles
  for each row when (old.is_active and not new.is_active)
  execute function public.check_admin_continuity();

revoke execute on function public.guard_profile_role_change()   from public, anon, authenticated;
revoke execute on function public.prevent_profile_role_delete() from public, anon, authenticated;
revoke execute on function public.check_admin_continuity()      from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4. RPC de administración de usuarios. SECURITY DEFINER: leen el correo en
--    auth.users y escriben en tablas cerradas, por eso validan por dentro que
--    quien llama sea administrador activo. search_path vacío.
-- -----------------------------------------------------------------------------

-- Usuarios con correo, roles activos y ficha de barbero. Solo administrador.
create or replace function public.list_users()
returns table (
  profile_id          uuid,
  full_name           text,
  email               text,
  is_active           boolean,
  role_codes          text[],
  barber_display_name text,
  barber_is_active    boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not coalesce(private.current_has_role('admin'), false) then
    raise exception 'Solo el administrador consulta los usuarios.' using errcode = '42501';
  end if;

  return query
    select p.id,
           p.full_name,
           u.email::text,
           p.is_active,
           array(
             select r.code
             from public.profile_roles pr
             join public.roles r on r.id = pr.role_id
             where pr.profile_id = p.id and pr.is_active
             order by r.code
           ),
           b.display_name,
           b.is_active
    from public.profiles p
    left join auth.users u     on u.id = p.id
    left join public.barbers b on b.profile_id = p.id
    order by p.full_name, u.email;
end;
$$;

comment on function public.list_users() is
  'RPC (SECURITY DEFINER): usuarios con correo, estado, roles activos y ficha de barbero. Solo administrador.';

-- Deja al usuario con EXACTAMENTE estos roles (los demás se desactivan). Con
-- barbero, crea o reactiva su ficha con el nombre para la agenda (si no se envía,
-- el que ya tenía o, si no, su nombre); sin barbero, la desactiva.
create or replace function public.set_user_roles(
  p_profile_id          uuid,
  p_role_codes          text[],
  p_barber_display_name text default null
)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid           uuid    := (select auth.uid());
  v_codes         text[];
  v_unknown       text;
  v_profile_name  text;
  v_profile_active boolean;
  v_barber_name   text;
  r               record;
begin
  -- Solo el administrador, para cualquiera de los cuatro roles. El encargado no
  -- asigna ninguno (tampoco cajero ni barbero).
  if not coalesce(private.current_has_role('admin'), false) then
    raise exception 'Solo el administrador asigna o quita roles: administrador, encargado, cajero o barbero.'
      using errcode = '42501';
  end if;

  select p.full_name, p.is_active into v_profile_name, v_profile_active
  from public.profiles p
  where p.id = p_profile_id
  for update;

  if not found then
    raise exception 'El usuario no existe.' using errcode = 'P0002';
  end if;

  select coalesce(array_agg(distinct c), '{}') into v_codes
  from unnest(coalesce(p_role_codes, '{}')) as c;

  select string_agg(c, ', ') into v_unknown
  from unnest(v_codes) as c
  where c not in ('admin', 'manager', 'cashier', 'barber');
  if v_unknown is not null then
    raise exception 'Rol desconocido: %.', v_unknown using errcode = '22023';
  end if;

  if p_profile_id = v_uid and not ('admin' = any (v_codes)) then
    raise exception 'No puedes quitarte tu propio rol de administrador.'
      using errcode = '23514', hint = 'propio_admin';
  end if;

  if 'barber' = any (v_codes) then
    v_barber_name := nullif(btrim(p_barber_display_name, E' \t\r\n'), '');
    if v_barber_name is null then
      select b.display_name into v_barber_name from public.barbers b where b.profile_id = p_profile_id;
    end if;
    v_barber_name := coalesce(v_barber_name, v_profile_name);
    if length(v_barber_name) > 60 then
      raise exception 'El nombre para la agenda admite hasta 60 caracteres.'
        using errcode = '23514', hint = 'nombre_largo';
    end if;
  end if;

  -- Primero se asignan, después se quitan.
  for r in
    select ro.id, ro.code from public.roles ro
    where ro.code = any (v_codes)
  loop
    insert into public.profile_roles (profile_id, role_id, created_by)
    values (p_profile_id, r.id, v_uid)
    on conflict (profile_id, role_id) do update
      set is_active = true
      where not public.profile_roles.is_active;
  end loop;

  update public.profile_roles pr
  set is_active = false
  from public.roles ro
  where ro.id = pr.role_id
    and pr.profile_id = p_profile_id
    and pr.is_active
    and not (ro.code = any (v_codes));

  -- Ficha de barbero: activa solo si el perfil lo está.
  if 'barber' = any (v_codes) then
    update public.barbers b
    set display_name = v_barber_name,
        is_active    = v_profile_active
    where b.profile_id = p_profile_id
      and (b.display_name, b.is_active) is distinct from (v_barber_name, v_profile_active);

    if not exists (select 1 from public.barbers b where b.profile_id = p_profile_id) then
      insert into public.barbers (profile_id, display_name, commission_rate, is_active)
      values (p_profile_id, v_barber_name, 55, v_profile_active);
    end if;
  else
    update public.barbers b
    set is_active = false
    where b.profile_id = p_profile_id and b.is_active;
  end if;
end;
$$;

comment on function public.set_user_roles(uuid, text[], text) is
  'RPC (SECURITY DEFINER): deja al usuario con exactamente esos roles y ajusta su ficha de barbero. Solo administrador.';

-- Desactiva o reactiva a un usuario. Su ficha de barbero lo sigue (activa solo
-- si además tiene el rol barbero activo). Nada se borra.
create or replace function public.set_user_active(p_profile_id uuid, p_is_active boolean)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not coalesce(private.current_has_role('admin'), false) then
    raise exception 'Solo el administrador desactiva o reactiva usuarios.' using errcode = '42501';
  end if;

  if p_is_active is null then
    raise exception 'Falta el estado.' using errcode = '22023';
  end if;

  if p_profile_id = (select auth.uid()) and not p_is_active then
    raise exception 'No puedes desactivar tu propio usuario.'
      using errcode = '23514', hint = 'propio_usuario';
  end if;

  perform 1 from public.profiles p where p.id = p_profile_id for update;
  if not found then
    raise exception 'El usuario no existe.' using errcode = 'P0002';
  end if;

  update public.profiles p
  set is_active = p_is_active
  where p.id = p_profile_id and p.is_active is distinct from p_is_active;

  update public.barbers b
  set is_active = p_is_active and exists (
    select 1
    from public.profile_roles pr
    join public.roles r on r.id = pr.role_id
    where pr.profile_id = p_profile_id and pr.is_active and r.code = 'barber'
  )
  where b.profile_id = p_profile_id;
end;
$$;

comment on function public.set_user_active(uuid, boolean) is
  'RPC (SECURITY DEFINER): desactiva o reactiva a un usuario y su ficha de barbero. Solo administrador.';

revoke execute on function public.list_users()                          from public, anon, authenticated;
revoke execute on function public.set_user_roles(uuid, text[], text)    from public, anon, authenticated;
revoke execute on function public.set_user_active(uuid, boolean)        from public, anon, authenticated;
grant execute on function public.list_users()                           to authenticated;
grant execute on function public.set_user_roles(uuid, text[], text)     to authenticated;
grant execute on function public.set_user_active(uuid, boolean)         to authenticated;

update public.roles
set description = 'Administra el sistema: usuarios y roles, catálogo, agenda y clientes. Lo tiene el dueño (P5).'
where code = 'admin';

-- -----------------------------------------------------------------------------
-- 5. Comprobaciones: la migración se detiene si algo quedó abierto de más.
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
begin
  -- Cuentas y roles siguen cerrados a escritura directa desde la API.
  select string_agg(t, ', ') into v_list
  from unnest(array['profiles', 'profile_roles', 'roles', 'barbers']) as t
  where has_table_privilege('authenticated', format('public.%I', t), 'insert, update, delete, truncate')
     or has_any_column_privilege('authenticated', format('public.%I', t), 'insert, update')
     or has_table_privilege('anon', format('public.%I', t), 'select, insert, update, delete, truncate');
  if v_list is not null then
    raise exception 'La API no debe poder escribir en: %', v_list;
  end if;

  -- Funciones de public: anon ninguna; authenticated solo estas.
  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute');
  if v_list is not null then
    raise exception 'Funciones de public ejecutables por anon: %', v_list;
  end if;

  select string_agg(p.proname, ', ' order by p.proname) into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute');
  if v_list is distinct from
     'create_appointment, list_appointment_cancellers, list_barber_names, list_users, set_user_active, set_user_roles, update_appointment' then
    raise exception 'Funciones de public ejecutables por authenticated: %', v_list;
  end if;

  select string_agg(p.proname, ', ' order by p.proname) into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prosecdef
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_list is distinct from
     'list_appointment_cancellers, list_barber_names, list_users, set_user_active, set_user_roles' then
    raise exception 'RPC con SECURITY DEFINER: %', v_list;
  end if;

  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and not coalesce(p.proconfig, '{}') @> array['search_path=""'];
  if v_list is not null then
    raise exception 'Funciones de public sin search_path vacío: %', v_list;
  end if;

  -- Los triggers nuevos existen.
  select string_agg(t, ', ') into v_list
  from unnest(array[
    'profile_roles_guard_change', 'profile_roles_prevent_delete',
    'profile_roles_check_admin_continuity', 'profiles_check_admin_continuity'
  ]) as t
  where not exists (select 1 from pg_trigger g where g.tgname = t and not g.tgisinternal);
  if v_list is not null then
    raise exception 'Faltan triggers: %', v_list;
  end if;
end;
$$;
