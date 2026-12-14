-- =============================================================================
-- 0015 · Agenda (Sprint 8)
--
-- Cambios de este sprint, sobre lo que dejaron 0004, 0013 y 0014:
--
--   Servicios
--     * services.duration_minutes (entero > 0). Los dos cortes: 40 minutos.
--
--   Citas
--     * Horario RESERVADO: scheduled_at (inicio) y ends_at (fin). Es lo que
--       ocupa el lugar del barbero y lo que se valida contra traslapes.
--     * Hora REAL: started_at y finished_at. La pone la base al iniciar y al
--       terminar; no se puede enviar desde la API.
--     * Si una cita empieza tarde, la reserva NO se mueve sola (ni la suya ni
--       la de la siguiente): la agenda lo muestra como conflicto.
--     * Walk-in (sin cita): is_walk_in. Nace en curso, con la hora de la base.
--       Es el único caso en que el cliente es opcional (P8).
--     * Estados: scheduled → in_progress → completed → paid; y cancelled.
--     * Motivo de cancelación obligatorio para todos (P3 sigue pendiente).
--     * Traslape: restricción EXCLUDE (btree_gist, ya instalada en 0001), no
--       un trigger: también protege cuando dos personas guardan a la vez.
--     * is_outside_hours: columna generada a partir de la hora de inicio real
--       (o de la reservada, si aún no empieza), en America/Mazatlan.
--       PENDIENTE P34: es la regla de la AGENDA, no la de comisiones.
--
--   Permisos
--     * El administrador (rol 'admin', hoy el dueño) ve, crea, modifica,
--       reasigna y cancela citas, igual que el cajero en turno.
--     * El barbero no cambia: ve su agenda, crea citas para sí mismo y solo
--       cancela las que él creó y siguen programadas.
--     * UPDATE de appointments pasa a ser por columna: cancelled_at,
--       cancelled_by y la hora real no se pueden enviar desde la API.
--     * El barbero solo lee su propia ficha de barbers (antes, todas).
--     * Quién canceló: cajero en turno y administrador ven el nombre; el barbero
--       ve cuándo se cancelaron las citas de su agenda, sin nombres ajenos.
--
--   Funciones llamables por RPC (las primeras de public):
--     * create_appointment y update_appointment, SECURITY INVOKER: se ejecutan
--       con los permisos de quien llama, así que RLS, privilegios y triggers
--       aplican igual.
--     * list_appointment_cancellers, SECURITY DEFINER: es la única que lee algo
--       que quien llama no puede leer (el nombre en profiles). Valida el rol.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. services.duration_minutes. Si hay un servicio que no es uno de los dos
--    cortes, no se le inventa una duración: la migración se detiene y lo lista.
-- -----------------------------------------------------------------------------
alter table public.services
  add column duration_minutes integer
  constraint services_duration_minutes_chk check (duration_minutes > 0);

comment on column public.services.duration_minutes is
  'Duración en minutos. Con ella se calcula el fin reservado de la cita.';

update public.services
set duration_minutes = 40
where id in (
  '30000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000002'
);

do $$
declare
  v_list text;
begin
  select string_agg(format('"%s" (%s)', name, id), ', ') into v_list
  from public.services
  where duration_minutes is null;

  if v_list is not null then
    raise exception 'Servicios sin duración: %. Decide su duración antes de aplicar 0015.', v_list;
  end if;
end;
$$;

alter table public.services alter column duration_minutes set not null;

