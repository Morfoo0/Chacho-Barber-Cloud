-- =============================================================================
-- 0008 · Pago de cajeros: cashier_pay_rates, cashier_payments
--
-- Pago POR TURNO (P1): $200 por turno de lunes a sábado y $300 por el turno de
-- domingo. Cada pago se liga a un turno; una cajera que cubre mañana y tarde
-- cobra dos turnos.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- cashier_pay_rates: tarifas con vigencia. La vigente para un turno es la de
-- mayor effective_from <= fecha del turno. Las tarifas iniciales se cargan en
-- seed.sql (requieren un perfil en created_by).
-- -----------------------------------------------------------------------------
create table public.cashier_pay_rates (
  id             uuid primary key default gen_random_uuid(),
  -- 'sunday' para shift_type = 'sunday'; 'monday_saturday' para mañana y tarde.
  day_type       text not null check (day_type in ('monday_saturday', 'sunday')),
  amount         numeric(12,2) not null check (amount > 0),
  effective_from date not null,
  created_by     uuid not null references public.profiles (id) on delete restrict,
  created_at     timestamptz not null default now(),
  unique (day_type, effective_from)
);

-- -----------------------------------------------------------------------------
-- cashier_payments: un pago por turno trabajado. La cajera y la fecha salen
-- del turno (cash_shifts.cashier_id y daily_closings.business_date).
-- -----------------------------------------------------------------------------
create table public.cashier_payments (
  id               uuid primary key default gen_random_uuid(),
  cash_shift_id    uuid not null unique references public.cash_shifts (id) on delete restrict,
  pay_rate_id      uuid not null references public.cashier_pay_rates (id) on delete restrict,
  -- Copia del importe de la tarifa aplicada.
  amount           numeric(12,2) not null check (amount > 0),
  paid_at          timestamptz,
  paid_by          uuid references public.profiles (id) on delete restrict,
  -- Una salida de efectivo puede cubrir varios turnos (P22).
  cash_movement_id uuid references public.cash_movements (id) on delete restrict,
  created_at       timestamptz not null default now(),
  constraint cashier_payments_paid_chk check ((paid_at is null) = (paid_by is null))
);

create index cashier_payments_pay_rate_id_idx on public.cashier_payments (pay_rate_id);
create index cashier_payments_cash_movement_id_idx on public.cashier_payments (cash_movement_id);
create index cashier_payments_paid_at_idx on public.cashier_payments (paid_at);

-- La tarifa corresponde al tipo de turno y el importe es la copia de la tarifa.
create or replace function public.check_cashier_payment()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_shift_type text;
  v_rate       public.cashier_pay_rates%rowtype;
begin
  select shift_type into v_shift_type from public.cash_shifts where id = new.cash_shift_id;
  select * into v_rate from public.cashier_pay_rates where id = new.pay_rate_id;

  if v_rate.day_type <> (case when v_shift_type = 'sunday' then 'sunday' else 'monday_saturday' end) then
    raise exception 'La tarifa (%) no corresponde al tipo de turno (%).', v_rate.day_type, v_shift_type
      using errcode = '23514';
  end if;

  if new.amount <> v_rate.amount then
    raise exception 'El importe (%) debe ser el de la tarifa aplicada (%).', new.amount, v_rate.amount
      using errcode = '23514';
  end if;

  return new;
end;
$$;

create trigger cashier_payments_check
  before insert or update of cash_shift_id, pay_rate_id, amount on public.cashier_payments
  for each row execute function public.check_cashier_payment();
