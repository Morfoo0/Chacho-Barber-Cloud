-- =============================================================================
-- 0013 · Permisos por rol (Sprint 6)
--
-- Autorización en la base de datos: se cumple aunque alguien llame a la API de
-- Supabase directamente con un usuario autenticado. La interfaz solo oculta
-- botones (capa de experiencia). Detalle de cada regla: docs/seguridad.md.
--
-- Partimos de 0011: RLS activado en todas las tablas y sin privilegios para
-- anon ni authenticated. Aquí se devuelven a authenticated SOLO las tablas y
-- operaciones necesarias, cada una con su política. anon sigue sin nada.
--
-- Quién es quién (siempre a partir de auth.uid() = profiles.id):
--   * Barbero:          rol 'barber' + fila activa en barbers con su profile_id.
--   * Cajero en turno:  rol 'cashier' + un turno ABIERTO (cash_shifts) a su nombre.
--   * Dueño:            roles 'admin' y 'barber' (P5). Como barbero tiene las
--                       mismas reglas que cualquier barbero.
--   * Administrador:    sin permisos nuevos (P30 y P33). Se conserva la regla
--                       que ya existía: solo un perfil 'admin' autoriza
--                       descuentos (check_sale_discount).
--
-- PENDIENTES (no se asumen; ver docs/seguridad.md):
--   * P3:  "eliminar" una cita = cancelación lógica (estado 'cancelled' con
--          quién y cuándo). Propuesta pendiente de confirmar con el dueño.
--   * P30: permisos del administrador/encargado (manager): ninguno nuevo.
--   * P33: si hay otro administrador además del dueño.
--   * P32: anulación de tickets: solo se garantiza que la registre el cajero en
--          turno, sobre tickets de su propio turno. La lógica (revertir
--          comisión, efectivo, inventario, propinas) NO se implementa.
--   * Descuentos (P9/P33): la base no puede comprobar que el dueño REALMENTE
--          autorizó un descuento (authorized_by lo enviaría el cliente). Hasta
--          definir el flujo de autorización, registrar descuentos desde la API
--          queda bloqueado (ver sección 5.4).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Roles. Se confirma que existen barber, cashier y admin. roles.code es
--    UNIQUE: el insert no duplica nada si ya existen (0002 ya los cargó).
-- -----------------------------------------------------------------------------
insert into public.roles (code, name, description) values
  ('admin',   'Administrador', 'Administra el sistema. Lo tiene el dueño (P5).'),
  ('cashier', 'Cajero',        'Opera la caja durante su turno.'),
  ('barber',  'Barbero',       'Crea y elimina citas; recibe comisión.')
on conflict (code) do nothing;

do $$
begin
  if (select count(*) from public.roles where code in ('admin', 'cashier', 'barber')) <> 3 then
    raise exception 'Faltan roles base (admin, cashier, barber).';
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Funciones de apoyo para las políticas, en el esquema "private".
--
--   * SECURITY DEFINER: leen profile_roles, barbers y cash_shifts sin depender
--     del RLS de quien consulta (y sin recursión entre políticas).
--   * search_path fijo ('') y nombres calificados.
--   * Solo responden sobre el usuario de la sesión (auth.uid()); no reciben un
--     id de perfil, así que no sirven para averiguar los roles de otra persona.
--   * EXCEPCIÓN a "EXECUTE revocado": authenticated SÍ puede ejecutarlas,
--     porque las políticas RLS se evalúan con el rol de quien hace la consulta
--     y PostgreSQL exige EXECUTE para llamarlas. Para que no se puedan invocar
--     por RPC viven en "private", que NO está expuesto en la API de Supabase
--     (solo public lo está). anon no tiene ni USAGE sobre el esquema.
-- -----------------------------------------------------------------------------
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

-- ¿El usuario de la sesión tiene este rol (y su perfil está activo)?
create or replace function private.current_has_role(p_role_code text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.has_role((select auth.uid()), p_role_code), false);
$$;

-- barbers.id del usuario de la sesión, si es barbero activo; si no, null.
create or replace function private.current_barber_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select b.id
  from public.barbers b
  where b.profile_id = (select auth.uid())
    and b.is_active
    and public.has_role(b.profile_id, 'barber');