-- -----------------------------------------------------------------------------
-- 2. Revisión previa de las citas existentes. Se DETIENE (no corrige nada a la
--    fuerza) si no hay forma de conocer un dato obligatorio.
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
begin
  select string_agg(a.id::text, ', ') into v_list
  from public.appointments a
  where not exists (
    select 1 from public.appointment_services s where s.appointment_id = a.id
  );
  if v_list is not null then
    raise exception 'Citas sin servicios (no se puede calcular su fin): %. Revísalas antes de aplicar 0015.', v_list;
  end if;

  select string_agg(id::text, ', ') into v_list
  from public.appointments
  where status = 'completed';
  if v_list is not null then
    raise exception 'Citas terminadas sin hora real de inicio y fin: %. Revísalas antes de aplicar 0015.', v_list;
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Columnas nuevas de appointments.
-- -----------------------------------------------------------------------------
alter table public.appointments
  add column ends_at     timestamptz,
  add column is_walk_in  boolean not null default false,
  add column started_at  timestamptz,
  add column finished_at timestamptz;

-- Citas que ya existían: fin = inicio + duración de sus servicios.
update public.appointments a
set ends_at = a.scheduled_at + make_interval(mins => (
  select sum(s.duration_minutes)::int
  from public.appointment_services aps
  join public.services s on s.id = aps.service_id
  where aps.appointment_id = a.id
));

alter table public.appointments alter column ends_at set not null;

-- Las cancelaciones anteriores podían no tener motivo; ahora es obligatorio.
update public.appointments
set cancellation_reason = 'Sin motivo registrado (cancelada antes de la migración 0015)'
where status = 'cancelled'
  and coalesce(length(trim(cancellation_reason)), 0) = 0;

-- Fuera de horario. Horario de la cuadrícula, hora de America/Mazatlan (P24):
-- lunes a sábado de 08:00 a 20:00; domingo de 10:00 a 15:00. Cuenta la hora de
-- INICIO: la real si ya empezó; si no, la reservada. A la hora de cierre en
-- punto ya es fuera de horario. No impide agendar ni atender.
alter table public.appointments
  add column is_outside_hours boolean not null generated always as (
    case
      when extract(isodow from (coalesce(started_at, scheduled_at) at time zone 'America/Mazatlan')) = 7
        then (coalesce(started_at, scheduled_at) at time zone 'America/Mazatlan')::time < time '10:00'
          or (coalesce(started_at, scheduled_at) at time zone 'America/Mazatlan')::time >= time '15:00'
      else (coalesce(started_at, scheduled_at) at time zone 'America/Mazatlan')::time < time '08:00'
        or (coalesce(started_at, scheduled_at) at time zone 'America/Mazatlan')::time >= time '20:00'
    end
  ) stored;

comment on column public.appointments.scheduled_at is
  'Inicio reservado. En un walk-in es la hora en que se registró.';
comment on column public.appointments.ends_at is
  'Fin reservado: inicio + duración de los servicios. Se recorta si la cita termina antes; nunca se alarga sola.';
comment on column public.appointments.started_at is
  'Hora real de inicio. La pone la base.';
comment on column public.appointments.finished_at is
  'Hora real de fin. La pone la base.';
comment on column public.appointments.is_walk_in is
  'Cliente sin cita. Único caso en que customer_id puede ser nulo (P8).';
comment on column public.appointments.is_outside_hours is
  'Calculada: inicio (real o reservado) fuera del horario de la cuadrícula. PENDIENTE P34: no es la regla de comisiones.';

-- -----------------------------------------------------------------------------
-- 4. Restricciones de appointments.
-- -----------------------------------------------------------------------------
alter table public.appointments alter column customer_id drop not null;

alter table public.appointments
  drop constraint appointments_status_check,
  add constraint appointments_status_check check (
    status in ('scheduled', 'in_progress', 'completed', 'paid', 'cancelled')
  ),
  add constraint appointments_customer_chk check (is_walk_in or customer_id is not null),
  add constraint appointments_range_chk check (ends_at > scheduled_at),
  -- La hora real corresponde al estado.
  add constraint appointments_real_times_chk check (
    case status
      when 'scheduled'   then started_at is null and finished_at is null
      when 'in_progress' then started_at is not null and finished_at is null
      when 'cancelled'   then finished_at is null
      else started_at is not null and finished_at is not null and finished_at >= started_at
    end
  ),
  -- (coalesce evita que un NULL haga pasar el CHECK.)
  add constraint appointments_cancellation_reason_chk check (
    status <> 'cancelled' or coalesce(length(trim(cancellation_reason)), 0) > 0
  );

