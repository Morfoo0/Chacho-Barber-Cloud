-- =============================================================================
-- 0006 · Ventas: sales, sale_items, sale_discounts, sale_payments, tips
-- =============================================================================

-- -----------------------------------------------------------------------------
-- sales: ticket de cobro (cortes, productos o ambos).
--   open      → en proceso
--   paid      → cobrado (ticket activo); aquí nace la comisión
--   cancelled → descartado ANTES de cobrar
--   voided    → cobrado y después ANULADO (P18)
-- -----------------------------------------------------------------------------
create table public.sales (
  id             uuid primary key default gen_random_uuid(),
  cash_shift_id  uuid not null references public.cash_shifts (id) on delete restrict,
  -- Cliente opcional en corte sin cita (P8).
  customer_id    uuid references public.customers (id) on delete restrict,
  appointment_id uuid unique references public.appointments (id) on delete restrict,
  status         text not null default 'open'
                 check (status in ('open', 'paid', 'cancelled', 'voided')),
  paid_at        timestamptz,
  cancelled_at   timestamptz,
  cancelled_by   uuid references public.profiles (id) on delete restrict,
  -- Anulación de ticket cobrado (P18).
  --
  -- PENDIENTE P32: solo se crean las columnas y sus restricciones. La lógica
  -- que anula un ticket (transacción T5: revertir comisiones y decidir qué pasa
  -- con el efectivo, el inventario y las propinas, y quién puede anular) NO se
  -- implementa hasta resolver P32.
  voided_at      timestamptz,
  voided_by      uuid references public.profiles (id) on delete restrict,
  void_reason    text,
  created_by     uuid not null references public.profiles (id) on delete restrict,
  created_at     timestamptz not null default now(),

  -- Un ticket cobrado (o cobrado y luego anulado) tiene fecha de cobro.
  constraint sales_paid_chk check (
    (status in ('paid', 'voided')) = (paid_at is not null)
  ),
  constraint sales_cancelled_chk check (
    (status = 'cancelled') = (cancelled_at is not null and cancelled_by is not null)
  ),
  -- Un ticket anulado tiene fecha, responsable y motivo no vacío.
  constraint sales_voided_chk check (
    (status = 'voided') = (
          voided_at is not null
      and voided_by is not null
      and coalesce(length(trim(void_reason)), 0) > 0
    )
  )
);

create index sales_cash_shift_id_idx on public.sales (cash_shift_id);
create index sales_customer_id_idx on public.sales (customer_id);
create index sales_paid_at_idx on public.sales (paid_at);
create index sales_created_at_idx on public.sales (created_at);

-- Transiciones de estado permitidas: open → paid | cancelled; paid → voided.
-- Esto solo protege la consistencia; no es la lógica de anulación (P32).
create or replace function public.check_sale_status_transition()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.status is distinct from old.status and not (
       (old.status = 'open' and new.status in ('paid', 'cancelled'))
    or (old.status = 'paid' and new.status = 'voided')
  ) then
    raise exception 'Cambio de estado no permitido en ticket: % → %.', old.status, new.status
      using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger sales_status_transition
  before update on public.sales
  for each row execute function public.check_sale_status_transition();

-- -----------------------------------------------------------------------------
-- sale_items: líneas del ticket. unit_price es el precio SIN descuento (copia
-- histórica) y es la base de la comisión (P9).
-- -----------------------------------------------------------------------------
create table public.sale_items (
  id         uuid primary key default gen_random_uuid(),
  sale_id    uuid not null references public.sales (id) on delete restrict,
  item_type  text not null check (item_type in ('service', 'product')),
  service_id uuid references public.services (id) on delete restrict,
  product_id uuid references public.products (id) on delete restrict,
  barber_id  uuid references public.barbers (id) on delete restrict,
  quantity   integer not null check (quantity > 0),
  unit_price numeric(12,2) not null check (unit_price >= 0),
  created_at timestamptz not null default now(),

  -- Corte: servicio + barbero, una pieza (una comisión por corte).
  -- Producto: sin barbero (los productos no generan comisión).
  constraint sale_items_type_chk check (
       (item_type = 'service' and service_id is not null and product_id is null
        and barber_id is not null and quantity = 1)
    or (item_type = 'product' and product_id is not null and service_id is null
        and barber_id is null)
  )
);

