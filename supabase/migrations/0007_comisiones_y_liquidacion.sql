-- =============================================================================
-- 0007 · Comisiones y liquidación: barber_settlements, commissions,
--        barber_deductions, barber_pending_balances
-- =============================================================================

-- -----------------------------------------------------------------------------
-- barber_settlements: liquidación semanal de un barbero. Su total se obtiene
-- de las filas ligadas (comisiones, propinas, saldos y descuentos).
-- Día de pago y semana pendientes (P2); liquidación del dueño (P27).
-- -----------------------------------------------------------------------------
create table public.barber_settlements (
  id               uuid primary key default gen_random_uuid(),
  barber_id        uuid not null references public.barbers (id) on delete restrict,
  period_start     date not null,
  period_end       date not null,
  -- Dinero entregado realmente. Si es menor al total, la diferencia se
  -- registra como saldo pendiente con origin_settlement_id = esta liquidación.
  paid_amount      numeric(12,2) not null check (paid_amount >= 0),
  paid_at          timestamptz not null,
  paid_by          uuid not null references public.profiles (id) on delete restrict,
  -- Origen del dinero pendiente (P22).
  cash_movement_id uuid unique references public.cash_movements (id) on delete restrict,
  notes            text,
  created_at       timestamptz not null default now(),
  unique (barber_id, period_start),
  constraint barber_settlements_period_chk check (period_end >= period_start),
  -- Ningún día se liquida dos veces al mismo barbero.
  constraint barber_settlements_no_overlap exclude using gist (
    barber_id extensions.gist_uuid_ops with =,
    daterange(period_start, period_end, '[]') with &&
  )
);

create index barber_settlements_paid_at_idx on public.barber_settlements (paid_at);

-- Ahora que existe la tabla, se liga tips.settlement_id.
alter table public.tips
  add constraint tips_settlement_id_fkey
  foreign key (settlement_id) references public.barber_settlements (id) on delete restrict;

-- -----------------------------------------------------------------------------
-- commissions: libro de comisiones.
--   earned   → comisión ganada al cobrar un corte (importe >= 0)
--   reversal → reversión por anulación (importe <= 0), apunta a la original
-- Las filas no se borran ni se editan (solo se liga settlement_id). P18.
-- Base = precio del corte SIN descuento (P9). Porcentaje e importe se copian
-- en cada fila: cambiar el porcentaje del barbero no altera el histórico.
-- -----------------------------------------------------------------------------
create table public.commissions (
  id                     uuid primary key default gen_random_uuid(),
  -- El barbero es sale_items.barber_id (no se duplica aquí).
  sale_item_id           uuid not null references public.sale_items (id) on delete restrict,
  entry_type             text not null default 'earned'
                         check (entry_type in ('earned', 'reversal')),
  reverses_commission_id uuid unique references public.commissions (id) on delete restrict,
  base_amount            numeric(12,2) not null check (base_amount >= 0),
  commission_rate        numeric(5,2) not null check (commission_rate between 0 and 100),
  -- Pesos enteros (redondeo a la mitad hacia arriba, P26).
  amount                 numeric(12,2) not null check (amount = round(amount)),
  -- sales.paid_at (earned) o sales.voided_at (reversal).
  earned_at              timestamptz not null,
  settlement_id          uuid references public.barber_settlements (id) on delete restrict,
  created_at             timestamptz not null default now(),

  -- Máximo una comisión y una reversión por línea.
  unique (sale_item_id, entry_type),
  constraint commissions_entry_chk check (
       (entry_type = 'earned'   and amount >= 0 and reverses_commission_id is null)
    or (entry_type = 'reversal' and amount <= 0 and reverses_commission_id is not null)
  )
);

create index commissions_settlement_id_idx on public.commissions (settlement_id);
create index commissions_earned_at_idx on public.commissions (earned_at);

-- Validaciones de inserción y protección del historial.
create or replace function public.guard_commissions()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_item_type text;
  v_original  public.commissions%rowtype;