-- Traslapes que ya existían: se listan en vez de dar un error genérico.
do $$
declare
  v_list text;
begin
  select string_agg(format('%s con %s', a.id, b.id), '; ') into v_list
  from public.appointments a
  join public.appointments b
    on b.barber_id = a.barber_id
   and b.id > a.id
   and tstzrange(a.scheduled_at, a.ends_at, '[)') && tstzrange(b.scheduled_at, b.ends_at, '[)')
  where a.status <> 'cancelled' and b.status <> 'cancelled';

  if v_list is not null then
    raise exception 'Hay citas traslapadas del mismo barbero: %. Revísalas antes de aplicar 0015.', v_list;
  end if;
end;
$$;

-- Ningún barbero tiene dos reservas traslapadas, salvo canceladas. El rango
-- '[)' permite citas seguidas (10:00–10:40 y 10:40–11:20). Error: 23P01.
alter table public.appointments
  add constraint appointments_no_overlap exclude using gist (
    barber_id extensions.gist_uuid_ops with =,
    tstzrange(scheduled_at, ends_at, '[)') with &&
  ) where (status <> 'cancelled');

-- -----------------------------------------------------------------------------
-- 5. Funciones de apoyo (esquema private; mismas reglas que en 0013).
-- -----------------------------------------------------------------------------
-- Quién administra la agenda completa: cajero en turno o administrador.
create or replace function private.can_manage_appointments()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_cashier_on_shift() or private.current_has_role('admin');
$$;

