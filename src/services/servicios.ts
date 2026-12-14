import "server-only";
import { createClient } from "@/lib/supabase/server";
import { toAppError, type Result } from "@/lib/utils/errors";
import { isServiceLevel, validateServicePrice, type ServiceLevel } from "@/lib/validations";

/**
 * Catálogo de servicios (tabla `services`), SOLO LECTURA. Lo leen el barbero
 * activo, el cajero en turno y el administrador (migración 0014). Cambiar
 * precios depende de P30: la base no concede escritura a nadie desde la API.
 */

export interface Service {
  id: string;
  name: string;
  level: ServiceLevel;
  /** Pesos enteros. */
  price: number;
  /** Minutos; con ella la base calcula el fin de la cita (migración 0015). */
  durationMinutes: number;
  isActive: boolean;
}

function toService(row: unknown): Service | null {
  if (typeof row !== "object" || row === null) return null;
  const r = row as Record<string, unknown>;
  const price = validateServicePrice(
    typeof r.price === "number" || typeof r.price === "string" ? r.price : null,
  );
  if (
    typeof r.id !== "string" ||
    typeof r.name !== "string" ||
    !isServiceLevel(r.level) ||
    !price.ok ||
    typeof r.duration_minutes !== "number" ||
    typeof r.is_active !== "boolean"
  ) {
    console.error(`[servicios] Fila con formato inesperado: ${JSON.stringify(r.id ?? null)}`);
    return null;
  }
  return {
    id: r.id,
    name: r.name,
    level: r.level,
    price: price.value,
    durationMinutes: r.duration_minutes,
    isActive: r.is_active,
  };
}

export async function listServices(): Promise<Result<Service[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("services")
      .select("id, name, level, price, duration_minutes, is_active")
      .order("is_active", { ascending: false })
      .order("price", { ascending: false })
      .order("name", { ascending: true });

    if (error) {
      const appError = toAppError(error);
      console.error(`[servicios] No se pudo leer el catálogo: ${appError.technicalMessage}`);
      return { ok: false, error: appError };
    }
    const rows: unknown[] = Array.isArray(data) ? data : [];
    return { ok: true, value: rows.map(toService).filter((s): s is Service => s !== null) };
  } catch (error) {
    const appError = toAppError(error);
    console.error(`[servicios] Error inesperado: ${appError.technicalMessage}`);
    return { ok: false, error: appError };
  }
}
