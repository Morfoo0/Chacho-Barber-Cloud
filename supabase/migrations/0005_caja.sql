-- =============================================================================
-- 0005 · Caja: daily_closings, cash_shifts, shift_handoffs, cash_movements
--
-- Cuadre DIARIO con dos turnos (P11): lunes a sábado hay turno de mañana y de
-- tarde; domingo, un solo turno. La mañana deja una nota de entrega y la tarde
-- verifica su fondo inicial (shift_handoffs). El conteo, el efectivo esperado y
-- la diferencia se guardan una vez al día, en daily_closings.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- daily_closings: día de operación, cuadre diario, sobres y folio.
-- -----------------------------------------------------------------------------
create table public.daily_closings (
  id                        uuid primary key default gen_random_uuid(),
  -- Día de negocio por fecha local; zona horaria pendiente (P24).
  business_date             date not null unique,
  -- Se asigna al cerrar; formato pendiente (P4).
  folio                     text unique,
  status                    text not null default 'open'
                            check (status in ('open', 'closed')),
  -- Cuadre diario (P11).
  expected_cash_snapshot    numeric(12,2),
  counted_cash              numeric(12,2) check (counted_cash >= 0),
  difference_responsible_id uuid references public.profiles (id) on delete restrict,
  difference_notes          text,
  -- Sobres del corte diario. Qué va en el de caja y en el de barberos: P31.
  envelope_register_amount  numeric(12,2) check (envelope_register_amount >= 0),
  envelope_barbers_amount   numeric(12,2) check (envelope_barbers_amount >= 0),
  envelope_products_amount  numeric(12,2) check (envelope_products_amount >= 0),
  closed_at                 timestamptz,
  closed_by                 uuid references public.profiles (id) on delete restrict,
  notes                     text,
  created_at                timestamptz not null default now(),

  -- Un día cerrado tiene folio, responsable, cuadre y los tres sobres.
  constraint daily_closings_closed_chk check (
    status <> 'closed' or (
          folio is not null
      and closed_at is not null
      and closed_by is not null
      and expected_cash_snapshot is not null
      and counted_cash is not null
      and envelope_register_amount is not null
      and envelope_barbers_amount is not null
      and envelope_products_amount is not null
    )
  ),
  -- La diferencia debe ser $0; si no, se exigen responsable y explicación.
  -- (coalesce evita que un NULL haga pasar el CHECK.)
  constraint daily_closings_difference_chk check (
       counted_cash is null
    or expected_cash_snapshot is null
    or counted_cash = expected_cash_snapshot
    or (difference_responsible_id is not null
        and coalesce(length(trim(difference_notes)), 0) > 0)
  )
);

-- -----------------------------------------------------------------------------
-- cash_shifts: turno de caja. Solo uno abierto a la vez (un cajero activo).
-- -----------------------------------------------------------------------------
create table public.cash_shifts (
  id               uuid primary key default gen_random_uuid(),
  daily_closing_id uuid not null references public.daily_closings (id) on delete restrict,
  cashier_id       uuid not null references public.profiles (id) on delete restrict,
  shift_type       text not null check (shift_type in ('morning', 'afternoon', 'sunday')),
  status           text not null default 'open' check (status in ('open', 'closed')),
  opened_at        timestamptz not null default now(),
  -- En la tarde, normalmente es lo verificado en shift_handoffs. NO se exige
  -- por restricción mientras P12 siga abierta (ver shift_handoffs).
  opening_float    numeric(12,2) not null check (opening_float >= 0),
  closed_at        timestamptz,
  created_at       timestamptz not null default now(),
  unique (daily_closing_id, shift_type),
  constraint cash_shifts_closed_chk check ((status = 'closed') = (closed_at is not null))
);

-- Solo un turno abierto en toda la barbería.
create unique index cash_shifts_one_open_idx on public.cash_shifts (status) where status = 'open';
create index cash_shifts_cashier_id_idx on public.cash_shifts (cashier_id);
create index cash_shifts_opened_at_idx on public.cash_shifts (opened_at);