-- Los servicios de una cita se corrigen hasta antes de cobrarla o cancelarla.
create or replace function private.appointment_services_editable(p_appointment_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.can_manage_appointments()
     and exists (
       select 1
       from public.appointments a
       where a.id = p_appointment_id
         and a.status not in ('paid', 'cancelled')
     );
$$;

revoke execute on function private.can_manage_appointments()           from public, anon;
revoke execute on function private.appointment_services_editable(uuid) from public, anon;
grant execute on function private.can_manage_appointments()           to authenticated;
grant execute on function private.appointment_services_editable(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- 6. Triggers de appointments. Los BEFORE UPDATE corren en orden alfabético:
--    appointments_apply_status → appointments_guard_update → ..._set_updated_at.
-- -----------------------------------------------------------------------------

-- 6.1 Consistencia, para cualquier rol: transiciones, hora real y fin reservado.
create or replace function public.apply_appointment_status()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status is distinct from old.status then
    if not (
         (old.status = 'scheduled'   and new.status in ('in_progress', 'cancelled'))
      or (old.status = 'in_progress' and new.status in ('completed', 'cancelled'))
      or (old.status = 'completed'   and new.status = 'paid')
    ) then
      raise exception 'Cambio de estado no permitido en cita: % → %.', old.status, new.status
        using errcode = '23514';
    end if;

    if new.status = 'in_progress' then
      new.started_at := coalesce(new.started_at, now());
    elsif new.status = 'completed' then
      new.finished_at := coalesce(new.finished_at, now());
      -- Terminó antes: se libera el resto de la reserva. Si terminó tarde, la
      -- reserva no se alarga (la agenda muestra el conflicto con la siguiente).
      if new.finished_at > new.scheduled_at and new.finished_at < new.ends_at then
        new.ends_at := new.finished_at;
      end if;
    end if;
  end if;

  return new;
end;
$$;

create trigger appointments_apply_status
  before update on public.appointments
  for each row execute function public.apply_appointment_status();

-- 6.2 Walk-in desde la API: nace en curso y con la hora de la base. Lo que se
--     envíe como hora solo sirve para conocer la duración. Quién puede
--     registrarlo lo deciden las políticas.
create or replace function public.guard_appointment_insert()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user not in ('anon', 'authenticated') then
    return new;
  end if;

  if new.is_walk_in then
    new.status       := 'in_progress';
    new.ends_at      := now() + (new.ends_at - new.scheduled_at);
    new.scheduled_at := now();
    new.started_at   := now();
  end if;

  return new;
end;
$$;

create trigger appointments_guard_insert
  before insert on public.appointments
  for each row execute function public.guard_appointment_insert();

-- 6.3 Cambios desde la API. Reemplaza la versión de 0013:
--     * el administrador modifica igual que el cajero en turno;
--     * una cita cobrada o cancelada ya no cambia;
--     * 'paid' no se marca a mano: lo hará el cobro del ticket (T3);
--     * la hora reservada solo cambia mientras la cita está programada;
--     * el barbero tampoco puede tocar el fin reservado al cancelar.
create or replace function public.guard_appointment_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user not in ('anon', 'authenticated') then
    return new;
  end if;

  -- Nadie (ni el cajero) cambia quién creó la cita, cuándo ni de qué tipo es.
  if (new.id, new.created_by, new.created_at, new.is_walk_in)
     is distinct from
     (old.id, old.created_by, old.created_at, old.is_walk_in) then
    raise exception 'No se puede cambiar quién creó la cita, cuándo ni si fue sin cita.'
      using errcode = '42501';
  end if;

  if old.status in ('paid', 'cancelled') then
    raise exception 'Una cita cobrada o cancelada ya no se modifica.'
      using errcode = '23514';
  end if;

  if new.status = 'paid' then
    raise exception 'La cita queda cobrada al cobrar su ticket, no a mano.'
      using errcode = '42501';
  end if;

  new.updated_by := (select auth.uid());

  if new.status = 'cancelled' then
    new.cancelled_by := (select auth.uid());
    new.cancelled_at := now();
  end if;

  if private.can_manage_appointments() then
    if old.status <> 'scheduled' and new.scheduled_at is distinct from old.scheduled_at then
      raise exception 'La hora reservada solo se cambia mientras la cita está programada.'
        using errcode = '23514';
    end if;
    return new;
  end if;

  if old.status <> 'scheduled'
     or new.status <> 'cancelled'
     or (new.customer_id, new.barber_id, new.scheduled_at, new.ends_at, new.notes)
        is distinct from
        (old.customer_id, old.barber_id, old.scheduled_at, old.ends_at, old.notes)
  then
    raise exception 'El barbero solo puede cancelar la cita; no puede modificarla.'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

revoke execute on function public.apply_appointment_status() from public, anon, authenticated;
revoke execute on function public.guard_appointment_insert() from public, anon, authenticated;
revoke execute on function public.guard_appointment_update() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 7. Privilegios y políticas.
-- -----------------------------------------------------------------------------
-- Cajero en turno y administrador ven a los barberos para agendar y reasignar.
-- El barbero, solo su ficha: con la lista completa (profile_id + display_name)
-- podría saber el nombre de quien canceló, si también es barbero (el dueño).
drop policy barbers_select_staff on public.barbers;
create policy barbers_select_staff on public.barbers
  for select to authenticated
  using (private.can_manage_appointments() or id = private.current_barber_id());

-- UPDATE solo de lo que se edita. La hora real, quién y cuándo los pone la base.
revoke update on public.appointments from authenticated;
grant update (customer_id, barber_id, scheduled_at, ends_at, notes, status, cancellation_reason)
  on public.appointments to authenticated;

drop policy appointments_select on public.appointments;
drop policy appointments_insert_cashier_on_shift on public.appointments;
drop policy appointments_insert_barber_own on public.appointments;
drop policy appointments_update_cashier_on_shift on public.appointments;
-- appointments_cancel_barber_own (0013) se conserva tal cual.

-- Cajero en turno y administrador: todas las citas. Barbero: su agenda.
create policy appointments_select on public.appointments
  for select to authenticated
  using (private.can_manage_appointments() or barber_id = private.current_barber_id());

-- Cajero en turno y administrador: citas programadas y walk-ins, a su nombre.
create policy appointments_insert_cashier_or_admin on public.appointments
  for insert to authenticated
  with check (
    private.can_manage_appointments()
    and created_by = (select auth.uid())
    and status = case when is_walk_in then 'in_progress' else 'scheduled' end
    and cancelled_at is null and cancelled_by is null and cancellation_reason is null
    and updated_by is null
  );

-- Barbero: citas programadas solo para sí mismo y a su nombre. Sin walk-ins.
create policy appointments_insert_barber_own on public.appointments
  for insert to authenticated
  with check (
    barber_id = private.current_barber_id()
    and created_by = (select auth.uid())
    and status = 'scheduled'
    and not is_walk_in
    and cancelled_at is null and cancelled_by is null and cancellation_reason is null
    and updated_by is null
  );

create policy appointments_update_cashier_or_admin on public.appointments
  for update to authenticated
  using (private.can_manage_appointments())
  with check (private.can_manage_appointments());

drop policy appointment_services_insert_cashier_on_shift on public.appointment_services;
drop policy appointment_services_update_cashier_on_shift on public.appointment_services;
drop policy appointment_services_delete_cashier_on_shift on public.appointment_services;
-- appointment_services_select y ..._insert_barber_new_own (0013) se conservan.

create policy appointment_services_insert_cashier_or_admin on public.appointment_services
  for insert to authenticated
  with check (private.appointment_services_editable(appointment_id));

create policy appointment_services_update_cashier_or_admin on public.appointment_services
  for update to authenticated
  using (private.appointment_services_editable(appointment_id))
  with check (private.appointment_services_editable(appointment_id));

create policy appointment_services_delete_cashier_or_admin on public.appointment_services
  for delete to authenticated
  using (private.appointment_services_editable(appointment_id));

-- -----------------------------------------------------------------------------
-- 8. Funciones llamables por RPC. Guardan la cita y sus servicios en una sola
--    transacción (todo o nada) y calculan el fin y el costo en la base.
--
--    SECURITY INVOKER a propósito: no dan ningún permiso nuevo. Si quien llama
--    no puede hacer la operación con las tablas, tampoco puede con la función.
-- -----------------------------------------------------------------------------

-- Crea una cita programada o registra un walk-in. Devuelve el id de la cita.
-- En un walk-in, p_scheduled_at se ignora: cuenta la hora de la base.
create or replace function public.create_appointment(
  p_barber_id    uuid,
  p_service_ids  uuid[],
  p_customer_id  uuid        default null,
  p_scheduled_at timestamptz default null,
  p_notes        text        default null,
  p_is_walk_in   boolean     default false
)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_id      uuid := gen_random_uuid();
  v_start   timestamptz;
  v_minutes integer;
  v_found   integer;
begin
  if not (private.can_use_appointments() or private.current_has_role('admin')) then
    raise exception 'Sin permiso para registrar citas.' using errcode = '42501';
  end if;

  select sum(s.duration_minutes), count(*) into v_minutes, v_found
  from public.services s
  where s.id = any (p_service_ids) and s.is_active;

  if v_found = 0 or v_found <> cardinality(p_service_ids) then
    raise exception 'La cita necesita servicios activos y sin repetir.' using errcode = '23514';
  end if;

  if not exists (select 1 from public.barbers b where b.id = p_barber_id and b.is_active) then
    raise exception 'El barbero no existe o no está activo.' using errcode = '23514';
  end if;

  v_start := case when p_is_walk_in then now() else p_scheduled_at end;
  if v_start is null then
    raise exception 'La cita necesita fecha y hora.' using errcode = '23514';
  end if;

  insert into public.appointments (
    id, customer_id, barber_id, scheduled_at, ends_at, is_walk_in, notes, created_by
  ) values (
    v_id, p_customer_id, p_barber_id, v_start, v_start + make_interval(mins => v_minutes),
    coalesce(p_is_walk_in, false), nullif(trim(p_notes), ''), (select auth.uid())
  );

  insert into public.appointment_services (appointment_id, service_id, quoted_price)
  select v_id, s.id, s.price
  from public.services s
  where s.id = any (p_service_ids);

  return v_id;
end;
$$;

comment on function public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean) is
  'RPC (SECURITY INVOKER): crea una cita o un walk-in con sus servicios, todo o nada.';

-- Reemplaza los datos editables de una cita. p_scheduled_at nulo = conservar la
-- hora (obligatorio si la cita ya empezó). Los servicios que se conservan
-- mantienen el costo que ya se le informó al cliente.
create or replace function public.update_appointment(
  p_appointment_id uuid,
  p_barber_id      uuid,
  p_service_ids    uuid[],
  p_customer_id    uuid        default null,
  p_scheduled_at   timestamptz default null,
  p_notes          text        default null
)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_old     public.appointments%rowtype;
  v_start   timestamptz;
  v_minutes integer;
  v_found   integer;
begin
  if not private.can_manage_appointments() then
    raise exception 'Solo el cajero en turno o el administrador modifican citas.'
      using errcode = '42501';
  end if;

  select * into v_old from public.appointments where id = p_appointment_id for update;
  if not found then
    raise exception 'La cita no existe.' using errcode = 'P0002';
  end if;

  -- Un servicio que ya estaba en la cita se acepta aunque se haya desactivado.
  select sum(s.duration_minutes), count(*) into v_minutes, v_found
  from public.services s
  where s.id = any (p_service_ids)
    and (s.is_active or exists (
      select 1 from public.appointment_services aps
      where aps.appointment_id = p_appointment_id and aps.service_id = s.id
    ));

  if v_found = 0 or v_found <> cardinality(p_service_ids) then
    raise exception 'La cita necesita servicios activos y sin repetir.' using errcode = '23514';
  end if;

  if p_barber_id is distinct from v_old.barber_id
     and not exists (select 1 from public.barbers b where b.id = p_barber_id and b.is_active) then
    raise exception 'El barbero no existe o no está activo.' using errcode = '23514';
  end if;

  v_start := coalesce(p_scheduled_at, v_old.scheduled_at);

  update public.appointments
  set barber_id    = p_barber_id,
      customer_id  = p_customer_id,
      scheduled_at = v_start,
      -- Una cita terminada conserva el fin que ya tiene.
      ends_at      = case
                       when v_old.status = 'completed' then v_old.ends_at
                       else v_start + make_interval(mins => v_minutes)
                     end,
      notes        = nullif(trim(p_notes), '')
  where id = p_appointment_id;

  delete from public.appointment_services
  where appointment_id = p_appointment_id
    and service_id <> all (p_service_ids);

  insert into public.appointment_services (appointment_id, service_id, quoted_price)
  select p_appointment_id, s.id, s.price
  from public.services s
  where s.id = any (p_service_ids)
  on conflict (appointment_id, service_id) do nothing;

  return p_appointment_id;
end;
$$;

comment on function public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text) is
  'RPC (SECURITY INVOKER): modifica o reasigna una cita con sus servicios, todo o nada.';

