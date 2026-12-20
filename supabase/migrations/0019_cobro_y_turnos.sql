-- =============================================================================
-- 0019 · Cobro de citas y turnos de caja (Sprint 10)
--
-- Sobre lo que dejaron 0005 (cash_shifts), 0013 (permisos de caja), 0015
-- (estados de la cita) y 0018 (has_role con roles activos).
--
--   Cobro
--     * Tabla nueva appointment_payments ("cobros"): una fila por forma de pago.
--       Un pago mixto son DOS cobros de la misma cita, registrados juntos por
--       cobrar_cita (todo o nada). Solo inserción: un cobro no se edita ni se
--       borra (las correcciones serán ajustes, pendiente).
--     * Solo se cobra una cita 'completed'; al cobrarla pasa a 'paid'.
--     * Cobran los cajeros (rol 'cashier' activo) y el administrador, siempre en
--       el turno abierto de la tienda (hay uno solo). Sin turno abierto, el cobro
--       se rechaza, también al administrador.
--     * Cada cobro con tarjeta lleva el número de recibo de la terminal
--       (terminal_voucher): lo exige la base, no solo la pantalla.
--     * Comisión del barbero: 55 % del precio del servicio, redondeada a pesos
--       enteros (mitad hacia arriba); 100 % si el barbero es el dueño (su perfil
--       tiene el rol 'admin', P5/P33). Base = precio SIN descuento (P9). La
--       propina y el cargo por tarjeta no generan comisión.
--     * El precio es la suma de appointment_services.quoted_price (lo que se le
--       informó al cliente) y se copia en el cobro.
--     * Cargo por tarjeta: monto fijo de cash_settings.card_fee ($3), por cada
--       cobro con tarjeta. Se cobra aparte, sin comisión. El cliente puede
--       pagarlo en efectivo (card_fee_method = 'cash'): entonces entra al
--       efectivo esperado del turno.
--     * Todos los montos en pesos enteros.
--
--   Descuento
--     * Tabla nueva appointment_discounts: uno por cita. Lo registra SOLO el
--       administrador con su propia sesión (autorizar_descuento); así la base
--       sabe que el dueño lo autorizó (resuelve el pendiente de 0013, 5.4, para
--       las citas). No se edita ni se borra.
--
--   Turnos
--     * Un solo turno abierto en toda la tienda (cash_shifts_one_open_idx, de
--       0005). Se abre al empezar el día, queda abierto todo el día y lo usan los
--       cajeros que estén trabajando, no solo quien lo abrió.
--     * cash_shifts.opening_float (0005) es el fondo inicial: no se duplica.
--     * Columnas nuevas de cierre: expected_cash, counted_cash, cash_difference
--       (calculada), closed_by y closing_notes.
--     * cerrar_turno: cualquier cajero con sesión o el administrador; closed_by
--       guarda quién lo cerró. Esperado =
--       fondo inicial + efectivo de los cobros del turno (incluye el cargo por
--       tarjeta pagado en efectivo). Si hay diferencia, se exige una nota.
--     * El cierre ya NO se hace con UPDATE directo desde la API: se quita el
--       UPDATE (status, closed_at) que daba 0013. Solo cerrar_turno.
--     * Un turno cerrado no se modifica, por ninguna vía. Ningún turno se borra.
--     * abrir_turno (SECURITY INVOKER): abre el día si hace falta y el turno de
--       la tienda a nombre del cajero de la sesión, con las políticas de 0013.
--       Si ya hay un turno abierto, el índice de 0005 lo rechaza (23505).
--
--   "Cajero en turno" CAMBIA DE SIGNIFICADO (sección 7.3):
--     * Antes (0013): cajero con un turno abierto A SU NOMBRE.
--     * Ahora: cajero con el rol activo (public.has_role) mientras el turno de
--       la tienda está abierto, lo haya abierto él u otro cajero.
--     * Se redefine solo private.current_open_shift_id(), que ahora devuelve
--       turno_abierto_tienda() para cualquier cajero activo. Todo lo que
--       dependía de ella cambia con ella, sin reescribir las políticas:
--       private.is_cashier_on_shift, current_shift_day_id, can_use_appointments,
--       sale_is_editable y guard_appointment_update; las políticas de 0013
--       (citas, servicios de cita, días, turnos, entregas, movimientos, tickets,
--       líneas, pagos y propinas), la de clientes de 0014 y
--       can_manage_appointments de 0015 (agenda, create_appointment,
--       update_appointment, list_appointment_cancellers...).
--     * Sin turno abierto, el cajero no tiene agenda, ni clientes (editar), ni
--       tickets, ni cobros. El administrador conserva su acceso por su rol.
--     * Los cajeros ven el turno abierto con la política de 0013
--       cash_shifts_select_cashier (los turnos del día del turno abierto).
--
--   Funciones llamables por RPC nuevas: abrir_turno, autorizar_descuento,
--   cobrar_cita, cerrar_turno y resumen_turno.
--
--   PENDIENTE (no se asume aquí):
--     * Ajustes y anulación de cobros (como P32 para tickets).
--     * Movimientos de efectivo (cash_movements) en el esperado del turno.
--     * Liquidación semanal con las comisiones de appointment_payments.
--     * Las tablas sales, sale_items, sale_payments, tips y commissions (0006,
--       0007) siguen sin usarse; el cobro de citas va por appointment_payments.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Configuración de caja: una sola fila. El cargo por tarjeta ($3) se cambia
--    aquí, no en el código. Sin escritura desde la API (P30/P33).
-- -----------------------------------------------------------------------------
create table public.cash_settings (
  id         boolean primary key default true check (id),
  card_fee   numeric(12,2) not null default 3
             check (card_fee >= 0 and card_fee = round(card_fee)),
  updated_at timestamptz not null default now()
);