$$;

-- Turno ABIERTO del cajero de la sesión; null si no es cajero o no tiene turno.
-- Es la verificación de turno que exigen todas las operaciones de caja.
-- (El índice cash_shifts_one_open_idx garantiza a lo más un turno abierto.)
create or replace function private.current_open_shift_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select s.id
  from public.cash_shifts s
  where s.cashier_id = (select auth.uid())
    and s.status = 'open'
    and public.has_role(s.cashier_id, 'cashier');
$$;

create or replace function private.is_cashier_on_shift()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.current_open_shift_id() is not null;
$$;

-- Día de operación (daily_closings.id) del turno abierto del cajero de la sesión.
create or replace function private.current_shift_day_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select s.daily_closing_id
  from public.cash_shifts s
  where s.id = private.current_open_shift_id();
$$;

-- Personal que trabaja con citas: barbero o cajero en turno.
create or replace function private.can_use_appointments()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.current_barber_id() is not null or private.is_cashier_on_shift();
$$;

-- El barbero agrega los servicios de una cita SOLO al crearla: la cita es suya
-- (creada por él y para él), sigue agendada y todavía no tiene servicios. Una
-- petición que inserta varios servicios a la vez cuenta como una sola.
-- Agregar o cambiar servicios después es "modificar" y le toca al cajero.
create or replace function private.barber_can_add_services(p_appointment_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
           select 1
           from public.appointments a
           where a.id = p_appointment_id
             and a.status = 'scheduled'
             and a.created_by = (select auth.uid())
             and a.barber_id = private.current_barber_id()
         )
     and not exists (
           select 1 from public.appointment_services s where s.appointment_id = p_appointment_id
         );
$$;

-- Un ticket se edita (líneas, descuentos, pagos, propinas) solo mientras está
-- abierto y pertenece al turno abierto del cajero de la sesión.
create or replace function private.sale_is_editable(p_sale_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.sales v
    where v.id = p_sale_id
      and v.status = 'open'
      and v.cash_shift_id = private.current_open_shift_id()
  );
$$;

revoke execute on all functions in schema private from public, anon;
grant execute on all functions in schema private to authenticated;

-- -----------------------------------------------------------------------------
-- 3. check_shift_handoff pasa a SECURITY DEFINER.
--
--   Con RLS, un trigger normal lee con los permisos de quien escribe: no vería
--   el turno de mañana de otra cajera (v_from quedaría vacío) y dejaría pasar
--   la entrega sin validarla. Como SECURITY DEFINER valida contra los datos
--   reales. No decide QUIÉN registra la entrega (eso lo hacen las políticas
--   de shift_handoffs con auth.uid()). Sigue sin poder llamarse por RPC.
--   check_sale_discount no cambia: ningún usuario de la API inserta descuentos
--   (sección 5.4), así que solo corre con el rol del sistema.
-- -----------------------------------------------------------------------------
alter function public.check_shift_handoff() security definer;

-- -----------------------------------------------------------------------------
-- 4. Citas: el barbero solo puede CANCELAR (P3), no modificar.
--
--   RLS no compara el valor anterior con el nuevo, así que este trigger lo
--   hace. Solo actúa en cambios hechos desde la API (roles anon/authenticated);
--   migraciones, seed y funciones SECURITY DEFINER no se ven afectados.
--   * Registra quién modificó (updated_by) y, al cancelar, quién y cuándo
--     (cancelled_by, cancelled_at), con los datos de la sesión: no se pueden
--     falsificar desde la API.
--   * Si quien modifica no es cajero en turno (o sea, entró por la política del
--     barbero), solo se permite pasar de 'scheduled' a 'cancelled' con un
--     motivo opcional. Cambiar cliente, barbero, horario o notas: rechazado.
-- -----------------------------------------------------------------------------
create or replace function public.guard_appointment_update()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user not in ('anon', 'authenticated') then
    return new;
  end if;

  -- Nadie (ni el cajero) cambia quién creó la cita ni cuándo.
  if (new.id, new.created_by, new.created_at) is distinct from (old.id, old.created_by, old.created_at) then
    raise exception 'No se puede cambiar quién creó la cita ni cuándo.'
      using errcode = '42501';
  end if;

  new.updated_by := (select auth.uid());

  if new.status = 'cancelled' and old.status <> 'cancelled' then
    new.cancelled_by := (select auth.uid());
    new.cancelled_at := now();
  end if;

  if private.is_cashier_on_shift() then
    return new;
  end if;

  if old.status <> 'scheduled'
     or new.status <> 'cancelled'
     or (new.customer_id, new.barber_id, new.scheduled_at, new.notes)
        is distinct from
        (old.customer_id, old.barber_id, old.scheduled_at, old.notes)
  then
    raise exception 'El barbero solo puede cancelar la cita; no puede modificarla.'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