-- Quién canceló cada cita. profiles solo deja leer el perfil propio, y abrirlo
-- daría acceso a todos los perfiles y columnas. Esta función devuelve nada más
-- el nombre, solo de citas canceladas y solo a quien administra la agenda.
-- Cuándo se canceló ya está en appointments.cancelled_at.
--
-- SECURITY DEFINER: se salta el RLS, por eso valida el rol aquí mismo.
create or replace function public.list_appointment_cancellers(p_appointment_ids uuid[])
returns table (appointment_id uuid, cancelled_by_name text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not coalesce(private.can_manage_appointments(), false) then
    raise exception 'Solo el cajero en turno o el administrador ven quién canceló una cita.'
      using errcode = '42501';
  end if;

  return query
    select a.id, p.full_name
    from public.appointments a
    join public.profiles p on p.id = a.cancelled_by
    where a.id = any (p_appointment_ids)
      and a.status = 'cancelled';
end;
$$;

comment on function public.list_appointment_cancellers(uuid[]) is
  'RPC (SECURITY DEFINER): nombre de quien canceló cada cita. Solo cajero en turno o administrador.';

-- Supabase concede EXECUTE a todos por defecto: se revoca y se concede solo a
-- los usuarios con sesión.
revoke execute on function public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)
  from public, anon, authenticated;