comment on table public.cash_settings is
  'Configuración de caja (una sola fila). card_fee: cargo fijo por cobro con tarjeta, en pesos enteros.';
comment on column public.cash_settings.card_fee is
  'Cargo por tarjeta que se cobra aparte al cliente, sin comisión para el barbero.';

insert into public.cash_settings (id, card_fee) values (true, 3);

create trigger cash_settings_set_updated_at
  before update on public.cash_settings
  for each row execute function public.set_updated_at();

-- La fila de configuración no se borra.
create trigger cash_settings_prevent_delete
  before delete on public.cash_settings
  for each row execute function public.prevent_change();

-- -----------------------------------------------------------------------------
-- 2. Descuentos autorizados por el administrador, uno por cita.
-- -----------------------------------------------------------------------------
create table public.appointment_discounts (
  id             uuid primary key default gen_random_uuid(),
  appointment_id uuid not null unique references public.appointments (id) on delete restrict,
  amount         numeric(12,2) not null check (amount > 0 and amount = round(amount)),
  reason         text not null check (length(trim(reason)) between 1 and 200),
  authorized_by  uuid not null references public.profiles (id) on delete restrict,
  authorized_at  timestamptz not null default now()
);

create index appointment_discounts_authorized_by_idx on public.appointment_discounts (authorized_by);

comment on table public.appointment_discounts is
  'Descuento de una cita. Lo registra el administrador con su sesión (autorizar_descuento). Solo inserción.';

create trigger appointment_discounts_append_only
  before update or delete on public.appointment_discounts
  for each row execute function public.prevent_change();

-- -----------------------------------------------------------------------------
-- 3. Cobros de citas.
-- -----------------------------------------------------------------------------
create table public.appointment_payments (
  id                uuid primary key default gen_random_uuid(),
  appointment_id    uuid not null references public.appointments (id) on delete restrict,
  cash_shift_id     uuid not null references public.cash_shifts (id) on delete restrict,
  -- Copia del barbero de la cita al cobrar: la comisión es suya.
  barber_id         uuid not null references public.barbers (id) on delete restrict,
  method            text not null check (method in ('cash', 'card', 'transfer')),
  -- Parte del precio del servicio (sin descuento) que cubre este cobro.
  service_amount    numeric(12,2) not null
                    check (service_amount >= 0 and service_amount = round(service_amount)),
  discount_amount   numeric(12,2) not null default 0
                    check (discount_amount >= 0 and discount_amount = round(discount_amount)),
  tip_amount        numeric(12,2) not null default 0
                    check (tip_amount >= 0 and tip_amount = round(tip_amount)),
  card_fee          numeric(12,2) not null default 0
                    check (card_fee >= 0 and card_fee = round(card_fee)),
  -- Con qué se pagó el cargo por tarjeta; nulo si no hubo cargo.
  card_fee_method   text check (card_fee_method in ('cash', 'card')),
  total_amount      numeric(12,2) not null check (total_amount >= 0),
  commission_rate   numeric(5,2) not null check (commission_rate between 0 and 100),
  commission_amount numeric(12,2) not null
                    check (commission_amount >= 0 and commission_amount = round(commission_amount)),
  terminal_voucher  text check (terminal_voucher is null or length(trim(terminal_voucher)) between 1 and 40),
  -- Lo que entra al cajón de este cobro: todo si fue en efectivo; si fue con
  -- tarjeta, solo el cargo por tarjeta pagado en efectivo.
  cash_amount       numeric(12,2) not null generated always as (
                      case when method = 'cash' then total_amount else 0 end
                      + case when card_fee_method = 'cash' then card_fee else 0 end
                    ) stored,
  charged_by        uuid not null references public.profiles (id) on delete restrict,
  charged_at        timestamptz not null default now(),

  constraint appointment_payments_discount_chk check (discount_amount <= service_amount),
  constraint appointment_payments_total_chk check (
    total_amount = service_amount - discount_amount + tip_amount + card_fee
  ),
  -- El cargo por tarjeta solo existe en cobros con tarjeta, y lleva su forma de pago.
  constraint appointment_payments_card_fee_chk check (
        (card_fee = 0 or method = 'card')
    and ((card_fee > 0) = (card_fee_method is not null))
  ),
  -- Tarjeta ⇒ número de recibo de la terminal obligatorio; otro método ⇒ sin recibo.
  constraint appointment_payments_voucher_chk check ((method = 'card') = (terminal_voucher is not null))
);

create index appointment_payments_appointment_id_idx on public.appointment_payments (appointment_id);
create index appointment_payments_cash_shift_id_idx on public.appointment_payments (cash_shift_id);
create index appointment_payments_barber_id_idx on public.appointment_payments (barber_id);
create index appointment_payments_charged_at_idx on public.appointment_payments (charged_at);