create index sale_items_sale_id_idx on public.sale_items (sale_id);
create index sale_items_barber_id_idx on public.sale_items (barber_id);
create index sale_items_service_id_idx on public.sale_items (service_id);
create index sale_items_product_id_idx on public.sale_items (product_id);

-- -----------------------------------------------------------------------------
-- sale_discounts: descuento de una línea, registrado aparte (P9). No cambia la
-- comisión, que se calcula sobre el precio sin descuento.
-- -----------------------------------------------------------------------------
create table public.sale_discounts (
  id            uuid primary key default gen_random_uuid(),
  sale_item_id  uuid not null unique references public.sale_items (id) on delete restrict,
  amount        numeric(12,2) not null check (amount > 0),
  reason        text not null check (length(trim(reason)) > 0),
  authorized_by uuid not null references public.profiles (id) on delete restrict,
  authorized_at timestamptz not null default now(),
  created_by    uuid not null references public.profiles (id) on delete restrict,
  created_at    timestamptz not null default now()
);

create index sale_discounts_authorized_by_idx on public.sale_discounts (authorized_by);

-- Validaciones que dependen de otras tablas.
create or replace function public.check_sale_discount()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_line_amount numeric(12,2);
begin
  -- El descuento no puede ser mayor que la línea.
  select unit_price * quantity into v_line_amount
  from public.sale_items where id = new.sale_item_id;

  if new.amount > v_line_amount then
    raise exception 'El descuento (%) es mayor que el importe de la línea (%).',
      new.amount, v_line_amount
      using errcode = '23514';
  end if;

  -- Solo el dueño autoriza descuentos (P9). Hoy el dueño se identifica por el
  -- rol 'admin'.
  -- PENDIENTE P30 y P33: depende de la lista definitiva de roles (P30) y de si
  -- habrá otro administrador además del dueño (P33). Si lo hay, esta regla
  -- debe cambiar para distinguir al dueño.
  if not public.has_role(new.authorized_by, 'admin') then
    raise exception 'Solo el dueño (rol admin) puede autorizar descuentos.'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

create trigger sale_discounts_check
  before insert or update on public.sale_discounts
  for each row execute function public.check_sale_discount();

-- -----------------------------------------------------------------------------
-- sale_payments: formas de pago del ticket. Pago mixto permitido (P10).
-- -----------------------------------------------------------------------------
create table public.sale_payments (
  id               uuid primary key default gen_random_uuid(),
  sale_id          uuid not null references public.sales (id) on delete restrict,
  method           text not null check (method in ('cash', 'card')),
  amount           numeric(12,2) not null check (amount > 0),
  terminal_voucher text,
  created_at       timestamptz not null default now(),
  -- Tarjeta ⇒ comprobante obligatorio; efectivo ⇒ sin comprobante.
  constraint sale_payments_voucher_chk check (
       (method = 'card' and coalesce(length(trim(terminal_voucher)), 0) > 0)
    or (method = 'cash' and terminal_voucher is null)
  )
);

create index sale_payments_sale_id_idx on public.sale_payments (sale_id);

-- -----------------------------------------------------------------------------
-- tips: propinas, 100% del barbero. settlement_id se liga a
-- barber_settlements en 0007 (la tabla aún no existe aquí).
-- -----------------------------------------------------------------------------
create table public.tips (
  id            uuid primary key default gen_random_uuid(),
  sale_id       uuid not null references public.sales (id) on delete restrict,
  barber_id     uuid not null references public.barbers (id) on delete restrict,
  -- Propina con tarjeta pendiente de confirmar (P21).
  method        text not null check (method in ('cash', 'card')),
  amount        numeric(12,2) not null check (amount > 0),
  settlement_id uuid,
  created_at    timestamptz not null default now()
);

create index tips_sale_id_idx on public.tips (sale_id);
create index tips_barber_id_idx on public.tips (barber_id);
create index tips_settlement_id_idx on public.tips (settlement_id);
