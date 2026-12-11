-- =============================================================================
-- 0010 · Auditoría: audit_logs y triggers en tablas operativas y de catálogo
-- =============================================================================

create table public.audit_logs (
  id           uuid primary key default gen_random_uuid(),
  table_name   text not null,
  -- Sin FK: puede apuntar a cualquier tabla (relación polimórfica).
  record_id    uuid not null,
  action       text not null check (action in ('insert', 'update', 'delete')),
  old_data     jsonb,
  new_data     jsonb,
  -- auth.uid() del usuario; nulo si fue un proceso del sistema.
  performed_by uuid references public.profiles (id) on delete restrict,
  performed_at timestamptz not null default now(),
  constraint audit_logs_data_chk check (
       (action = 'insert' and old_data is null and new_data is not null)
    or (action = 'update' and old_data is not null and new_data is not null)
    or (action = 'delete' and old_data is not null and new_data is null)
  )
);

create index audit_logs_record_idx on public.audit_logs (table_name, record_id);
create index audit_logs_performed_at_idx on public.audit_logs (performed_at);

-- Solo inserción.
create trigger audit_logs_append_only
  before update or delete on public.audit_logs
  for each row execute function public.prevent_change();

-- security definer: escribe en audit_logs aunque el usuario no tenga permiso
-- directo sobre la tabla (cuando exista RLS en el Sprint 6).
create or replace function public.audit_row()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  v_new jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  v_actor uuid;
begin
  -- Solo se guarda el actor si tiene perfil (si no, queda nulo = sistema).
  select p.id into v_actor from public.profiles p where p.id = auth.uid();

  insert into public.audit_logs (table_name, record_id, action, old_data, new_data, performed_by)
  values (
    tg_table_name,
    (coalesce(v_new, v_old) ->> 'id')::uuid,
    lower(tg_op),
    v_old,
    v_new,
    v_actor
  );

  return coalesce(new, old);
end;
$$;

-- Tablas auditadas: todas las de negocio (catálogos y operación).
do $$
declare
  t text;
begin
  foreach t in array array[
    'roles', 'profiles', 'profile_roles',
    'customers', 'barbers', 'services', 'products',
    'appointments', 'appointment_services',
    'daily_closings', 'cash_shifts', 'shift_handoffs', 'cash_movements',
    'sales', 'sale_items', 'sale_discounts', 'sale_payments', 'tips',
    'barber_settlements', 'commissions', 'barber_deductions', 'barber_pending_balances',
    'cashier_pay_rates', 'cashier_payments',
    'suppliers', 'purchases', 'purchase_items', 'inventory_movements'
  ]
  loop
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.audit_row()',
      t || '_audit', t
    );
  end loop;
end;
$$;