comment on table public.appointment_payments is
  'Cobro de una cita, una fila por forma de pago (pago mixto = dos filas). Solo inserción; lo registra cobrar_cita.';
comment on column public.appointment_payments.commission_amount is
  'Comisión del barbero en pesos enteros: % del precio sin descuento. Propina y cargo por tarjeta no cuentan.';
comment on column public.appointment_payments.terminal_voucher is
  'Número de recibo de la terminal. Obligatorio en cobros con tarjeta.';
comment on column public.appointment_payments.cash_amount is
  'Efectivo que entra al cajón con este cobro (incluye el cargo por tarjeta pagado en efectivo).';

-- Un cobro no se edita ni se borra.
create trigger appointment_payments_append_only
  before update or delete on public.appointment_payments
  for each row execute function public.prevent_change();

-- -----------------------------------------------------------------------------
-- 4. Turnos: columnas de cierre, un turno abierto por cajero y protección.
-- -----------------------------------------------------------------------------
alter table public.cash_shifts
  add column expected_cash   numeric(12,2),
  add column counted_cash    numeric(12,2)
    constraint cash_shifts_counted_cash_chk
    check (counted_cash >= 0 and counted_cash = round(counted_cash)),
  add column closed_by       uuid
    constraint cash_shifts_closed_by_fkey references public.profiles (id) on delete restrict,
  add column closing_notes   text;

-- En su propia sentencia: la columna calculada usa las dos que se acaban de agregar.
alter table public.cash_shifts
  add column cash_difference numeric(12,2)
    generated always as (counted_cash - expected_cash) stored;

-- Con diferencia, se explica (como daily_closings, P11).
alter table public.cash_shifts
  add constraint cash_shifts_difference_notes_chk check (
       counted_cash is null
    or expected_cash is null
    or counted_cash = expected_cash
    or coalesce(length(trim(closing_notes)), 0) > 0
  );

comment on column public.cash_shifts.opening_float is
  'Fondo inicial del turno.';
comment on column public.cash_shifts.expected_cash is
  'Efectivo esperado al cerrar: fondo inicial + efectivo de los cobros del turno. Lo calcula cerrar_turno.';
comment on column public.cash_shifts.counted_cash is
  'Efectivo contado al cerrar, en pesos enteros.';
comment on column public.cash_shifts.cash_difference is
  'Calculada: contado − esperado. Negativo = faltante.';
comment on column public.cash_shifts.closed_by is
  'Quién cerró el turno: un cajero con sesión o el administrador.';

create index cash_shifts_closed_by_idx on public.cash_shifts (closed_by);

-- Un solo turno abierto en toda la tienda: lo garantiza cash_shifts_one_open_idx
-- (0005), único sobre status donde status = 'open'. No se agrega otro índice.

-- Un turno cerrado no se modifica ni se reabre, por ninguna vía (también como
-- postgres o desde una función SECURITY DEFINER). Ningún turno se borra.
create or replace function public.guard_cash_shift_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Los turnos de caja no se borran.' using errcode = '42501';
  end if;

  if old.status = 'closed' then
    raise exception 'Un turno cerrado no se modifica.'
      using errcode = '23514', hint = 'turno_cerrado';
  end if;

  return new;
end;
$$;

create trigger cash_shifts_guard_change
  before update or delete on public.cash_shifts
  for each row execute function public.guard_cash_shift_change();

revoke execute on function public.guard_cash_shift_change() from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 5. Auditoría y RLS de las tablas nuevas (cerradas antes de abrir nada:
--    Supabase concede todo por defecto).
-- -----------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['cash_settings', 'appointment_discounts', 'appointment_payments']
  loop
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.audit_row()',
      t || '_audit', t
    );
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from anon, authenticated', t);
  end loop;
end;
$$;

-- -----------------------------------------------------------------------------
-- 6. Privilegios y políticas. Las tablas nuevas son de SOLO LECTURA desde la
--    API: se escriben únicamente con las funciones de la sección 7.
-- -----------------------------------------------------------------------------

-- Configuración: la lee todo el personal activo (la pantalla de cobro muestra el cargo).
grant select on public.cash_settings to authenticated;
create policy cash_settings_select_staff on public.cash_settings
  for select to authenticated
  using (private.is_active_staff());

-- Descuentos: quien administra la agenda (cajero en turno o administrador).
grant select on public.appointment_discounts to authenticated;
create policy appointment_discounts_select on public.appointment_discounts
  for select to authenticated
  using (private.can_manage_appointments());

-- Cobros: los de los turnos que se ven (RLS de cash_shifts).
grant select on public.appointment_payments to authenticated;
create policy appointment_payments_select on public.appointment_payments
  for select to authenticated
  using (exists (
    select 1 from public.cash_shifts s where s.id = appointment_payments.cash_shift_id
  ));

-- Turnos: el administrador los ve todos (para revisar y cerrar).
create policy cash_shifts_select_admin on public.cash_shifts
  for select to authenticated
  using (private.current_has_role('admin'));

-- El turno ya no se cierra con UPDATE directo: solo con cerrar_turno, que
-- calcula el esperado y registra el contado.
drop policy cash_shifts_close_own_open on public.cash_shifts;
revoke update on public.cash_shifts from authenticated;

-- -----------------------------------------------------------------------------
-- 7. Funciones.
-- -----------------------------------------------------------------------------