create trigger appointments_guard_update
  before update on public.appointments
  for each row execute function public.guard_appointment_update();

revoke execute on function public.guard_appointment_update() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 5. Privilegios y políticas por tabla.
--
--   Regla general: GRANT a authenticated solo de lo que alguna política
--   permite; nunca a anon. Si una operación no tiene GRANT, PostgreSQL la
--   rechaza con "permission denied" (42501) antes de mirar las políticas.
--   Donde un rol solo debe tocar algunas columnas, el UPDATE se concede por
--   columna. Ninguna tabla recibe DELETE salvo las líneas de un ticket abierto
--   y los servicios de una cita (cajero en turno).
-- -----------------------------------------------------------------------------

-- 5.1 Identidad: cada quien ve su perfil y sus roles (la app los usa para
--     decidir qué botones mostrar). Nadie los modifica desde la API: asignar
--     roles es función de administración, pendiente de P30/P33.
grant select on public.roles to authenticated;
create policy roles_select_authenticated on public.roles
  for select to authenticated
  using (true);

grant select on public.profiles to authenticated;
create policy profiles_select_own on public.profiles
  for select to authenticated
  using (id = (select auth.uid()));

grant select on public.profile_roles to authenticated;
create policy profile_roles_select_own on public.profile_roles
  for select to authenticated
  using (profile_id = (select auth.uid()));

-- 5.2 Catálogos de lectura para quien trabaja con citas o con la caja.
--     Cambiar precios, barberos o porcentajes es administración (P30/P33).
grant select on public.customers to authenticated;
grant insert on public.customers to authenticated;
create policy customers_select_staff on public.customers
  for select to authenticated
  using (private.can_use_appointments());
-- Para crear una cita hace falta el cliente; si es nuevo, se registra.
create policy customers_insert_staff on public.customers
  for insert to authenticated
  with check (private.can_use_appointments() and created_by = (select auth.uid()));

grant select on public.barbers to authenticated;
create policy barbers_select_staff on public.barbers
  for select to authenticated
  using (private.can_use_appointments());

grant select on public.services to authenticated;
create policy services_select_staff on public.services
  for select to authenticated
  using (private.can_use_appointments());

grant select on public.products to authenticated;
create policy products_select_cashier_on_shift on public.products
  for select to authenticated
  using (private.is_cashier_on_shift());

-- 5.3 Citas.
grant select, insert, update on public.appointments to authenticated;

-- Cajero en turno: todas las citas. Barbero: su agenda.
create policy appointments_select on public.appointments
  for select to authenticated
  using (private.is_cashier_on_shift() or barber_id = private.current_barber_id());

-- Cajero en turno: crea citas a su nombre, agendadas.
create policy appointments_insert_cashier_on_shift on public.appointments
  for insert to authenticated
  with check (
    private.is_cashier_on_shift()
    and created_by = (select auth.uid())
    and status = 'scheduled'
    and cancelled_at is null and cancelled_by is null
  );

-- Barbero: crea citas solo para sí mismo, a su nombre, agendadas.
create policy appointments_insert_barber_own on public.appointments
  for insert to authenticated
  with check (
    barber_id = private.current_barber_id()
    and created_by = (select auth.uid())
    and status = 'scheduled'
    and cancelled_at is null and cancelled_by is null and cancellation_reason is null
    and updated_by is null
  );

