-- =============================================================================
-- 0003 · Clientes y catálogos: customers, barbers, services, products
-- =============================================================================

-- -----------------------------------------------------------------------------
-- customers: el teléfono es único (P6) y es la llave de búsqueda.
-- -----------------------------------------------------------------------------
create table public.customers (
  id         uuid primary key default gen_random_uuid(),
  full_name  text not null check (length(trim(full_name)) > 0),
  -- 10 dígitos, como los normaliza validatePhone. UNIQUE crea el índice de
  -- búsqueda por teléfono.
  phone      char(10) not null unique check (phone ~ '^[0-9]{10}$'),
  notes      text,
  created_by uuid not null references public.profiles (id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index customers_full_name_idx on public.customers (lower(full_name));

create trigger customers_set_updated_at
  before update on public.customers
  for each row execute function public.set_updated_at();

-- -----------------------------------------------------------------------------
-- barbers: datos para comisión. El acceso al sistema lo da el rol "barber" en
-- profile_roles; esta tabla guarda el porcentaje vigente.
-- -----------------------------------------------------------------------------
create table public.barbers (
  id              uuid primary key default gen_random_uuid(),
  -- Opcional: no está confirmado que todos tengan usuario (P25).
  profile_id      uuid unique references public.profiles (id) on delete restrict,
  display_name    text not null check (length(trim(display_name)) > 0),
  -- 55 para los barberos, 100 para el dueño. Solo aplica a cortes futuros:
  -- cada comisión copia el porcentaje que usó.
  commission_rate numeric(5,2) not null check (commission_rate between 0 and 100),
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create trigger barbers_set_updated_at
  before update on public.barbers
  for each row execute function public.set_updated_at();

-- -----------------------------------------------------------------------------
-- services: tipos de corte con precio único (igual para todos los barberos).
-- -----------------------------------------------------------------------------
create table public.services (
  id         uuid primary key default gen_random_uuid(),
  name       text not null unique check (length(trim(name)) > 0),
  price      numeric(12,2) not null check (price > 0),
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger services_set_updated_at
  before update on public.services
  for each row execute function public.set_updated_at();

-- -----------------------------------------------------------------------------
-- products: catálogo de productos. NO hay columna de existencia: la existencia
-- es la suma de inventory_movements (ver la vista product_stock en 0009).
-- -----------------------------------------------------------------------------
create table public.products (
  id         uuid primary key default gen_random_uuid(),
  name       text not null unique check (length(trim(name)) > 0),
  sale_price numeric(12,2) not null check (sale_price > 0),
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger products_set_updated_at
  before update on public.products
  for each row execute function public.set_updated_at();