-- 7.1 Efectivo esperado de un turno. Interna: no se llama por RPC (la usan
--     cerrar_turno y resumen_turno, que validan quién pregunta).
create or replace function public.calcular_efectivo_esperado(p_cash_shift_id uuid)
returns numeric
language sql
stable
set search_path = ''
as $$
  select s.opening_float
       + coalesce((select sum(p.cash_amount)
                   from public.appointment_payments p
                   where p.cash_shift_id = s.id), 0)
  from public.cash_shifts s
  where s.id = p_cash_shift_id;
$$;

comment on function public.calcular_efectivo_esperado(uuid) is
  'Interna: fondo inicial + efectivo de los cobros del turno (incluye el cargo por tarjeta pagado en efectivo).';

-- 7.2 Turno abierto de la tienda (a lo más uno, por cash_shifts_one_open_idx).
--     Interna: no se llama por RPC.
create or replace function public.turno_abierto_tienda()
returns uuid
language sql
stable
set search_path = ''
as $$
  select s.id from public.cash_shifts s where s.status = 'open' limit 1;
$$;

comment on function public.turno_abierto_tienda() is
  'Interna: id del único turno abierto de la tienda, o null.';

-- 7.3 "Cajero en turno" = cajero con el rol activo y el turno de la tienda
--     abierto. Misma firma, mismo esquema privado y mismos permisos que en 0013
--     (create or replace conserva el EXECUTE para authenticated que necesitan
--     las políticas). SECURITY DEFINER: lee cash_shifts sin depender de RLS.
create or replace function private.current_open_shift_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select public.turno_abierto_tienda()
  where public.has_role((select auth.uid()), 'cashier');
$$;

comment on function private.current_open_shift_id() is
  'Turno abierto de la tienda si el usuario de la sesión es cajero activo; si no, null. Define "cajero en turno" (0019).';

-- 7.4 Abre el turno de la tienda a nombre del cajero de la sesión (y el día, si no existe).
--     SECURITY INVOKER: lo limitan las políticas de daily_closings y cash_shifts
--     de 0013 (solo cajero, a su nombre). El fondo inicial va en pesos enteros.
create or replace function public.abrir_turno(p_shift_type text, p_opening_float numeric)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_date   date := (now() at time zone 'America/Mazatlan')::date;
  v_day_id uuid;
  v_status text;
  v_id     uuid := gen_random_uuid();
begin
  if not coalesce(private.current_has_role('cashier'), false) then
    raise exception 'Solo un cajero abre turno.' using errcode = '42501';
  end if;

  if p_shift_type is null or p_shift_type not in ('morning', 'afternoon', 'sunday') then
    raise exception 'Tipo de turno no válido.' using errcode = '22023';
  end if;

  if p_opening_float is null or p_opening_float < 0 or p_opening_float <> round(p_opening_float) then
    raise exception 'El fondo inicial debe ser un monto en pesos enteros, cero o mayor.'
      using errcode = '23514', hint = 'monto_invalido';
  end if;

  insert into public.daily_closings (business_date)
  values (v_date)
  on conflict (business_date) do nothing;

  select d.id, d.status into v_day_id, v_status
  from public.daily_closings d
  where d.business_date = v_date;

  if v_day_id is null then
    raise exception 'No se pudo abrir el día de operación.' using errcode = '42501';
  end if;
  if v_status <> 'open' then
    raise exception 'El día de operación ya está cerrado.'
      using errcode = '23514', hint = 'dia_cerrado';
  end if;

  insert into public.cash_shifts (id, daily_closing_id, cashier_id, shift_type, opening_float)
  values (v_id, v_day_id, (select auth.uid()), p_shift_type, p_opening_float);

  return v_id;
end;
$$;

comment on function public.abrir_turno(text, numeric) is
  'RPC (SECURITY INVOKER): abre el turno de la tienda a nombre del cajero de la sesión, con su fondo inicial. Rechazado (23505) si ya hay uno abierto.';

-- 7.5 Descuento de una cita. SOLO el administrador, con su propia sesión.
create or replace function public.autorizar_descuento(
  p_appointment_id uuid,
  p_amount         numeric,
  p_reason         text
)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_status text;
  v_price  numeric;
  v_reason text := nullif(btrim(p_reason, E' \t\r\n'), '');
  v_id     uuid := gen_random_uuid();
begin
  if not coalesce(private.current_has_role('admin'), false) then
    raise exception 'Solo el administrador autoriza descuentos.' using errcode = '42501';
  end if;

  select a.status into v_status
  from public.appointments a
  where a.id = p_appointment_id
  for update;

  if not found then
    raise exception 'La cita no existe.' using errcode = 'P0002';
  end if;
  if v_status not in ('scheduled', 'in_progress', 'completed') then
    raise exception 'Solo se descuenta una cita que no se ha cobrado ni cancelado.'
      using errcode = '23514', hint = 'cita_no_cobrable';
  end if;

  select coalesce(sum(s.quoted_price), 0) into v_price
  from public.appointment_services s
  where s.appointment_id = p_appointment_id;

  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount) or p_amount > v_price then
    raise exception 'El descuento debe ser en pesos enteros, mayor que cero y no mayor que el precio.'
      using errcode = '23514', hint = 'monto_invalido';
  end if;
  if v_reason is null or length(v_reason) > 200 then
    raise exception 'El descuento necesita un motivo de hasta 200 caracteres.'
      using errcode = '23514', hint = 'motivo_descuento';
  end if;

  if exists (select 1 from public.appointment_discounts d where d.appointment_id = p_appointment_id) then
    raise exception 'La cita ya tiene un descuento.'
      using errcode = '23505', hint = 'descuento_existente';
  end if;

  insert into public.appointment_discounts (id, appointment_id, amount, reason, authorized_by)
  values (v_id, p_appointment_id, p_amount, v_reason, (select auth.uid()));

  return v_id;
