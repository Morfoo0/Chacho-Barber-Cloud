-- =============================================================================
-- 0009 · Inventario y compras: suppliers, purchases, purchase_items,
--        inventory_movements, vista product_stock
--
-- Las existencias SOLO cambian mediante inventory_movements (solo inserción).
-- No hay columna de stock: la existencia es la suma de movimientos.
-- Compras a proveedores: de la lista preliminar, pendiente de confirmar (P19).
-- =============================================================================

create table public.suppliers (
  id         uuid primary key default gen_random_uuid(),
  name       text not null unique check (length(trim(name)) > 0),
  phone      char(10) check (phone ~ '^[0-9]{10}$'),
  notes      text,
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger suppliers_set_updated_at
  before update on public.suppliers
  for each row execute function public.set_updated_at();

create table public.purchases (
  id               uuid primary key default gen_random_uuid(),
  supplier_id      uuid references public.suppliers (id) on delete restrict,
  purchased_at     timestamptz not null default now(),
  invoice_number   text,
  -- Salida de efectivo, si se pagó de caja (P22).
  cash_movement_id uuid unique references public.cash_movements (id) on delete restrict,
  notes            text,
  created_by       uuid not null references public.profiles (id) on delete restrict,
  created_at       timestamptz not null default now()
);

create index purchases_supplier_id_idx on public.purchases (supplier_id);
create index purchases_purchased_at_idx on public.purchases (purchased_at);

create table public.purchase_items (
  id          uuid primary key default gen_random_uuid(),
  purchase_id uuid not null references public.purchases (id) on delete restrict,
  product_id  uuid not null references public.products (id) on delete restrict,
  quantity    integer not null check (quantity > 0),
  -- Costo pagado (copia histórica).
  unit_cost   numeric(12,2) not null check (unit_cost >= 0),
  created_at  timestamptz not null default now(),
  unique (purchase_id, product_id)
);

create index purchase_items_product_id_idx on public.purchase_items (product_id);

-- -----------------------------------------------------------------------------
-- inventory_movements: cantidad con signo. Compra suma, venta resta, ajuste
-- con motivo obligatorio (P28).
-- -----------------------------------------------------------------------------
create table public.inventory_movements (
  id               uuid primary key default gen_random_uuid(),
  product_id       uuid not null references public.products (id) on delete restrict,
  movement_type    text not null check (movement_type in ('purchase', 'sale', 'adjustment')),
  quantity         integer not null check (quantity <> 0),
  sale_item_id     uuid references public.sale_items (id) on delete restrict,
  purchase_item_id uuid unique references public.purchase_items (id) on delete restrict,
  reason           text,
  created_by       uuid not null references public.profiles (id) on delete restrict,
  created_at       timestamptz not null default now(),
  constraint inventory_movements_type_chk check (
       (movement_type = 'purchase' and quantity > 0
        and purchase_item_id is not null and sale_item_id is null)
    or (movement_type = 'sale' and quantity < 0
        and sale_item_id is not null and purchase_item_id is null)
    or (movement_type = 'adjustment'
        and sale_item_id is null and purchase_item_id is null
        and coalesce(length(trim(reason)), 0) > 0)
  )
);

create index inventory_movements_product_id_idx on public.inventory_movements (product_id);
create index inventory_movements_sale_item_id_idx on public.inventory_movements (sale_item_id);
create index inventory_movements_created_at_idx on public.inventory_movements (created_at);

-- Solo inserción: una corrección es un movimiento nuevo (ajuste).
create trigger inventory_movements_append_only
  before update or delete on public.inventory_movements
  for each row execute function public.prevent_change();

-- Existencia por producto (calculada, nunca guardada).
create view public.product_stock
with (security_invoker = true) as
select
  p.id                                  as product_id,
  p.name,
  p.is_active,
  coalesce(sum(m.quantity), 0)::integer as stock
from public.products p
left join public.inventory_movements m on m.product_id = p.id
group by p.id, p.name, p.is_active;

comment on view public.product_stock is
  'Existencia por producto = suma de inventory_movements.quantity.';