-- Cajero en turno: modifica cualquier cita.
create policy appointments_update_cashier_on_shift on public.appointments
  for update to authenticated
  using (private.is_cashier_on_shift())
  with check (private.is_cashier_on_shift());

-- Barbero: solo CANCELA (P3) citas que él creó para sí mismo y siguen
-- agendadas. Que no cambie nada más lo asegura appointments_guard_update.
create policy appointments_cancel_barber_own on public.appointments
  for update to authenticated
  using (
    barber_id = private.current_barber_id()
    and created_by = (select auth.uid())
    and status = 'scheduled'
  )
  with check (
    barber_id = private.current_barber_id()
    and created_by = (select auth.uid())
    and status = 'cancelled'
  );
-- Sin DELETE: una cita nunca se borra físicamente (P3).

grant select, insert, update, delete on public.appointment_services to authenticated;

-- Se ven los servicios de las citas que se ven (RLS de appointments).
create policy appointment_services_select on public.appointment_services
  for select to authenticated
  using (exists (
    select 1 from public.appointments a where a.id = appointment_services.appointment_id
  ));

create policy appointment_services_insert_cashier_on_shift on public.appointment_services
  for insert to authenticated
  with check (private.is_cashier_on_shift());

create policy appointment_services_insert_barber_new_own on public.appointment_services
  for insert to authenticated
  with check (private.barber_can_add_services(appointment_id));

create policy appointment_services_update_cashier_on_shift on public.appointment_services
  for update to authenticated
  using (private.is_cashier_on_shift())
  with check (private.is_cashier_on_shift());

create policy appointment_services_delete_cashier_on_shift on public.appointment_services
  for delete to authenticated
  using (private.is_cashier_on_shift());

-- 5.4 Caja. Toda operación exige turno abierto (private.current_open_shift_id),
--     excepto abrir el día y abrir el propio turno, que es justo lo que da el
--     turno. Solo un turno abierto en toda la barbería: cash_shifts_one_open_idx
--     (0005) rechaza el segundo con 23505.

-- Días de operación: el cajero los ve y abre el día; solo el cajero en turno
-- actualiza (cuadre y cierre) el día de su turno mientras sigue abierto.
grant select, insert, update on public.daily_closings to authenticated;
create policy daily_closings_select_cashier on public.daily_closings
  for select to authenticated
  using (private.current_has_role('cashier'));
create policy daily_closings_insert_cashier on public.daily_closings
  for insert to authenticated
  with check (
    private.current_has_role('cashier')
    and status = 'open'
    and closed_at is null and closed_by is null
  );
create policy daily_closings_update_cashier_on_shift on public.daily_closings
  for update to authenticated
  using (id = private.current_shift_day_id() and status = 'open')
  with check (
    id = private.current_shift_day_id()
    and (status <> 'closed' or closed_by = (select auth.uid()))
  );

-- Turnos: el cajero ve los suyos y los del día de su turno abierto (para la
-- entrega de turno). Abre un turno solo a su nombre. Del turno abierto solo
-- puede cambiar status y closed_at (cerrarlo): UPDATE por columna.
grant select, insert on public.cash_shifts to authenticated;
grant update (status, closed_at) on public.cash_shifts to authenticated;
create policy cash_shifts_select_cashier on public.cash_shifts
  for select to authenticated
  using (
    cashier_id = (select auth.uid())
    or daily_closing_id = private.current_shift_day_id()
  );
create policy cash_shifts_insert_own on public.cash_shifts
  for insert to authenticated
  with check (
    cashier_id = (select auth.uid())
    and private.current_has_role('cashier')
    and status = 'open'
    and closed_at is null
  );
create policy cash_shifts_close_own_open on public.cash_shifts
  for update to authenticated
  using (id = private.current_open_shift_id())
  with check (cashier_id = (select auth.uid()));

-- Entrega de turno: la registra la cajera de la mañana desde su turno abierto;
-- la verifica la de la tarde desde el suyo (solo columnas de verificación).
grant select, insert on public.shift_handoffs to authenticated;
grant update (to_shift_id, verified_amount, verified_at, verification_notes)
  on public.shift_handoffs to authenticated;
