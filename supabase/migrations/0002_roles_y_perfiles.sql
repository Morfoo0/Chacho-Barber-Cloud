-- =============================================================================
-- 0002 · Autenticación y personal: roles, profiles, profile_roles
-- =============================================================================

-- -----------------------------------------------------------------------------
-- roles: catálogo de roles de acceso.
-- -----------------------------------------------------------------------------
create table public.roles (
  id          uuid primary key default gen_random_uuid(),
  code        text not null unique check (code ~ '^[a-z_]+$'),
  name        text not null check (length(trim(name)) > 0),
  description text,
  created_at  timestamptz not null default now()
);

comment on table public.roles is
  'Catálogo de roles de acceso. Lista propuesta; definitiva pendiente de P30.';

-- PENDIENTE P30: la lista definitiva de roles y los permisos del encargado
-- (manager) no están confirmados. Se cargan los cuatro roles propuestos para
-- que la base funcione; se ajustan con una migración cuando se resuelva P30.
insert into public.roles (code, name, description) values
  ('admin',   'Administrador', 'Administra el sistema. Lo tiene el dueño (P5).'),
  ('manager', 'Encargado',     'Permisos pendientes de definir (P30).'),
  ('cashier', 'Cajero',        'Opera la caja durante su turno.'),
  ('barber',  'Barbero',       'Crea y elimina citas; recibe comisión.');

-- -----------------------------------------------------------------------------
-- profiles: persona del equipo. Relación 1:1 con auth.users de Supabase Auth:
-- profiles.id ES el id del usuario de Auth. Para dar de alta a alguien se crea
-- primero el usuario en Auth y luego su perfil con el mismo id.
-- -----------------------------------------------------------------------------
create table public.profiles (
  id         uuid primary key references auth.users (id) on delete restrict,
  full_name  text not null check (length(trim(full_name)) > 0),
  phone      char(10) check (phone ~ '^[0-9]{10}$'),
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

comment on table public.profiles is
  'Persona del equipo. id = auth.users.id. Los roles están en profile_roles.';

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();

-- -----------------------------------------------------------------------------
-- profile_roles: una persona puede tener varios roles (P5: el dueño es
-- administrador y barbero).
-- -----------------------------------------------------------------------------
create table public.profile_roles (
  id         uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles (id) on delete restrict,
  role_id    uuid not null references public.roles (id) on delete restrict,
  -- Nulo solo para el primer administrador (arranque del sistema).
  created_by uuid references public.profiles (id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (profile_id, role_id)
);

create index profile_roles_role_id_idx on public.profile_roles (role_id);

comment on table public.profile_roles is
  'Roles de cada persona (N:M entre profiles y roles).';

-- -----------------------------------------------------------------------------
-- has_role: ¿el perfil activo tiene el rol indicado? La usan los triggers de
-- validación y la usarán las políticas RLS del Sprint 6.
-- -----------------------------------------------------------------------------
create or replace function public.has_role(p_profile_id uuid, p_role_code text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1
    from public.profile_roles pr
    join public.roles r    on r.id = pr.role_id
    join public.profiles p on p.id = pr.profile_id
    where pr.profile_id = p_profile_id
      and r.code = p_role_code
      and p.is_active
  );
$$;

comment on function public.has_role(uuid, text) is
  'true si el perfil está activo y tiene el rol con ese código.';
