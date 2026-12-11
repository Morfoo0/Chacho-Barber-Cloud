-- =============================================================================
-- 0012 · Perfil automático al crear un usuario en Supabase Auth
--
-- Cuando se crea una cuenta en auth.users (desde el panel de Auth), se crea su
-- fila en public.profiles con el mismo id. No asigna roles: el administrador
-- los asigna en profile_roles (sin rol, la persona no tendrá permisos cuando
-- existan las políticas del Sprint 6).
--
-- Nombre del perfil (profiles.full_name es obligatorio):
--   1. raw_user_meta_data->>'full_name', si se capturó al crear el usuario;
--   2. si no, la parte del correo antes de la "@";
--   3. si tampoco hay correo, 'Sin nombre'.
-- Se puede corregir después en profiles.
-- =============================================================================

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
-- SECURITY DEFINER: corre como el dueño de la función (postgres) para poder
-- escribir en public.profiles, que tiene RLS y privilegios revocados (0011).
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name)
  values (
    new.id,
    coalesce(
      nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
      nullif(split_part(coalesce(new.email, ''), '@', 1), ''),
      'Sin nombre'
    )
  )
  -- Si el perfil ya existe (p. ej. lo creó seed.sql), no se toca.
  on conflict (id) do nothing;

  return new;
end;
$$;

comment on function public.handle_new_auth_user() is
  'Trigger AFTER INSERT en auth.users: crea la fila en public.profiles.';

-- Igual que las demás funciones (0011): nadie la llama desde la API.
revoke execute on function public.handle_new_auth_user() from public, anon, authenticated;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();