begin
  if tg_op = 'DELETE' then
    raise exception 'Las comisiones no se borran; se revierten con una fila nueva.'
      using errcode = 'P0001';
  end if;

  if tg_op = 'UPDATE' then
    -- Solo se permite ligar (o desligar) la liquidación.
    if (new.sale_item_id, new.entry_type, new.reverses_commission_id, new.base_amount,
        new.commission_rate, new.amount, new.earned_at, new.created_at)
       is distinct from
       (old.sale_item_id, old.entry_type, old.reverses_commission_id, old.base_amount,
        old.commission_rate, old.amount, old.earned_at, old.created_at) then
      raise exception 'Una comisión registrada no se modifica; solo se liga a una liquidación.'
        using errcode = 'P0001';
    end if;
    return new;
  end if;

  -- INSERT: solo las líneas de servicio generan comisión.
  select item_type into v_item_type from public.sale_items where id = new.sale_item_id;
  if v_item_type <> 'service' then
    raise exception 'Solo las líneas de servicio generan comisión.'
      using errcode = '23514';
  end if;

  -- La reversión corresponde a una comisión ganada de la misma línea y es su
  -- importe exacto en negativo.
  if new.entry_type = 'reversal' then
    select * into v_original from public.commissions where id = new.reverses_commission_id;
    if v_original.entry_type <> 'earned'
       or v_original.sale_item_id <> new.sale_item_id
       or new.amount <> -v_original.amount then
      raise exception 'La reversión debe anular exactamente una comisión ganada de la misma línea.'
        using errcode = '23514';
    end if;
  end if;

  return new;
end;
$$;

create trigger commissions_guard
  before insert or update or delete on public.commissions
  for each row execute function public.guard_commissions();

-- -----------------------------------------------------------------------------
-- barber_deductions: préstamos que se descuentan en la liquidación. Una
-- recarga es un préstamo con concepto "recarga" (P13).
-- -----------------------------------------------------------------------------
create table public.barber_deductions (
  id               uuid primary key default gen_random_uuid(),
  barber_id        uuid not null references public.barbers (id) on delete restrict,
  deduction_type   text not null check (deduction_type in ('loan', 'recharge')),
  amount           numeric(12,2) not null check (amount > 0),
  description      text,
  -- Salida de efectivo, si el préstamo se dio de caja (P22).
  cash_movement_id uuid unique references public.cash_movements (id) on delete restrict,
  -- Nulo = pendiente de descontar.
  settlement_id    uuid references public.barber_settlements (id) on delete restrict,
  created_by       uuid not null references public.profiles (id) on delete restrict,
  created_at       timestamptz not null default now()
);

create index barber_deductions_barber_id_idx on public.barber_deductions (barber_id);
create index barber_deductions_settlement_id_idx on public.barber_deductions (settlement_id);

-- -----------------------------------------------------------------------------
-- barber_pending_balances: saldos chicos a favor del barbero que pasan a la
-- siguiente liquidación (no son deudas). Origen pendiente (P14).
-- -----------------------------------------------------------------------------
create table public.barber_pending_balances (
  id                    uuid primary key default gen_random_uuid(),
  barber_id             uuid not null references public.barbers (id) on delete restrict,
  amount                numeric(12,2) not null check (amount > 0),
  reason                text,
  origin_settlement_id  uuid references public.barber_settlements (id) on delete restrict,
  applied_settlement_id uuid references public.barber_settlements (id) on delete restrict,
  created_by            uuid not null references public.profiles (id) on delete restrict,
  created_at            timestamptz not null default now(),
  constraint barber_pending_balances_settlements_chk check (
    applied_settlement_id is distinct from origin_settlement_id
    or applied_settlement_id is null
  )
);

create index barber_pending_balances_barber_id_idx on public.barber_pending_balances (barber_id);
create index barber_pending_balances_applied_idx on public.barber_pending_balances (applied_settlement_id);
