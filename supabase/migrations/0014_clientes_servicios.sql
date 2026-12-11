-- =============================================================================
-- 0014 · Clientes y servicios (Sprint 7)
--
-- Cambios de este sprint, sobre lo que dejaron 0003 y 0013:
--
--   Servicios
--     * Nueva columna services.level: 'large' (Grande) o 'medium' (Mediano).
--     * El precio se guarda en pesos enteros (CHECK price = trunc(price)); el
--       tipo numeric(12,2) no cambia para no tocar sale_items ni commissions.
--     * Catálogo real: Corte grande $170 y Corte mediano $100, con los MISMOS
--       ids fijos que usa supabase/seed.sql (on conflict (id) do nothing).
--     * Lectura: barbero activo, cajero en turno y administrador.
--     * Escritura desde la API: ninguna. Cambiar precios depende de P30.
--
--   Clientes
--     * Alta y consulta: barbero activo, cajero en turno y administrador.
--     * Edición (nombre, teléfono y notas): cajero en turno y administrador.
--       El barbero no edita.
--     * Nadie borra clientes desde la API.
--     * El teléfono ya es char(10) + CHECK de 10 dígitos + UNIQUE (0003); la
--       app lo normaliza (acepta +52) con validatePhone.
--
--   Admin: hasta 0013 no tenía permisos propios (P30/P33). En el Sprint 7 se
--   decidió que el administrador (rol 'admin', hoy el dueño) sí registra,
--   consulta y edita clientes y lee el catálogo de servicios. Nada más.
--
--   Sin funciones nuevas: las políticas reutilizan las de private (0013), así
--   que no hay SECURITY DEFINER nuevo.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. services.level (todavía admite nulos; se vuelve NOT NULL en el paso 5).
-- -----------------------------------------------------------------------------
alter table public.services
  add column level text
  constraint services_level_chk check (level in ('large', 'medium'));

comment on column public.services.level is
  'Nivel del corte: large (Grande) o medium (Mediano).';

-- -----------------------------------------------------------------------------
-- 2. Revisión previa del catálogo real. La migración se DETIENE (no corrige
--    nada a la fuerza) si:
--      a) ya hay un "Corte grande" o "Corte mediano" con OTRO id: el insert
--         del paso 3 chocaría con el UNIQUE de name (on conflict (id) no lo
--         cubre);
--      b) los ids fijos ya existen con otro nombre o con otro precio (por
--         ejemplo, si alguien cambió el precio en el proyecto de prueba).
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
begin
  select string_agg(format('"%s" ya existe con el id %s (se esperaba %s)', s.name, s.id, r.id), '; ')
  into v_list
  from public.services s
  join (values
    ('30000000-0000-4000-8000-000000000001'::uuid, 'Corte grande'),
    ('30000000-0000-4000-8000-000000000002'::uuid, 'Corte mediano')
  ) as r(id, name) on r.name = s.name and r.id <> s.id;

  if v_list is not null then
    raise exception 'Catálogo de servicios en conflicto con 0014: %. Revísalo antes de aplicar la migración.', v_list;
  end if;

  select string_agg(format('%s es "%s" a $%s (se esperaba "%s" a $%s)', s.id, s.name, s.price, r.name, r.price), '; ')
  into v_list
  from public.services s
  join (values
    ('30000000-0000-4000-8000-000000000001'::uuid, 'Corte grande',  170::numeric),
    ('30000000-0000-4000-8000-000000000002'::uuid, 'Corte mediano', 100::numeric)
  ) as r(id, name, price) on r.id = s.id
  where (s.name, s.price) is distinct from (r.name, r.price);

  if v_list is not null then
    raise exception 'Los servicios con id fijo no coinciden con 0014: %. No se cambian a la fuerza; revísalo antes de aplicar la migración.', v_list;
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Catálogo real (reglas de negocio). Mismos ids que supabase/seed.sql: si el
--    seed ya los cargó, no se duplican.
-- -----------------------------------------------------------------------------
insert into public.services (id, name, price, level) values
  ('30000000-0000-4000-8000-000000000001', 'Corte grande',  170, 'large'),
  ('30000000-0000-4000-8000-000000000002', 'Corte mediano', 100, 'medium')
on conflict (id) do nothing;

-- -----------------------------------------------------------------------------
-- 4. Nivel de las filas que ya existían (p. ej. las que cargó el seed antes de
--    esta migración).
-- -----------------------------------------------------------------------------
update public.services
set level = case name when 'Corte grande' then 'large' else 'medium' end
where level is null
  and name in ('Corte grande', 'Corte mediano');

-- -----------------------------------------------------------------------------
-- 5. NOT NULL. Si queda un servicio sin nivel, no se le inventa uno: la
--    migración se detiene y los lista.
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
begin
  select string_agg(format('"%s" (%s)', name, id), ', ') into v_list
  from public.services
  where level is null;

  if v_list is not null then
    raise exception 'Servicios sin nivel (large/medium): %. Asígnalo a mano antes de aplicar 0014.', v_list;
  end if;
end;
$$;