revoke execute on function public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)
  from public, anon, authenticated;
grant execute on function public.create_appointment(uuid, uuid[], uuid, timestamptz, text, boolean)
  to authenticated;
grant execute on function public.update_appointment(uuid, uuid, uuid[], uuid, timestamptz, text)
  to authenticated;
revoke execute on function public.list_appointment_cancellers(uuid[]) from public, anon, authenticated;
grant execute on function public.list_appointment_cancellers(uuid[]) to authenticated;

-- -----------------------------------------------------------------------------
-- 9. Comprobaciones: la migración se detiene si algo quedó abierto de más.
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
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

  -- appointments: sin DELETE ni UPDATE de tabla completa.
  if has_table_privilege('authenticated', 'public.appointments', 'update, delete, truncate') then
    raise exception 'authenticated no debe poder borrar citas ni actualizar todas sus columnas.';
  end if;

  select string_agg(a.attname, ', ' order by a.attname) into v_list
  from pg_attribute a
  where a.attrelid = 'public.appointments'::regclass and a.attnum > 0 and not a.attisdropped
    and has_column_privilege('authenticated', a.attrelid, a.attnum, 'update');
  if v_list is distinct from
     'barber_id, cancellation_reason, customer_id, ends_at, notes, scheduled_at, status' then
    raise exception 'UPDATE de appointments no tiene las columnas esperadas; quedó: %', v_list;
  end if;

  -- services sigue siendo de solo lectura.
  if has_table_privilege('authenticated', 'public.services', 'insert, update, delete, truncate')
     or has_any_column_privilege('authenticated', 'public.services', 'insert, update') then
    raise exception 'authenticated no debe poder escribir en services.';
  end if;

  -- Funciones de public: ninguna para anon; para authenticated, solo las tres RPC.
  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute');
  if v_list is not null then
    raise exception 'Funciones de public ejecutables por anon: %', v_list;
  end if;

  select string_agg(p.proname, ', ' order by p.proname) into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute');
  if v_list is distinct from 'create_appointment, list_appointment_cancellers, update_appointment' then
    raise exception 'Funciones de public ejecutables por authenticated: % (se esperaban solo create_appointment, list_appointment_cancellers y update_appointment)', v_list;
  end if;

  -- De las tres, la única SECURITY DEFINER es la que valida el rol por su cuenta.
  select string_agg(p.proname, ', ' order by p.proname) into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prosecdef
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_list is distinct from 'list_appointment_cancellers' then
    raise exception 'RPC con SECURITY DEFINER: % (se esperaba solo list_appointment_cancellers)', v_list;
  end if;

  -- Todas las funciones de public y private tienen search_path fijo.
  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'private')
    and not exists (
      select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%'
    );
  if v_list is not null then
    raise exception 'Funciones sin search_path fijo: %', v_list;
  end if;

  -- Funciones de private: SECURITY DEFINER y sin acceso para anon.
  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private'
    and (not p.prosecdef or has_function_privilege('anon', p.oid, 'execute'));
  if v_list is not null then
    raise exception 'Funciones de private mal configuradas: %', v_list;
  end if;

  -- Los dos cortes duran 40 minutos.
  if (select count(*) from public.services
      where id in ('30000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')
        and duration_minutes = 40) <> 2 then
    raise exception 'Corte grande y Corte mediano deben durar 40 minutos.';
  end if;
end;
$$;