end;
$$;

comment on function public.autorizar_descuento(uuid, numeric, text) is
  'RPC (SECURITY DEFINER): registra el descuento de una cita. Solo el administrador en sesión.';

-- 7.6 Cobra una cita terminada.
--
--   p_payments: arreglo JSON con 1 o 2 cobros (2 = pago mixto, métodos
--   distintos). Cada uno:
--     { "method": "cash" | "card" | "transfer",
--       "amount": pesos del servicio que paga este cobro, YA con descuento
--                 (opcional si es un solo cobro: se toma el total),
--       "tip": propina (opcional, 0),
--       "card_fee_method": "card" | "cash" (solo tarjeta; por omisión "card"),
--       "terminal_voucher": número de recibo de la terminal (OBLIGATORIO con
--                           tarjeta; prohibido con otro método) }
--   La suma de "amount" debe ser precio − descuento. El descuento va completo
--   en el primer cobro. La comisión total se calcula sobre el precio completo
--   y se reparte: cada cobro la suya redondeada, el último el resto (así la
--   suma es exacta).
create or replace function public.cobrar_cita(p_appointment_id uuid, p_payments jsonb)
returns uuid[]
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid        uuid := (select auth.uid());
  v_appt       public.appointments%rowtype;
  v_shift_id   uuid;
  v_price      numeric;
  v_discount   numeric;
  v_fee        numeric;
  v_rate       numeric;
  v_commission numeric;
  v_assigned   numeric := 0;
  v_count      integer;
  v_sum        numeric := 0;
  v_item       jsonb;
  v_method     text;
  v_amount     numeric;
  v_tip        numeric;
  v_fee_method text;
  v_voucher    text;
  v_service    numeric;
  v_row_disc   numeric;
  v_row_fee    numeric;
  v_row_comm   numeric;
  v_ids        uuid[] := '{}';
  v_id         uuid;
  i            integer;
