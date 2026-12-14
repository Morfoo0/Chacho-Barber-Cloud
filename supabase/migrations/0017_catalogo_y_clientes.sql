-- =============================================================================
-- 0017 · Catálogo por secciones, encargado, nombre completo de clientes y
--        motivos de cancelación
--
-- Decisiones del 2026-12-13, sobre lo que dejaron 0002, 0014, 0015 y 0016:
--
--   Catálogo
--     * Tabla nueva service_sections (nombre único sin distinguir mayúsculas,
--       orden, activa). Se crea la sección "Cortes" con los dos cortes.
--     * services.section_id obligatorio; services.level pasa a ser opcional (no
--       aplica a servicios que no son cortes).
--     * Una sección con servicios activos no se puede desactivar, y un servicio
--       activo no puede quedar en una sección inactiva.
--     * Leer: todo el personal activo, con o sin turno de caja.
--     * Crear, editar (también el precio) y desactivar: administrador y
--       encargado. Nadie borra desde la API.
--
--   Encargado (rol 'manager', existe desde 0002 sin permisos)
--     * Administra el catálogo.
--     * Ve la agenda de todos los barberos y busca clientes, solo lectura.
--     * No crea, modifica ni cancela citas; no registra ni edita clientes; no
--       asigna roles ni desactiva usuarios (esas tablas siguen cerradas).
--     * No lee la tabla barbers: tiene el porcentaje de comisión. Los nombres
--       para la agenda los da list_barber_names (id y nombre, nada más).
--
--   Clientes
--     * full_name lleva nombre y apellido (al menos dos palabras). NOT VALID:
--       no revisa los clientes que ya existen, pero sí toda fila nueva o
--       editada.
--
--   Cancelaciones
--     * Tabla nueva cancellation_reasons, con siete motivos. Los administran el
--       administrador y el encargado; los demás solo leen; nadie los borra.
--       Siempre queda al menos uno activo: sin motivos no se podría cancelar.
--     * La cita guarda el motivo (obligatorio, de la lista y activo) y una nota
--       (obligatoria solo con el motivo "otro", máximo 120 caracteres).
--       Sustituyen al texto libre cancellation_reason de 0004/0015.
--     * Quién y cuándo los sigue poniendo la base (guard_appointment_update).
--     * El nombre de quien canceló lo ven administrador, encargado y cajero en
--       turno. El barbero solo ve el suyo; si fue alguien más, "Otra persona".
--
--   Funciones llamables por RPC: las tres de 0015 y list_barber_names.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Secciones de servicios.
-- -----------------------------------------------------------------------------
create table public.service_sections (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (length(trim(name)) > 0),
  sort_order integer not null default 0 check (sort_order >= 0),
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

comment on table public.service_sections is
  'Secciones del catálogo de servicios (p. ej. Cortes). Se desactivan, no se borran.';
comment on column public.service_sections.sort_order is
  'Orden en que aparecen en la agenda y en el catálogo. Con empate, por nombre.';

create unique index service_sections_name_key
  on public.service_sections (lower(trim(name)));

create trigger service_sections_set_updated_at
  before update on public.service_sections
  for each row execute function public.set_updated_at();

create trigger service_sections_audit
  after insert or update or delete on public.service_sections
  for each row execute function public.audit_row();

-- Cerrada antes de abrir nada: Supabase concede todo por defecto.
alter table public.service_sections enable row level security;
revoke all on public.service_sections from anon, authenticated;

insert into public.service_sections (id, name, sort_order) values
  ('31000000-0000-4000-8000-000000000001', 'Cortes', 1);

-- -----------------------------------------------------------------------------
-- 2. services.section_id. Solo se asigna la sección de los dos cortes; si hay
--    otro servicio, no se le inventa una: la migración se detiene y lo lista.
-- -----------------------------------------------------------------------------
alter table public.services
  add column section_id uuid
  constraint services_section_id_fkey references public.service_sections (id) on delete restrict;

comment on column public.services.section_id is
  'Sección del catálogo a la que pertenece el servicio.';

update public.services
set section_id = '31000000-0000-4000-8000-000000000001'
where id in (
  '30000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000002'
);

do $$
declare
  v_list text;
begin
  select string_agg(format('"%s" (%s)', name, id), ', ' order by name) into v_list
  from public.services
  where section_id is null;

  if v_list is not null then
    raise exception 'Servicios sin sección: %. Decide su sección antes de aplicar 0017.', v_list;
  end if;
end;
$$;

alter table public.services alter column section_id set not null;

create index services_section_id_idx on public.services (section_id);

alter table public.services alter column level drop not null;

comment on column public.services.level is
  'Nivel del corte: large (Grande) o medium (Mediano). Nulo si no aplica.';

-- -----------------------------------------------------------------------------
-- 3. Un servicio activo siempre está en una sección activa. Se revisa por los
--    dos lados. FOR SHARE hace esperar a quien esté cambiando la misma sección:
--    sin él, dos personas a la vez podrían saltarse la regla.
-- -----------------------------------------------------------------------------
create or replace function public.check_section_deactivation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.is_active and not new.is_active
     and exists (select 1 from public.services s where s.section_id = new.id and s.is_active) then
    raise exception 'La sección tiene servicios activos; no se puede desactivar.'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger service_sections_check_deactivation
  before update of is_active on public.service_sections
  for each row execute function public.check_section_deactivation();

create or replace function public.check_service_section_active()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_active boolean;
begin
  if not new.is_active then
    return new;
  end if;

  select s.is_active into v_active
  from public.service_sections s
  where s.id = new.section_id
  for share;

  -- Si la sección no existe, lo rechaza la llave foránea.
  if v_active is false then
    raise exception 'La sección está inactiva; no puede tener servicios activos.'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger services_check_section_active
  before insert or update of section_id, is_active on public.services
  for each row execute function public.check_service_section_active();

revoke execute on function public.check_section_deactivation()   from public, anon, authenticated;
revoke execute on function public.check_service_section_active() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 4. Clientes: nombre y apellido. Un cliente anterior con una sola palabra se
--    conserva, pero hay que completarlo al editarlo.
-- -----------------------------------------------------------------------------
alter table public.customers
  add constraint customers_full_name_two_words_chk
  check (full_name ~ '\S\s+\S') not valid;

comment on column public.customers.full_name is
  'Nombre y apellido: al menos dos palabras desde 0017 (NOT VALID: no revisa los clientes anteriores).';

-- -----------------------------------------------------------------------------
-- 5. Rol encargado.
-- -----------------------------------------------------------------------------
update public.roles
set description = 'Administra el catálogo y los motivos de cancelación; consulta la agenda completa y los clientes. No modifica citas ni usuarios.'
where code = 'manager';

-- -----------------------------------------------------------------------------
-- 6. Funciones de apoyo (esquema private; mismas reglas que en 0013). Un perfil
--    inactivo no tiene roles (has_role), así que todas responden falso.
-- -----------------------------------------------------------------------------
-- Personal activo: cualquiera de los cuatro roles, con o sin turno.
create or replace function private.is_active_staff()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.current_has_role('admin')
      or private.current_has_role('manager')
      or private.current_has_role('cashier')
      or private.current_has_role('barber');
$$;

-- Quién crea, edita y desactiva secciones, servicios y motivos de cancelación.
create or replace function private.can_manage_catalog()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.current_has_role('admin') or private.current_has_role('manager');
$$;

-- Quién ve la agenda de todos. Ver no es modificar: para eso sigue
-- can_manage_appointments() (0015), que no incluye al encargado.
create or replace function private.can_view_all_appointments()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.can_manage_appointments() or private.current_has_role('manager');
$$;

revoke execute on function private.is_active_staff()           from public, anon;
revoke execute on function private.can_manage_catalog()        from public, anon;
revoke execute on function private.can_view_all_appointments() from public, anon;
grant execute on function private.is_active_staff()           to authenticated;
grant execute on function private.can_manage_catalog()        to authenticated;
grant execute on function private.can_view_all_appointments() to authenticated;

-- -----------------------------------------------------------------------------
-- 7. Privilegios y políticas del catálogo. Escritura por columna: ni el id ni
--    las fechas se envían desde la API. Sin DELETE para nadie.
-- -----------------------------------------------------------------------------
grant select on public.service_sections to authenticated;
grant insert (name, sort_order, is_active), update (name, sort_order, is_active)
  on public.service_sections to authenticated;

grant insert (name, section_id, level, price, duration_minutes, is_active),
      update (name, section_id, level, price, duration_minutes, is_active)
  on public.services to authenticated;

create policy service_sections_select_staff on public.service_sections
  for select to authenticated
  using (private.is_active_staff());

create policy service_sections_insert_catalog on public.service_sections
  for insert to authenticated
  with check (private.can_manage_catalog());

create policy service_sections_update_catalog on public.service_sections
  for update to authenticated
  using (private.can_manage_catalog())
  with check (private.can_manage_catalog());

drop policy services_select_staff on public.services;
create policy services_select_staff on public.services
  for select to authenticated
  using (private.is_active_staff());

create policy services_insert_catalog on public.services
  for insert to authenticated
  with check (private.can_manage_catalog());

create policy services_update_catalog on public.services
  for update to authenticated
  using (private.can_manage_catalog())
  with check (private.can_manage_catalog());

-- -----------------------------------------------------------------------------
-- 8. Encargado: agenda completa y clientes, solo lectura. Los servicios de cada
--    cita se ven si se ve la cita (appointment_services_select, 0013).
-- -----------------------------------------------------------------------------
drop policy appointments_select on public.appointments;
create policy appointments_select on public.appointments
  for select to authenticated
  using (private.can_view_all_appointments() or barber_id = private.current_barber_id());

-- barbers_select_staff (0015) se conserva tal cual: el encargado no lee la tabla
-- porque incluye commission_rate. Para los nombres, ver la sección 12.

drop policy customers_select_staff on public.customers;
create policy customers_select_staff on public.customers
  for select to authenticated
  using (
    private.can_use_appointments()
    or private.current_has_role('cashier')
    or private.current_has_role('admin')
    or private.current_has_role('manager')
  );

-- -----------------------------------------------------------------------------
-- 9. Motivos de cancelación.
-- -----------------------------------------------------------------------------
create table public.cancellation_reasons (
  id         uuid primary key default gen_random_uuid(),
  code       text not null unique check (code ~ '^[a-z0-9_]+$'),
  name       text not null check (length(trim(name)) > 0),
  sort_order integer not null default 0 check (sort_order >= 0),
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

comment on table public.cancellation_reasons is
  'Motivos para cancelar una cita. Se desactivan, no se borran.';
comment on column public.cancellation_reasons.code is
  'Código estable; no se edita desde la API. Con "otro", la cita exige una nota.';

create unique index cancellation_reasons_name_key
  on public.cancellation_reasons (lower(trim(name)));

create trigger cancellation_reasons_set_updated_at
  before update on public.cancellation_reasons
  for each row execute function public.set_updated_at();

create trigger cancellation_reasons_audit
  after insert or update or delete on public.cancellation_reasons
  for each row execute function public.audit_row();

alter table public.cancellation_reasons enable row level security;
revoke all on public.cancellation_reasons from anon, authenticated;

insert into public.cancellation_reasons (id, code, name, sort_order) values
  ('32000000-0000-4000-8000-000000000001', 'reprogramado',          'El cliente reprogramó', 1),
  ('32000000-0000-4000-8000-000000000002', 'no_show',               'El cliente no llegó', 2),
  ('32000000-0000-4000-8000-000000000003', 'cancelo_aviso',         'El cliente canceló por WhatsApp o teléfono', 3),
  ('32000000-0000-4000-8000-000000000004', 'barbero_no_disponible', 'El barbero no está disponible', 4),
  ('32000000-0000-4000-8000-000000000005', 'barberia_no_atiende',   'La barbería no pudo atender', 5),
  ('32000000-0000-4000-8000-000000000006', 'duplicada',             'Cita duplicada o registrada por error', 6),
  ('32000000-0000-4000-8000-000000000007', 'otro',                  'Otro', 7);

-- Siempre queda al menos un motivo activo. El candado dura hasta el fin de la
-- transacción: quien desactiva a la vez otro motivo espera, y al contar ya ve el
-- cambio anterior (READ COMMITTED, el que usa la API). Un trigger diferido sin
-- candado no bastaría: al contar, ninguna de las dos vería el cambio de la otra.
-- Es por fila para no revisar, ni bloquear, los UPDATE que no cambian nada.
-- Sin trigger de borrado: nadie tiene DELETE desde la API.
create or replace function public.check_active_cancellation_reason()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('public.cancellation_reasons', 0));

  if not exists (select 1 from public.cancellation_reasons r where r.is_active) then
    raise exception 'Debe quedar al menos un motivo de cancelación activo.'
      using errcode = '23514';
  end if;
  return null;
end;
$$;

create trigger cancellation_reasons_check_active
  after insert or update on public.cancellation_reasons
  for each row when (not new.is_active)
  execute function public.check_active_cancellation_reason();

revoke execute on function public.check_active_cancellation_reason() from public, anon, authenticated;

-- El código se elige al crear y no se modifica: la regla de la nota depende de él.
grant select on public.cancellation_reasons to authenticated;
grant insert (code, name, sort_order, is_active), update (name, sort_order, is_active)
  on public.cancellation_reasons to authenticated;

create policy cancellation_reasons_select_staff on public.cancellation_reasons
  for select to authenticated
  using (private.is_active_staff());

create policy cancellation_reasons_insert_catalog on public.cancellation_reasons
  for insert to authenticated
  with check (private.can_manage_catalog());

create policy cancellation_reasons_update_catalog on public.cancellation_reasons
  for update to authenticated
  using (private.can_manage_catalog())
  with check (private.can_manage_catalog());

-- -----------------------------------------------------------------------------
-- 10. La cita guarda el motivo de la lista y una nota, en vez del texto libre.
-- -----------------------------------------------------------------------------
alter table public.appointments
  add column cancellation_reason_id uuid
    constraint appointments_cancellation_reason_id_fkey
    references public.cancellation_reasons (id) on delete restrict,
  add column cancellation_note text;

-- Citas ya canceladas: motivo "otro" y su texto como nota. Si alguno no cabe, no
-- se recorta: la migración se detiene y lista las citas.
do $$
declare
  v_list text;
begin
  select string_agg(id::text, ', ') into v_list
  from public.appointments
  where status = 'cancelled' and length(trim(cancellation_reason)) > 120;

  if v_list is not null then
    raise exception 'Citas canceladas con un motivo de más de 120 caracteres: %. Acórtalo antes de aplicar 0017.', v_list;
  end if;
end;
$$;

update public.appointments
set cancellation_reason_id = '32000000-0000-4000-8000-000000000007',
    cancellation_note      = trim(cancellation_reason)
where status = 'cancelled';

-- Las políticas de alta mencionan la columna anterior: se rehacen igual que en
-- 0015, con las dos columnas nuevas.
drop policy appointments_insert_cashier_or_admin on public.appointments;
drop policy appointments_insert_barber_own on public.appointments;

-- Con la columna se va su CHECK appointments_cancellation_reason_chk (0015).
alter table public.appointments drop column cancellation_reason;

alter table public.appointments
  add constraint appointments_cancellation_reason_chk check (
    (status = 'cancelled') = (cancellation_reason_id is not null)
  ),
  add constraint appointments_cancellation_note_chk check (
    cancellation_note is null or (status = 'cancelled' and length(cancellation_note) <= 120)
  );

create index appointments_cancellation_reason_id_idx
  on public.appointments (cancellation_reason_id);

comment on column public.appointments.cancellation_reason_id is
  'Motivo de la cancelación. Obligatorio si está cancelada; debe estar activo al cancelar.';
comment on column public.appointments.cancellation_note is
  'Nota de la cancelación, máximo 120 caracteres. Obligatoria si el motivo es "otro".';

create policy appointments_insert_cashier_or_admin on public.appointments
  for insert to authenticated
  with check (
    private.can_manage_appointments()
    and created_by = (select auth.uid())
    and status = case when is_walk_in then 'in_progress' else 'scheduled' end
    and cancelled_at is null and cancelled_by is null
    and cancellation_reason_id is null and cancellation_note is null
    and updated_by is null
  );

create policy appointments_insert_barber_own on public.appointments
  for insert to authenticated
  with check (
    barber_id = private.current_barber_id()
    and created_by = (select auth.uid())
    and status = 'scheduled'
    and not is_walk_in
    and cancelled_at is null and cancelled_by is null
    and cancellation_reason_id is null and cancellation_note is null
    and updated_by is null
  );

-- Quién y cuándo siguen sin poder enviarse (0015).
grant update (cancellation_reason_id, cancellation_note) on public.appointments to authenticated;

-- Lo que un CHECK no puede revisar, porque está en otra tabla: que el motivo
-- exista y esté activo, y que "otro" lleve nota. Sin motivo lo rechaza el CHECK.
-- Un motivo que se desactiva después no afecta a las citas ya canceladas.
create or replace function public.check_appointment_cancellation()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_code   text;
  v_active boolean;
begin
  -- Una nota en blanco no es una nota.
  new.cancellation_note := nullif(btrim(new.cancellation_note, E' \t\r\n'), '');

  if new.status <> 'cancelled' or new.cancellation_reason_id is null then
    return new;
  end if;

  select r.code, r.is_active into v_code, v_active
  from public.cancellation_reasons r
  where r.id = new.cancellation_reason_id;

  if v_code is null then
    raise exception 'El motivo de cancelación no existe.' using errcode = '23514';
  end if;

  if not v_active
     and (tg_op = 'INSERT'
       or old.status <> 'cancelled'
       or new.cancellation_reason_id is distinct from old.cancellation_reason_id) then
    raise exception 'El motivo de cancelación está inactivo.' using errcode = '23514';
  end if;

  if v_code = 'otro' and new.cancellation_note is null then
    raise exception 'El motivo "otro" necesita una nota.' using errcode = '23514';
  end if;

  return new;
end;
$$;

create trigger appointments_check_cancellation
  before insert or update on public.appointments
  for each row execute function public.check_appointment_cancellation();

revoke execute on function public.check_appointment_cancellation() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 11. Quién canceló. Misma función de 0015 (SECURITY DEFINER, valida el rol por
--     dentro), con dos cambios: incluye al encargado y responde al barbero solo
--     sobre las citas de su agenda, sin revelarle el nombre de nadie más.
-- -----------------------------------------------------------------------------
create or replace function public.list_appointment_cancellers(p_appointment_ids uuid[])
returns table (appointment_id uuid, cancelled_by_name text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_view_all  boolean := coalesce(private.can_view_all_appointments(), false);
  v_barber_id uuid    := private.current_barber_id();
begin
  if not v_view_all and v_barber_id is null then
    raise exception 'No tienes permiso para ver quién canceló una cita.'
      using errcode = '42501';
  end if;

  return query
    select a.id,
           case when v_view_all or a.cancelled_by = (select auth.uid())
                then p.full_name
                else 'Otra persona'
           end
    from public.appointments a
    join public.profiles p on p.id = a.cancelled_by
    where a.id = any (p_appointment_ids)
      and a.status = 'cancelled'
      and (v_view_all or a.barber_id = v_barber_id);
end;
$$;

comment on function public.list_appointment_cancellers(uuid[]) is
  'RPC (SECURITY DEFINER): quién canceló cada cita. Administrador, encargado y cajero en turno ven el nombre; el barbero, solo el suyo ("Otra persona" si fue alguien más).';

-- -----------------------------------------------------------------------------
-- 12. Nombres de los barberos para la agenda, sin abrir la tabla barbers.
--     Sin argumento: los activos. Con ids: esos, aunque estén inactivos (pueden
--     tener citas en fechas pasadas). El barbero solo recibe el suyo.
-- -----------------------------------------------------------------------------
create or replace function public.list_barber_names(p_barber_ids uuid[] default null)
returns table (barber_id uuid, display_name text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_view_all  boolean := coalesce(private.can_view_all_appointments(), false);
  v_barber_id uuid    := private.current_barber_id();
begin
  if not v_view_all and v_barber_id is null then
    raise exception 'No tienes permiso para ver a los barberos.' using errcode = '42501';
  end if;

  return query
    select b.id, b.display_name
    from public.barbers b
    where (case when p_barber_ids is null then b.is_active else b.id = any (p_barber_ids) end)
      and (v_view_all or b.id = v_barber_id)
    order by b.display_name;
end;
$$;

comment on function public.list_barber_names(uuid[]) is
  'RPC (SECURITY DEFINER): id y nombre visible de los barberos, sin el porcentaje de comisión. El barbero solo recibe el suyo.';

revoke execute on function public.list_barber_names(uuid[]) from public, anon, authenticated;
grant execute on function public.list_barber_names(uuid[]) to authenticated;

-- -----------------------------------------------------------------------------
-- 13. Comprobaciones: la migración se detiene si algo quedó abierto de más.
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
  r      record;
begin
  -- anon sigue sin ningún privilegio sobre tablas ni vistas de public.
  select string_agg(c.relname, ', ') into v_list
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'v')
    and (has_table_privilege('anon', c.oid, 'select, insert, update, delete, truncate, references, trigger')
      or has_any_column_privilege('anon', c.oid, 'select, insert, update, references'));
  if v_list is not null then
    raise exception 'anon tiene privilegios sobre: %', v_list;
  end if;

  -- Sin escritura de tabla completa ni borrado, y solo estas columnas. (El alta
  -- de citas es de tabla completa desde 0013; la limitan sus políticas.)
  for r in
    select *
    from (values
      ('public.service_sections',     'insert', 'is_active, name, sort_order'),
      ('public.service_sections',     'update', 'is_active, name, sort_order'),
      ('public.services',             'insert', 'duration_minutes, is_active, level, name, price, section_id'),
      ('public.services',             'update', 'duration_minutes, is_active, level, name, price, section_id'),
      ('public.cancellation_reasons', 'insert', 'code, is_active, name, sort_order'),
      ('public.cancellation_reasons', 'update', 'is_active, name, sort_order'),
      ('public.appointments',         'update', 'barber_id, cancellation_note, cancellation_reason_id, customer_id, ends_at, notes, scheduled_at, status')
    ) as t(tabla, privilegio, columnas)
  loop
    if has_table_privilege('authenticated', r.tabla, r.privilegio || ', delete, truncate') then
      raise exception 'authenticated no debe poder borrar ni escribir todas las columnas de %.', r.tabla;
    end if;

    select string_agg(a.attname, ', ' order by a.attname) into v_list
    from pg_attribute a
    where a.attrelid = r.tabla::regclass and a.attnum > 0 and not a.attisdropped
      and has_column_privilege('authenticated', a.attrelid, a.attnum, r.privilegio);
    if v_list is distinct from r.columnas then
      raise exception '% de % debe ser solo %; quedó: %', r.privilegio, r.tabla, r.columnas, v_list;
    end if;
  end loop;

  -- Políticas exactas de las tablas que cambian (las políticas se suman: una de
  -- más abriría la tabla).
  for r in
    select *
    from (values
      ('service_sections', 'service_sections_insert_catalog, service_sections_select_staff, service_sections_update_catalog'),
      ('cancellation_reasons', 'cancellation_reasons_insert_catalog, cancellation_reasons_select_staff, cancellation_reasons_update_catalog'),
      ('services', 'services_insert_catalog, services_select_staff, services_update_catalog'),
      ('barbers', 'barbers_select_staff'),
      ('customers', 'customers_insert_staff, customers_select_staff, customers_update_cashier_or_admin'),
      ('appointments', 'appointments_cancel_barber_own, appointments_insert_barber_own, appointments_insert_cashier_or_admin, appointments_select, appointments_update_cashier_or_admin')
    ) as t(tabla, politicas)
  loop
    select string_agg(policyname, ', ' order by policyname) into v_list
    from pg_policies
    where schemaname = 'public' and tablename = r.tabla;
    if v_list is distinct from r.politicas then
      raise exception 'Políticas de % inesperadas: %', r.tabla, v_list;
    end if;
  end loop;

  select string_agg(relname, ', ') into v_list
  from pg_class
  where oid in ('public.service_sections'::regclass, 'public.cancellation_reasons'::regclass)
    and not relrowsecurity;
  if v_list is not null then
    raise exception 'Tablas sin RLS: %', v_list;
  end if;

  -- Cuentas y roles siguen cerrados: nadie los escribe desde la API.
  select string_agg(t, ', ') into v_list
  from unnest(array['profiles', 'profile_roles', 'roles', 'barbers']) as t
  where has_table_privilege('authenticated', format('public.%I', t), 'insert, update, delete')
     or has_any_column_privilege('authenticated', format('public.%I', t), 'insert, update');
  if v_list is not null then
    raise exception 'authenticated no debe poder escribir en: %', v_list;
  end if;

  -- Funciones de public: las tres RPC de 0015 y list_barber_names, solo con sesión.
  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute');
  if v_list is not null then
    raise exception 'Funciones de public ejecutables por anon: %', v_list;
  end if;

  select string_agg(p.proname, ', ' order by p.proname) into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute');
  if v_list is distinct from 'create_appointment, list_appointment_cancellers, list_barber_names, update_appointment' then
    raise exception 'Funciones de public ejecutables por authenticated: %', v_list;
  end if;

  -- Las que se saltan el RLS son las dos que validan el rol por dentro, y todas
  -- tienen search_path vacío.
  select string_agg(p.proname, ', ' order by p.proname) into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prosecdef
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_list is distinct from 'list_appointment_cancellers, list_barber_names' then
    raise exception 'RPC con SECURITY DEFINER: %', v_list;
  end if;

  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and not coalesce(p.proconfig, '{}') @> array['search_path=""'];
  if v_list is not null then
    raise exception 'Funciones de public sin search_path vacío: %', v_list;
  end if;

  -- Funciones de private: SECURITY DEFINER, search_path fijo y sin anon.
  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private'
    and (not p.prosecdef
      or has_function_privilege('anon', p.oid, 'execute')
      or not exists (
        select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%'
      ));
  if v_list is not null then
    raise exception 'Funciones de private mal configuradas: %', v_list;
  end if;

  -- El encargado existe: sin él, la mitad de esta migración no tendría efecto.
  if not exists (select 1 from public.roles where code = 'manager') then
    raise exception 'Falta el rol manager (lo crea 0002).';
  end if;
end;
$$;