-- -----------------------------------------------------------------------------
-- shift_handoffs: entrega de turno de lunes a sábado (P11).
--
-- PENDIENTE P12: no está confirmado si en la entrega se retira parte del
-- efectivo (por ejemplo, a un sobre) o si todo pasa como fondo de la tarde.
-- Por eso:
--   * withdrawn_amount es OPCIONAL (nulo = no se registró retiro).
--   * No se exige que cash_shifts.opening_float de la tarde sea igual a
--     verified_amount; esa regla se agrega cuando se resuelva P12.
-- -----------------------------------------------------------------------------
create table public.shift_handoffs (
  id                 uuid primary key default gen_random_uuid(),
  -- Turno que entrega (mañana) y turno que recibe (tarde). Las cajeras se
  -- obtienen de cash_shifts.cashier_id de cada turno.
  from_shift_id      uuid not null unique references public.cash_shifts (id) on delete restrict,
  to_shift_id        uuid unique references public.cash_shifts (id) on delete restrict,
  delivered_amount   numeric(12,2) not null check (delivered_amount >= 0),
  handoff_note       text not null check (length(trim(handoff_note)) > 0),
  delivered_at       timestamptz not null default now(),
  -- P12 (abierta): efectivo retirado del cajón al entregar. Opcional.
  withdrawn_amount   numeric(12,2) check (withdrawn_amount >= 0),
  verified_amount    numeric(12,2) check (verified_amount >= 0),
  verified_at        timestamptz,
  verification_notes text,
  created_at         timestamptz not null default now(),

  constraint shift_handoffs_distinct_chk check (to_shift_id <> from_shift_id),
  -- La verificación se registra completa o no se registra.
  constraint shift_handoffs_verification_chk check (
        (to_shift_id is null) = (verified_amount is null)
    and (to_shift_id is null) = (verified_at is null)
  ),
  -- Si lo contado no coincide con lo entregado, se explica.
  constraint shift_handoffs_mismatch_chk check (
       verified_amount is null
    or verified_amount = delivered_amount
    or coalesce(length(trim(verification_notes)), 0) > 0
  )
);

comment on column public.shift_handoffs.withdrawn_amount is
  'PENDIENTE P12: efectivo retirado en la entrega de turno. Opcional hasta que se confirme la regla.';

-- La entrega va de la mañana a la tarde del mismo día.
create or replace function public.check_shift_handoff()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_from public.cash_shifts%rowtype;
  v_to   public.cash_shifts%rowtype;
begin
  select * into v_from from public.cash_shifts where id = new.from_shift_id;
  if v_from.shift_type <> 'morning' then
    raise exception 'La entrega de turno debe salir de un turno de mañana.'
      using errcode = '23514';
  end if;

  if new.to_shift_id is not null then
    select * into v_to from public.cash_shifts where id = new.to_shift_id;
    if v_to.shift_type <> 'afternoon' then
      raise exception 'La entrega de turno debe recibirla un turno de tarde.'
        using errcode = '23514';
    end if;
    if v_to.daily_closing_id <> v_from.daily_closing_id then
      raise exception 'La entrega de turno debe ser entre turnos del mismo día.'
        using errcode = '23514';
    end if;
  end if;

  return new;
end;
$$;

create trigger shift_handoffs_check
  before insert or update on public.shift_handoffs
  for each row execute function public.check_shift_handoff();

-- -----------------------------------------------------------------------------
-- cash_movements: entradas y salidas de efectivo que no son cobros.
-- La dirección se deduce del tipo: solo 'income' es entrada.
-- Tipos genéricos de gasto/ingreso pendientes (P20); origen del dinero (P22).
-- -----------------------------------------------------------------------------
create table public.cash_movements (
  id            uuid primary key default gen_random_uuid(),
  cash_shift_id uuid not null references public.cash_shifts (id) on delete restrict,
  movement_type text not null check (movement_type in (
                  'barber_loan', 'barber_settlement', 'cashier_payment',
                  'purchase', 'expense', 'income')),
  amount        numeric(12,2) not null check (amount > 0),
  description   text,
  created_by    uuid not null references public.profiles (id) on delete restrict,
  created_at    timestamptz not null default now(),
  constraint cash_movements_description_chk check (
       movement_type not in ('expense', 'income')
    or coalesce(length(trim(description)), 0) > 0
  )
);

create index cash_movements_cash_shift_id_idx on public.cash_movements (cash_shift_id);
create index cash_movements_created_at_idx on public.cash_movements (created_at);
