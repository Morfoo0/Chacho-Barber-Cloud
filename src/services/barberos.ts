import "server-only";
import { createClient } from "@/lib/supabase/server";
import { toAppError, type Result } from "@/lib/utils/errors";
import type { Barber } from "@/types/agenda";

/**
 * Barberos para la agenda, SOLO LECTURA. Se usa la función list_barber_names
 * (migración 0017), que devuelve nada más id y nombre. El porcentaje de comisión
 * está en la tabla `barbers`: el cajero en turno sí lo lee, para el pago semanal; el
 * encargado no. Aquí, cajero en turno, administrador y encargado reciben a todos los
 * barberos; el barbero, solo a sí mismo.
 */

function toBarber(row: unknown, isActive: boolean): Barber | null {
  if (typeof row !== "object" || row === null) return null;
  const r = row as Record<string, unknown>;
  if (typeof r.barber_id !== "string" || typeof r.display_name !== "string") return null;
  return { id: r.barber_id, displayName: r.display_name, isActive };
}

async function fetchBarbers(ids: ReadonlyArray<string> | null): Promise<Result<Barber[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.rpc("list_barber_names", { p_barber_ids: ids });

    if (error) {
      const appError = toAppError(error);
      console.error(`[barberos] No se pudo leer la lista: ${appError.technicalMessage}`);
      return { ok: false, error: appError };
    }
    const rows: unknown[] = Array.isArray(data) ? data : [];
    const barbers = rows.map((row) => toBarber(row, ids === null));
    return { ok: true, value: barbers.filter((b): b is Barber => b !== null) };
  } catch (error) {
    const appError = toAppError(error);
    console.error(`[barberos] Error inesperado: ${appError.technicalMessage}`);
    return { ok: false, error: appError };
  }
}

/**
 * Los barberos activos que el usuario puede ver y, además, los de `usedIds` que ya
 * no lo estén: pueden tener citas en fechas pasadas. Ordenados por nombre.
 */
export async function listBarbers(usedIds: ReadonlyArray<string>): Promise<Result<Barber[]>> {
  const active = await fetchBarbers(null);
  if (!active.ok) return active;

  const known = new Set(active.value.map((barber) => barber.id));
  const missing = [...new Set(usedIds)].filter((id) => !known.has(id));
  if (missing.length === 0) return active;

  const inactive = await fetchBarbers(missing);
  if (!inactive.ok) return inactive;
  return {
    ok: true,
    value: [...active.value, ...inactive.value].sort((a, b) =>
      a.displayName.localeCompare(b.displayName, "es"),
    ),
  };
}
