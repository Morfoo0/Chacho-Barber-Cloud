-- =============================================================================
-- 0001 · Extensiones y funciones de apoyo
-- Chacho Barber Cloud · Sprint 4
--
-- Modelo: docs/modelo-datos/ (diagrama-er.md, diccionario-datos.md).
-- Convenciones de todas las migraciones:
--   * Llave primaria uuid con gen_random_uuid() (nativa desde PostgreSQL 13).
--   * Montos numeric(12,2); porcentajes numeric(5,2); instantes timestamptz.
--   * Estados como text + CHECK (más fácil de cambiar que un enum).
--   * Todas las FK con ON DELETE RESTRICT: nada operativo se borra.
--   * Sin políticas RLS todavía (Sprint 6).
-- =============================================================================

-- btree_gist permite la restricción EXCLUDE que impide traslapar periodos de
-- liquidación de un mismo barbero (barber_settlements). En Supabase las
-- extensiones viven en el esquema "extensions".
create schema if not exists extensions;
create extension if not exists btree_gist with schema extensions;

-- Mantiene updated_at en las tablas de catálogo y en appointments.
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

comment on function public.set_updated_at() is
  'Trigger BEFORE UPDATE: actualiza la columna updated_at.';

-- Impide modificar o borrar filas de tablas de solo inserción
-- (inventory_movements, audit_logs).
create or replace function public.prevent_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'La tabla % es de solo inserción: no se permite %.',
    tg_table_name, tg_op
    using errcode = 'P0001';
end;
$$;

comment on function public.prevent_change() is
  'Trigger BEFORE UPDATE OR DELETE para tablas de solo inserción.';
