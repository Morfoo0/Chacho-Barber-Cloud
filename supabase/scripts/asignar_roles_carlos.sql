-- =============================================================================
-- Primer acceso: dar a Carlos (el dueño) los roles Administrador y Barbero.
--
-- Para qué: la pantalla de Usuarios solo la abre un administrador, así que el
-- primero se asigna una sola vez desde el SQL Editor del proyecto definitivo.
-- Después, los roles se administran desde la app (/usuarios).
--
-- Antes de correrlo:
--   1. La cuenta de Carlos ya existe en Authentication → Users (este script no
--      crea usuarios ni contraseñas).
--   2. Escribe su correo en la línea marcada con "CORREO" (paso 0).
--
-- Qué hace (idempotente: correrlo dos veces no duplica nada):
--   * Asegura su perfil en public.profiles (lo crea 0012 al crear la cuenta; si
--     faltara, lo crea con el mismo nombre que usaría 0012) y lo deja activo.
--   * Asigna los roles 'admin' y 'barber' en public.profile_roles. Si ya los
--     tenía desactivados (columna is_active de 0018), los reactiva.
--   * Crea su ficha en public.barbers (nombre para la agenda = su nombre en
--     profiles, comisión 100 % del dueño según las reglas de negocio) o, si ya
--     existe, solo la reactiva: no cambia su nombre ni su porcentaje.
--   * No borra nada ni toca a otros usuarios.
--
-- Tablas y columnas que usa (de las migraciones 0002, 0003, 0012 y 0018):
--   auth.users            (id, email, raw_user_meta_data)
--   public.profiles       (id, full_name, is_active)
--   public.roles          (id, code)            códigos 'admin' y 'barber'
--   public.profile_roles  (profile_id, role_id, is_active)   único (profile_id, role_id)
--   public.barbers        (profile_id, display_name, commission_rate, is_active)   profile_id único
--
-- Funciona con o sin 0018 aplicada. Sin sesión (SQL Editor) los triggers de
-- 0018 permiten asignar roles: es justo el arranque.
-- =============================================================================

-- 0. CORREO de Carlos (cámbialo aquí; es lo único que se edita).
select set_config('chacho.correo_carlos', 'escribe-aqui-el-correo@ejemplo.com', false);

-- 1. Perfil, roles y ficha de barbero.
do $$
declare
  v_email        text := lower(btrim(current_setting('chacho.correo_carlos')));
  v_user_id      uuid;
  v_meta_name    text;
  v_profile_name text;
  v_has_flag     boolean;
begin
  if v_email = '' or v_email = 'escribe-aqui-el-correo@ejemplo.com' then
    raise exception 'Escribe el correo de Carlos en el paso 0 antes de correr el script.';
  end if;

  if (select count(*) from public.roles where code in ('admin', 'barber')) <> 2 then
    raise exception 'Faltan los roles admin o barber en public.roles. ¿Están aplicadas las migraciones?';
  end if;

  select u.id, nullif(btrim(u.raw_user_meta_data ->> 'full_name'), '')
    into v_user_id, v_meta_name
  from auth.users u
  where lower(u.email) = v_email;

  if v_user_id is null then
    raise exception 'No hay una cuenta con el correo %. Créala primero en Authentication → Users.', v_email;
  end if;

  -- Perfil (normalmente ya lo creó 0012).
  insert into public.profiles (id, full_name)
  values (v_user_id, coalesce(v_meta_name, nullif(split_part(v_email, '@', 1), ''), 'Sin nombre'))
  on conflict (id) do nothing;

  update public.profiles
  set is_active = true
  where id = v_user_id and not is_active;

  select full_name into v_profile_name from public.profiles where id = v_user_id;

  -- Roles. on conflict: si ya los tiene, no se duplican.
  insert into public.profile_roles (profile_id, role_id)
  select v_user_id, r.id
  from public.roles r
  where r.code in ('admin', 'barber')
  on conflict (profile_id, role_id) do nothing;

  -- Con 0018 aplicada, un rol quitado queda inactivo: se reactiva.
  select exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profile_roles' and column_name = 'is_active'
  ) into v_has_flag;

  if v_has_flag then
    execute $sql$
      update public.profile_roles pr
      set is_active = true
      from public.roles r
      where r.id = pr.role_id
        and pr.profile_id = $1
        and r.code in ('admin', 'barber')
        and not pr.is_active
    $sql$ using v_user_id;
  end if;

  -- Ficha de barbero: se crea con 100 % (dueño) o solo se reactiva.
  insert into public.barbers (profile_id, display_name, commission_rate)
  values (v_user_id, v_profile_name, 100)
  on conflict (profile_id) do update
    set is_active = true
    where not public.barbers.is_active;

  raise notice 'Listo: % (%) tiene los roles admin y barber.', v_profile_name, v_email;
end;
$$;

-- 2. Verificación: roles de Carlos, estado del perfil y su ficha de barbero.
--    Deben salir dos filas (Administrador y Barbero) con rol_activo = true.
select u.email,
       p.full_name                                       as nombre,
       p.is_active                                       as perfil_activo,
       r.code                                            as rol,
       r.name                                            as rol_nombre,
       coalesce((to_jsonb(pr) ->> 'is_active')::boolean, true) as rol_activo,
       b.display_name                                    as nombre_en_agenda,
       b.commission_rate                                 as comision,
       b.is_active                                       as ficha_barbero_activa
from auth.users u
join public.profiles p           on p.id = u.id
left join public.profile_roles pr on pr.profile_id = p.id
left join public.roles r         on r.id = pr.role_id
left join public.barbers b       on b.profile_id = p.id
where lower(u.email) = lower(btrim(current_setting('chacho.correo_carlos')))
order by r.code;