begin
  -- Quién: un cajero (rol activo) o el administrador.
  if not (coalesce(private.current_has_role('cashier'), false)
          or coalesce(private.current_has_role('admin'), false)) then
    raise exception 'Solo los cajeros y el administrador cobran.' using errcode = '42501';
  end if;

  -- Dónde: el turno abierto de la tienda, para todos. Sin turno, no se cobra.
  v_shift_id := public.turno_abierto_tienda();
  if v_shift_id is null then
    raise exception 'No hay un turno de caja abierto para registrar el cobro.'
      using errcode = '23514', hint = 'sin_turno';
  end if;

  select * into v_appt from public.appointments where id = p_appointment_id for update;
  if not found then
    raise exception 'La cita no existe.' using errcode = 'P0002';
  end if;
  if v_appt.status = 'paid' then
    raise exception 'La cita ya está cobrada.' using errcode = '23514', hint = 'cita_cobrada';
  end if;
  if v_appt.status = 'cancelled' then
    raise exception 'Una cita cancelada no se cobra.' using errcode = '23514', hint = 'cita_cancelada';
  end if;
  if v_appt.status <> 'completed' then
    raise exception 'Solo se cobra una cita terminada.' using errcode = '23514', hint = 'cita_no_terminada';
  end if;

  select coalesce(sum(s.quoted_price), 0) into v_price
  from public.appointment_services s
  where s.appointment_id = p_appointment_id;

  if v_price <= 0 or v_price <> round(v_price) then
    raise exception 'El precio de la cita debe ser mayor que cero y en pesos enteros.'
      using errcode = '23514', hint = 'precio_invalido';
  end if;

  select coalesce((select d.amount from public.appointment_discounts d
                   where d.appointment_id = p_appointment_id), 0)
    into v_discount;
  -- Los servicios se pueden corregir después de autorizar el descuento.
  if v_discount > v_price then
    raise exception 'El descuento autorizado es mayor que el precio actual de la cita.'
      using errcode = '23514', hint = 'descuento_mayor';
  end if;
  select c.card_fee into v_fee from public.cash_settings c where c.id;
  v_fee := coalesce(v_fee, 0);

  -- Comisión: 100 % si el barbero es el dueño (rol admin activo), si no 55 %.
  select case when b.profile_id is not null and public.has_role(b.profile_id, 'admin')
              then 100 else 55 end
    into v_rate
  from public.barbers b
  where b.id = v_appt.barber_id;
  v_commission := round(v_price * v_rate / 100);

  -- Validación de los cobros.
  if p_payments is null or jsonb_typeof(p_payments) <> 'array' then
    raise exception 'Faltan los datos del cobro.' using errcode = '22023';
  end if;
  v_count := jsonb_array_length(p_payments);
  if v_count not in (1, 2) then
    raise exception 'Un cobro lleva una forma de pago, o dos si es mixto.'
      using errcode = '23514', hint = 'pagos_invalidos';
  end if;
  if v_count = 2 and p_payments -> 0 ->> 'method' is not distinct from p_payments -> 1 ->> 'method' then
    raise exception 'Un pago mixto usa dos formas de pago distintas.'
      using errcode = '23514', hint = 'pagos_invalidos';
  end if;

  for i in 0 .. v_count - 1 loop
    v_item := p_payments -> i;
    begin
      v_amount := coalesce((v_item ->> 'amount')::numeric,
                           case when v_count = 1 then v_price - v_discount end);
      v_tip    := coalesce((v_item ->> 'tip')::numeric, 0);
    exception when invalid_text_representation then
      raise exception 'Los montos deben ser números.' using errcode = '23514', hint = 'monto_invalido';
    end;
    if (v_item ->> 'method') is null or (v_item ->> 'method') not in ('cash', 'card', 'transfer') then
      raise exception 'Forma de pago no válida.' using errcode = '23514', hint = 'pagos_invalidos';
    end if;
    if v_amount is null or v_amount < 0 or v_amount <> round(v_amount)
       or v_tip < 0 or v_tip <> round(v_tip) then
      raise exception 'Los montos deben ser en pesos enteros, cero o mayores.'
        using errcode = '23514', hint = 'monto_invalido';
    end if;
    if v_count = 2 and v_amount + v_tip = 0 then
      raise exception 'Cada parte de un pago mixto debe cobrar algo.'
        using errcode = '23514', hint = 'pagos_invalidos';
    end if;
    if (v_item ->> 'method') <> 'card'
       and ((v_item ->> 'card_fee_method') is not null or (v_item ->> 'terminal_voucher') is not null) then
      raise exception 'El cargo y el comprobante de tarjeta solo aplican a pagos con tarjeta.'
        using errcode = '23514', hint = 'pagos_invalidos';
    end if;
    if (v_item ->> 'method') = 'card'
       and nullif(btrim(v_item ->> 'terminal_voucher', E' \t\r\n'), '') is null then
      raise exception 'El cobro con tarjeta necesita el número de recibo de la terminal.'
        using errcode = '23514', hint = 'recibo_requerido';
    end if;
    if length(btrim(v_item ->> 'terminal_voucher', E' \t\r\n')) > 40 then
      raise exception 'El número de recibo admite hasta 40 caracteres.'
        using errcode = '23514', hint = 'recibo_largo';
    end if;
    if (v_item ->> 'card_fee_method') is not null and (v_item ->> 'card_fee_method') not in ('cash', 'card') then
      raise exception 'Forma de pago del cargo por tarjeta no válida.'
        using errcode = '23514', hint = 'pagos_invalidos';
    end if;
    v_sum := v_sum + v_amount;
  end loop;

  if v_sum <> v_price - v_discount then
    raise exception 'Los cobros deben sumar el precio con descuento (%).', v_price - v_discount
      using errcode = '23514', hint = 'suma_distinta';
  end if;

  -- Registro.
  for i in 0 .. v_count - 1 loop
    v_item       := p_payments -> i;
    v_method     := v_item ->> 'method';
    v_amount     := coalesce((v_item ->> 'amount')::numeric, v_price - v_discount);
    v_tip        := coalesce((v_item ->> 'tip')::numeric, 0);
    v_row_disc   := case when i = 0 then v_discount else 0 end;
    v_service    := v_amount + v_row_disc;
    v_row_fee    := case when v_method = 'card' then v_fee else 0 end;
    v_fee_method := case when v_row_fee > 0 then coalesce(v_item ->> 'card_fee_method', 'card') end;
    v_voucher    := case when v_method = 'card'
                         then nullif(btrim(v_item ->> 'terminal_voucher', E' \t\r\n'), '') end;
    v_row_comm   := case when i = v_count - 1
                         then v_commission - v_assigned
                         else round(v_service * v_rate / 100) end;
    v_assigned   := v_assigned + v_row_comm;
    v_id         := gen_random_uuid();

    insert into public.appointment_payments (
      id, appointment_id, cash_shift_id, barber_id, method,
      service_amount, discount_amount, tip_amount, card_fee, card_fee_method,
      total_amount, commission_rate, commission_amount, terminal_voucher, charged_by
    ) values (
      v_id, p_appointment_id, v_shift_id, v_appt.barber_id, v_method,
      v_service, v_row_disc, v_tip, v_row_fee, v_fee_method,
      v_service - v_row_disc + v_tip + v_row_fee, v_rate, v_row_comm, v_voucher, v_uid
    );
    v_ids := v_ids || v_id;
  end loop;

  -- completed → paid (apply_appointment_status lo permite; como esta función es
  -- SECURITY DEFINER, guard_appointment_update no lo bloquea).
  update public.appointments
  set status = 'paid', updated_by = v_uid
  where id = p_appointment_id;

  return v_ids;
end;
$$;

comment on function public.cobrar_cita(uuid, jsonb) is
  'RPC (SECURITY DEFINER): cobra una cita terminada (1 o 2 formas de pago) en el turno abierto de la tienda y la marca cobrada. Cajeros o administrador.';