create policy shift_handoffs_select on public.shift_handoffs
  for select to authenticated
  using (exists (
    select 1 from public.cash_shifts s where s.id = shift_handoffs.from_shift_id
  ));
create policy shift_handoffs_insert_from_open_shift on public.shift_handoffs
  for insert to authenticated
  with check (from_shift_id = private.current_open_shift_id() and to_shift_id is null);
create policy shift_handoffs_verify_same_day on public.shift_handoffs
  for update to authenticated
  using (
    to_shift_id is null
    and exists (
      select 1 from public.cash_shifts s
      where s.id = shift_handoffs.from_shift_id
        and s.daily_closing_id = private.current_shift_day_id()
    )
  )
  with check (to_shift_id = private.current_open_shift_id());

-- Movimientos de efectivo: solo en el turno abierto propio y a su nombre.
-- Sin UPDATE ni DELETE (una corrección es otro movimiento).
grant select, insert on public.cash_movements to authenticated;
create policy cash_movements_select on public.cash_movements
  for select to authenticated
  using (exists (
    select 1 from public.cash_shifts s where s.id = cash_movements.cash_shift_id
  ));
create policy cash_movements_insert_on_shift on public.cash_movements
  for insert to authenticated
  with check (
    cash_shift_id = private.current_open_shift_id()
    and created_by = (select auth.uid())
  );

-- Tickets: se crean y se modifican solo en el turno abierto propio. El UPDATE
-- es por columna: no se cambia el turno, el autor ni la fecha de creación.
-- Cancelar o anular queda a nombre de quien lo hace.
-- PENDIENTE P32: solo se garantiza que la anulación la registre el cajero en
-- turno y sobre tickets de SU turno. Quién más puede anular, anular tickets de
-- turnos anteriores y la lógica de la anulación (revertir la comisión, el
-- efectivo, el inventario y las propinas) no se implementan.
grant select, insert on public.sales to authenticated;
grant update (customer_id, appointment_id, status, paid_at, cancelled_at, cancelled_by,
              voided_at, voided_by, void_reason)
  on public.sales to authenticated;
create policy sales_select on public.sales
  for select to authenticated
  using (exists (
    select 1 from public.cash_shifts s where s.id = sales.cash_shift_id
  ));
create policy sales_insert_on_shift on public.sales
  for insert to authenticated
  with check (
    cash_shift_id = private.current_open_shift_id()
    and created_by = (select auth.uid())
    and status = 'open'
  );
create policy sales_update_on_shift on public.sales
  for update to authenticated
  using (cash_shift_id = private.current_open_shift_id())
  with check (
    cash_shift_id = private.current_open_shift_id()
    and (status <> 'cancelled' or cancelled_by = (select auth.uid()))
    and (status <> 'voided' or voided_by = (select auth.uid()))
  );

-- Líneas, pagos y propinas: solo mientras el ticket está abierto y es del
-- turno abierto propio. Para corregir una línea se borra y se agrega otra
-- (sin UPDATE).
grant select, insert, delete on public.sale_items to authenticated;
create policy sale_items_select on public.sale_items
  for select to authenticated
  using (exists (select 1 from public.sales v where v.id = sale_items.sale_id));
create policy sale_items_insert_open_sale on public.sale_items
  for insert to authenticated
  with check (private.sale_is_editable(sale_id));
create policy sale_items_delete_open_sale on public.sale_items
  for delete to authenticated
  using (private.sale_is_editable(sale_id));

-- Descuentos: SOLO LECTURA desde la API.
-- PENDIENTE (P9/P33): solo el dueño autoriza descuentos, y check_sale_discount
-- exige que authorized_by tenga rol admin. Pero authorized_by lo enviaría el
-- cajero: podría poner el id del dueño sin que el dueño lo haya autorizado, y
-- la base no tiene forma de comprobarlo. Hasta definir cómo autoriza el dueño
-- (por ejemplo, aprobándolo con su propia sesión), nadie registra ni borra
-- descuentos desde la API.
grant select on public.sale_discounts to authenticated;
create policy sale_discounts_select on public.sale_discounts
  for select to authenticated
  using (exists (select 1 from public.sale_items si where si.id = sale_discounts.sale_item_id));

