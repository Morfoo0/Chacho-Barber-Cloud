import "server-only";
import { createClient } from "@/lib/supabase/server";
import { toAppError, type Result } from "@/lib/utils/errors";
import type { Barber } from "@/types/agenda";

/**
 * Barberos (tabla `barbers`), SOLO LECTURA. Cajero en turno y administrador los
 * leen todos; el barbero, solo su propia ficha (migración 0015). No se consulta el porcentaje de
 * comisión: la agenda no lo necesita.
 */

function toBarber(row: unknown): Barber | null {
  if (typeof row !== "object" || row === null) return null;
  const r = row as Record<string, unknown>;
  if (
    typeof r.id !== "string" ||
    typeof r.display_name !== "string" ||
    typeof r.is_active !== "boolean"
  ) {
    return null;
  }
  return { id: r.id, displayName: r.display_name, isActive: r.is_active };
}

/** Los barberos que el usuario puede ver, también inactivos: pueden tener citas en fechas pasadas. */
export async function listBarbers(): Promise<Result<Barber[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("barbers")
      .select("id, display_name, is_active")
      .order("display_name", { ascending: true });

    if (error) {
      const appError = toAppError(error);
      console.error(`[barberos] No se pudo leer la lista: ${appError.technicalMessage}`);
      return { ok: false, error: appError };
    }
    const rows: unknown[] = Array.isArray(data) ? data : [];
    return { ok: true, value: rows.map(toBarber).filter((b): b is Barber => b !== null) };
  } catch (error) {
    const appError = toAppError(error);
    console.error(`[barberos] Error inesperado: ${appError.technicalMessage}`);
    return { ok: false, error: appError };
  }
}