alter table public.services alter column level set not null;

-- -----------------------------------------------------------------------------
-- 6. Precio en pesos enteros. Mismo criterio: si hay centavos, se detiene.
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
begin
  select string_agg(format('"%s" a $%s', name, price), ', ') into v_list
  from public.services
  where price <> trunc(price);

  if v_list is not null then
    raise exception 'Servicios con centavos en el precio: %. Corrígelos antes de aplicar 0014.', v_list;
  end if;
end;
$$;

alter table public.services
  add constraint services_price_whole_pesos_chk check (price = trunc(price));

comment on column public.services.price is
  'Precio vigente en pesos enteros (CHECK price > 0 y sin centavos).';

-- -----------------------------------------------------------------------------
-- 7. Clientes: privilegios y políticas.
--
--   Personal que trabaja con clientes = barbero activo o cajero en turno
--   (private.can_use_appointments, 0013) o administrador.
-- -----------------------------------------------------------------------------
drop policy customers_select_staff on public.customers;
drop policy customers_insert_staff on public.customers;

-- SELECT e INSERT ya estaban concedidos (0013); se repiten para que esta
-- migración muestre completos los privilegios de la tabla.
grant select, insert on public.customers to authenticated;
-- Solo estas columnas: nadie cambia id, created_by ni created_at.
-- (updated_at lo pone el trigger customers_set_updated_at.)
grant update (full_name, phone, notes) on public.customers to authenticated;
-- Sin DELETE: un cliente nunca se borra desde la API.

create policy customers_select_staff on public.customers
  for select to authenticated
  using (private.can_use_appointments() or private.current_has_role('admin'));

create policy customers_insert_staff on public.customers
  for insert to authenticated
  with check (
    (private.can_use_appointments() or private.current_has_role('admin'))
    and created_by = (select auth.uid())
  );

-- El barbero no tiene política de UPDATE: su UPDATE no ve filas (0 filas).
create policy customers_update_cashier_or_admin on public.customers
  for update to authenticated
  using (private.is_cashier_on_shift() or private.current_has_role('admin'))
  with check (private.is_cashier_on_shift() or private.current_has_role('admin'));

-- -----------------------------------------------------------------------------
-- 8. Servicios: solo lectura (barbero activo, cajero en turno, administrador).
-- -----------------------------------------------------------------------------
drop policy services_select_staff on public.services;

grant select on public.services to authenticated;

create policy services_select_staff on public.services
  for select to authenticated
  using (private.can_use_appointments() or private.current_has_role('admin'));

-- -----------------------------------------------------------------------------
-- 9. Comprobaciones: la migración se detiene si algo quedó abierto de más.
-- -----------------------------------------------------------------------------
do $$
declare
  v_list text;
begin
  -- anon sigue sin ningún privilegio sobre tablas ni vistas de public.
  select string_agg(c.relname, ', ') into v_list
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'v')
    and (has_table_privilege('anon', c.oid, 'select, insert, update, delete, truncate, references, trigger')
      or has_any_column_privilege('anon', c.oid, 'select, insert, update, references'));
  if v_list is not null then
    raise exception 'anon tiene privilegios sobre: %', v_list;
  end if;

  -- customers: sin DELETE ni UPDATE de tabla completa; UPDATE solo en
  -- full_name, phone y notes.
  if has_table_privilege('authenticated', 'public.customers', 'delete, truncate, update') then
    raise exception 'authenticated no debe poder borrar clientes ni actualizar todas sus columnas.';
  end if;

  select string_agg(a.attname, ', ' order by a.attname) into v_list
  from pg_attribute a
  where a.attrelid = 'public.customers'::regclass and a.attnum > 0 and not a.attisdropped
    and has_column_privilege('authenticated', a.attrelid, a.attnum, 'update');
  if v_list is distinct from 'full_name, notes, phone' then
    raise exception 'UPDATE de customers debe ser solo full_name, notes, phone; quedó: %', v_list;
  end if;

  -- services: solo lectura.
  if has_table_privilege('authenticated', 'public.services', 'insert, update, delete, truncate')
     or has_any_column_privilege('authenticated', 'public.services', 'insert, update') then
    raise exception 'authenticated no debe poder escribir en services.';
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

  -- Ninguna función de public se puede llamar desde la API (como en 0011/0013).
  select string_agg(p.oid::regprocedure::text, ', ') into v_list
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and (has_function_privilege('anon', p.oid, 'execute')
      or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_list is not null then
    raise exception 'Funciones de public ejecutables desde la API: %', v_list;
  end if;

  -- Los dos servicios reales existen con su nivel y precio.
  if (select count(*) from public.services
      where (id, name, price, level) in (
        ('30000000-0000-4000-8000-000000000001'::uuid, 'Corte grande',  170::numeric, 'large'),
        ('30000000-0000-4000-8000-000000000002'::uuid, 'Corte mediano', 100::numeric, 'medium'))) <> 2 then
    raise exception 'Faltan los servicios Corte grande ($170) y Corte mediano ($100).';
  end if;
end;
$$;