-- 7.7 Cierra el turno: cualquier cajero con sesión (rol activo) o el
--     administrador. closed_by = quien lo cierra.
create or replace function public.cerrar_turno(
  p_cash_shift_id uuid,
  p_counted_cash  numeric,
  p_notes         text default null
)
returns table (expected_cash numeric, counted_cash numeric, cash_difference numeric)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := (select auth.uid());
  v_shift    public.cash_shifts%rowtype;
  v_expected numeric;
  v_notes    text := nullif(btrim(p_notes, E' \t\r\n'), '');
begin
  select * into v_shift from public.cash_shifts s where s.id = p_cash_shift_id for update;
  if not found then
    raise exception 'El turno no existe.' using errcode = 'P0002';
  end if;

  if not (coalesce(private.current_has_role('cashier'), false)
          or coalesce(private.current_has_role('admin'), false)) then
    raise exception 'Solo un cajero o el administrador cierran el turno.' using errcode = '42501';
  end if;

  if v_shift.status = 'closed' then
    raise exception 'Un turno cerrado no se modifica.'
      using errcode = '23514', hint = 'turno_cerrado';
  end if;

  if p_counted_cash is null or p_counted_cash < 0 or p_counted_cash <> round(p_counted_cash) then
    raise exception 'El efectivo contado debe ser en pesos enteros, cero o mayor.'
      using errcode = '23514', hint = 'monto_invalido';
  end if;

  v_expected := public.calcular_efectivo_esperado(p_cash_shift_id);

  if p_counted_cash <> v_expected and v_notes is null then
    raise exception 'Hay diferencia entre lo contado y lo esperado: explica el motivo.'
      using errcode = '23514', hint = 'diferencia_sin_nota';
  end if;
  if length(v_notes) > 300 then
    raise exception 'La nota de cierre admite hasta 300 caracteres.'
      using errcode = '23514', hint = 'nota_larga';
  end if;

  update public.cash_shifts s
  set status        = 'closed',
      closed_at     = now(),
      closed_by     = v_uid,
      expected_cash = v_expected,
      counted_cash  = p_counted_cash,
      closing_notes = v_notes
  where s.id = p_cash_shift_id;

  return query select v_expected, p_counted_cash, p_counted_cash - v_expected;
end;
$$;

comment on function public.cerrar_turno(uuid, numeric, text) is
  'RPC (SECURITY DEFINER): cierra un turno con el efectivo contado; calcula esperado y diferencia. Cualquier cajero o el administrador.';