grant select, insert, delete on public.sale_payments to authenticated;
create policy sale_payments_select on public.sale_payments
  for select to authenticated
  using (exists (select 1 from public.sales v where v.id = sale_payments.sale_id));
create policy sale_payments_insert_open_sale on public.sale_payments
  for insert to authenticated
  with check (private.sale_is_editable(sale_id));
create policy sale_payments_delete_open_sale on public.sale_payments
  for delete to authenticated
  using (private.sale_is_editable(sale_id));

grant select, insert, delete on public.tips to authenticated;
create policy tips_select on public.tips
  for select to authenticated
  using (exists (select 1 from public.sales v where v.id = tips.sale_id));
create policy tips_insert_open_sale on public.tips
  for insert to authenticated
  with check (private.sale_is_editable(sale_id) and settlement_id is null);
create policy tips_delete_open_sale on public.tips
  for delete to authenticated
  using (private.sale_is_editable(sale_id) and settlement_id is null);

-- 5.5 Sin acceso desde la API (ni lectura) hasta que se definan:
--   * commissions, inventory_movements, audit_logs: NINGÚN rol escribe en
--     ellas directamente. Las comisiones y los movimientos de inventario los
--     generarán funciones de la base (cobro T3, anulación T5, compras) y la
--     bitácora la escribe el trigger audit_row (SECURITY DEFINER).
--   * barber_settlements, barber_deductions, barber_pending_balances,
--     cashier_pay_rates, cashier_payments, suppliers, purchases,
--     purchase_items y la vista product_stock: administración y liquidación,
--     pendientes de P30/P33 (y P22 para préstamos y pagos desde caja).
-- No se les concede nada: siguen como las dejó 0011.

-- -----------------------------------------------------------------------------
-- 6. Comprobaciones: la migración se detiene si algo quedó abierto de más.
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
begin
  -- anon no tiene ningún privilegio sobre tablas ni vistas de public.
  select string_agg(c.relname, ', ') into v_list
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'v')
    and (has_table_privilege('anon', c.oid, 'select, insert, update, delete, truncate, references, trigger')
      or has_any_column_privilege('anon', c.oid, 'select, insert, update, references'));
  if v_list is not null then
    raise exception 'anon tiene privilegios sobre: %', v_list;
  end if;

  -- Nadie escribe directamente en commissions, inventory_movements ni audit_logs.
  select string_agg(t, ', ') into v_list
  from unnest(array['commissions', 'inventory_movements', 'audit_logs']) as t
  where has_table_privilege('authenticated', format('public.%I', t), 'insert, update, delete, truncate')
     or has_any_column_privilege('authenticated', format('public.%I', t), 'insert, update');
  if v_list is not null then
    raise exception 'authenticated puede escribir en: %', v_list;
  end if;

  -- Toda tabla con algún privilegio para authenticated tiene RLS y políticas.
  select string_agg(c.relname, ', ') into v_list
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r'
    and (has_table_privilege('authenticated', c.oid, 'select, insert, update, delete')
      or has_any_column_privilege('authenticated', c.oid, 'update'))
    and (not c.relrowsecurity
      or not exists (select 1 from pg_policy p where p.polrelid = c.oid));
  if v_list is not null then
    raise exception 'Tablas con privilegios pero sin RLS o sin políticas: %', v_list;
  end if;

  -- Ninguna función de public se puede llamar desde la API (como en 0011).
  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and (has_function_privilege('anon', p.oid, 'execute')
      or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_list is not null then
    raise exception 'Funciones de public ejecutables desde la API: %', v_list;
  end if;

  -- Funciones de private: SECURITY DEFINER, search_path fijo y sin acceso para anon.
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

  -- Todas las funciones de public mantienen search_path fijo.
  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and not exists (
      select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%'
    );
  if v_list is not null then
    raise exception 'Funciones de public sin search_path fijo: %', v_list;
  end if;

  if has_schema_privilege('anon', 'private', 'usage') then
    raise exception 'anon no debe tener acceso al esquema private.';
  end if;
end;
$$;
