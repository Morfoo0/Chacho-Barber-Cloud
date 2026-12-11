-- =============================================================================
-- 0004 · Citas: appointments, appointment_services
-- =============================================================================

create table public.appointments (
  id                  uuid primary key default gen_random_uuid(),
  customer_id         uuid not null references public.customers (id) on delete restrict,
  barber_id           uuid not null references public.barbers (id) on delete restrict,
  -- Solo hora de inicio; duración y empalmes pendientes (P15).
  scheduled_at        timestamptz not null,
  -- Estado "no se presentó" pendiente (P17).
  status              text not null default 'scheduled'
                      check (status in ('scheduled', 'completed', 'cancelled')),
  notes               text,
  created_by          uuid not null references public.profiles (id) on delete restrict,
  updated_by          uuid references public.profiles (id) on delete restrict,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  -- Cancelación lógica: la cita no se borra (P3).
  cancelled_at        timestamptz,
  cancelled_by        uuid references public.profiles (id) on delete restrict,
  cancellation_reason text,
  constraint appointments_cancelled_chk check (
    (status = 'cancelled') = (cancelled_at is not null and cancelled_by is not null)
  )
);

create index appointments_barber_scheduled_idx on public.appointments (barber_id, scheduled_at);
create index appointments_scheduled_at_idx on public.appointments (scheduled_at);
create index appointments_customer_id_idx on public.appointments (customer_id);

create trigger appointments_set_updated_at
  before update on public.appointments
  for each row execute function public.set_updated_at();

create table public.appointment_services (
  id             uuid primary key default gen_random_uuid(),
  appointment_id uuid not null references public.appointments (id) on delete restrict,
  service_id     uuid not null references public.services (id) on delete restrict,
  -- Costo informado al cliente por WhatsApp (copia histórica).
  quoted_price   numeric(12,2) not null check (quoted_price >= 0),
  created_at     timestamptz not null default now(),
  unique (appointment_id, service_id)
);

create index appointment_services_service_id_idx on public.appointment_services (service_id);