-- 7.8 Resumen de un turno: cobros por método, esperado y, si ya cerró, contado
--     y diferencia. Cualquier cajero o el administrador (incluye el nombre de
--     quien abrió, que profiles no deja leer).
create or replace function public.resumen_turno(p_cash_shift_id uuid)
returns table (
  cash_shift_id   uuid,
  cashier_id      uuid,
  cashier_name    text,
  shift_type      text,
  status          text,
  opened_at       timestamptz,
  closed_at       timestamptz,
  opening_float   numeric,
  payments_count  integer,
  cash_total      numeric,
  card_total      numeric,
  transfer_total  numeric,
  tips_total      numeric,
  card_fees_total numeric,
  card_fees_cash  numeric,
  discounts_total numeric,
  expected_cash   numeric,
  counted_cash    numeric,
  cash_difference numeric,
  closing_notes   text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not (coalesce(private.current_has_role('cashier'), false)
          or coalesce(private.current_has_role('admin'), false)) then
    raise exception 'Solo los cajeros y el administrador ven el resumen del turno.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.cash_shifts s where s.id = p_cash_shift_id) then
    raise exception 'El turno no existe.' using errcode = 'P0002';
  end if;

  return query
    select s.id,
           s.cashier_id,
           pr.full_name,
           s.shift_type,
           s.status,
           s.opened_at,
           s.closed_at,
           s.opening_float,
           coalesce(count(p.id), 0)::integer,
           coalesce(sum(p.total_amount) filter (where p.method = 'cash'), 0),
           coalesce(sum(p.total_amount) filter (where p.method = 'card'), 0),
           coalesce(sum(p.total_amount) filter (where p.method = 'transfer'), 0),
           coalesce(sum(p.tip_amount), 0),
           coalesce(sum(p.card_fee), 0),
           coalesce(sum(p.card_fee) filter (where p.card_fee_method = 'cash'), 0),
           coalesce(sum(p.discount_amount), 0),
           -- Cerrado: el esperado que se guardó. Abierto: el de este momento.
           coalesce(s.expected_cash, public.calcular_efectivo_esperado(s.id)),
           s.counted_cash,
           s.cash_difference,
           s.closing_notes
    from public.cash_shifts s
    join public.profiles pr on pr.id = s.cashier_id
    left join public.appointment_payments p on p.cash_shift_id = s.id
    where s.id = p_cash_shift_id
    group by s.id, pr.full_name;
end;
$$;

comment on function public.resumen_turno(uuid) is
  'RPC (SECURITY DEFINER): totales del turno por forma de pago, efectivo esperado y cierre. Cajeros o administrador.';

-- Supabase concede EXECUTE a todos por defecto: se revoca y se concede solo a
-- los usuarios con sesión (las internas, a nadie).
revoke execute on function public.calcular_efectivo_esperado(uuid)           from public, anon, authenticated;
revoke execute on function public.turno_abierto_tienda()                     from public, anon, authenticated;
revoke execute on function public.abrir_turno(text, numeric)                 from public, anon, authenticated;
revoke execute on function public.autorizar_descuento(uuid, numeric, text)   from public, anon, authenticated;
revoke execute on function public.cobrar_cita(uuid, jsonb)                   from public, anon, authenticated;
revoke execute on function public.cerrar_turno(uuid, numeric, text)          from public, anon, authenticated;
revoke execute on function public.resumen_turno(uuid)                        from public, anon, authenticated;
grant execute on function public.abrir_turno(text, numeric)                  to authenticated;
grant execute on function public.autorizar_descuento(uuid, numeric, text)    to authenticated;
grant execute on function public.cobrar_cita(uuid, jsonb)                    to authenticated;
grant execute on function public.cerrar_turno(uuid, numeric, text)           to authenticated;
grant execute on function public.resumen_turno(uuid)                         to authenticated;

-- -----------------------------------------------------------------------------
-- 8. Comprobaciones: la migración se detiene si algo quedó abierto de más.
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
begin
  -- Ninguna tabla de public sin RLS.
  select string_agg(c.relname, ', ') into v_list
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity;
  if v_list is not null then
    raise exception 'Tablas de public sin RLS: %', v_list;
  end if;

  -- anon sigue sin ningún privilegio sobre tablas ni vistas de public.
  select string_agg(c.relname, ', ') into v_list
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'v')
    and (has_table_privilege('anon', c.oid, 'select, insert, update, delete, truncate, references, trigger')
      or has_any_column_privilege('anon', c.oid, 'select, insert, update, references'));
  if v_list is not null then
    raise exception 'anon tiene privilegios sobre: %', v_list;
  end if;

  -- Cobros, descuentos, configuración y turnos: nadie los escribe ni borra
  -- directamente desde la API (los turnos solo se abren con INSERT, 0013).
  select string_agg(t, ', ') into v_list
  from unnest(array['appointment_payments', 'appointment_discounts', 'cash_settings']) as t
  where has_table_privilege('authenticated', format('public.%I', t), 'insert, update, delete, truncate')
     or has_any_column_privilege('authenticated', format('public.%I', t), 'insert, update');
  if v_list is not null then
    raise exception 'authenticated no debe poder escribir en: %', v_list;
  end if;

  if has_table_privilege('authenticated', 'public.cash_shifts', 'update, delete, truncate')
     or has_any_column_privilege('authenticated', 'public.cash_shifts', 'update') then
    raise exception 'authenticated no debe poder modificar ni borrar turnos: se cierran con cerrar_turno.';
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
     'abrir_turno, autorizar_descuento, cerrar_turno, cobrar_cita, create_appointment, list_appointment_cancellers, list_barber_names, list_users, resumen_turno, set_user_active, set_user_roles, update_appointment' then
    raise exception 'Funciones de public ejecutables por authenticated: %', v_list;
  end if;

  select string_agg(p.proname, ', ' order by p.proname) into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prosecdef
    and has_function_privilege('authenticated', p.oid, 'execute');
  if v_list is distinct from
     'autorizar_descuento, cerrar_turno, cobrar_cita, list_appointment_cancellers, list_barber_names, list_users, resumen_turno, set_user_active, set_user_roles' then
    raise exception 'RPC con SECURITY DEFINER: %', v_list;
  end if;

  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and not coalesce(p.proconfig, '{}') @> array['search_path=""'];
  if v_list is not null then
    raise exception 'Funciones de public sin search_path vacío: %', v_list;
  end if;

  -- Los triggers e índices nuevos existen.
  select string_agg(t, ', ') into v_list
  from unnest(array[
    'appointment_payments_append_only', 'appointment_discounts_append_only',
    'cash_settings_prevent_delete', 'cash_shifts_guard_change',
    'appointment_payments_audit', 'appointment_discounts_audit', 'cash_settings_audit'
  ]) as t
  where not exists (select 1 from pg_trigger g where g.tgname = t and not g.tgisinternal);
  if v_list is not null then
    raise exception 'Faltan triggers: %', v_list;
  end if;

  -- Un solo turno abierto en la tienda: el índice de 0005 sigue y no hay uno por cajero.
  if to_regclass('public.cash_shifts_one_open_idx') is null then
    raise exception 'Falta cash_shifts_one_open_idx (un solo turno abierto en la tienda).';
  end if;
  if to_regclass('public.cash_shifts_one_open_per_cashier_idx') is not null then
    raise exception 'No debe existir un índice de turno abierto por cajero.';
  end if;

  -- "Cajero en turno" usa el turno de la tienda, no el turno a nombre del cajero.
  if pg_get_functiondef('private.current_open_shift_id()'::regprocedure) not ilike '%public.turno_abierto_tienda()%'
     or pg_get_functiondef('private.current_open_shift_id()'::regprocedure) not ilike '%public.has_role(%''cashier'')%' then
    raise exception 'private.current_open_shift_id no usa el turno de la tienda con public.has_role.';
  end if;
  if not has_function_privilege('authenticated', 'private.current_open_shift_id()', 'execute')
     or has_function_privilege('anon', 'private.current_open_shift_id()', 'execute') then
    raise exception 'private.current_open_shift_id: EXECUTE solo para authenticated.';
  end if;

  if (select card_fee from public.cash_settings where id) is distinct from 3 then
    raise exception 'El cargo por tarjeta inicial debe ser $3.';
  end if;
end;
$$;
