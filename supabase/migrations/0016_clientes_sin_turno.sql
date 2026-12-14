-- =============================================================================
-- 0016 · Clientes sin turno
--
-- El cajero busca y registra clientes con o sin turno abierto: sin poder
-- buscarlos, no podría evitar teléfonos duplicados. Decisión del 2026-12-13.
--
--   * customers_select_staff y customers_insert_staff (0014): se agrega el rol
--     cajero. Barbero activo y administrador no cambian.
--   * Editar sigue igual (customers_update_cashier_or_admin, 0014): el cajero
--     necesita turno abierto; el administrador, no.
--   * Sin cambios de privilegios ni funciones nuevas. No se modifica
--     private.can_use_appointments(): también abre citas y servicios, que
--     siguen exigiendo turno al cajero.
-- =============================================================================

-- Desde ahora basta el rol, sin turno abierto: es indispensable que un perfil
-- inactivo pierda sus roles. Así lo hace has_role desde 0002; si en esta base
-- no es así, la migración se detiene.
do $$
begin
  if pg_get_functiondef('private.current_has_role(text)'::regprocedure) not like '%public.has_role(%'
     or pg_get_functiondef('public.has_role(uuid, text)'::regprocedure) not like '%is_active%' then
    raise exception 'Los roles no ignoran a los perfiles inactivos (is_active = false); revisa has_role y current_has_role antes de aplicar 0016.';
  end if;
end;
$$;

drop policy customers_select_staff on public.customers;
drop policy customers_insert_staff on public.customers;

create policy customers_select_staff on public.customers
  for select to authenticated
  using (
    private.can_use_appointments()
    or private.current_has_role('cashier')
    or private.current_has_role('admin')
  );

create policy customers_insert_staff on public.customers
  for insert to authenticated
  with check (
    (
      private.can_use_appointments()
      or private.current_has_role('cashier')
      or private.current_has_role('admin')
    )
    and created_by = (select auth.uid())
  );

-- Comprobación: customers queda con sus tres políticas y ninguna más (las
-- políticas se suman: una de más abriría la tabla).
do $$
declare
  v_list text;
begin
  select string_agg(policyname, ', ' order by policyname) into v_list
  from pg_policies
  where schemaname = 'public' and tablename = 'customers';

  if v_list is distinct from
     'customers_insert_staff, customers_select_staff, customers_update_cashier_or_admin' then
    raise exception 'Políticas de customers inesperadas: %', v_list;
  end if;
end;
$$;
