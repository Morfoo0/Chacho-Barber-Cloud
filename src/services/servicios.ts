import "server-only";
import { createClient } from "@/lib/supabase/server";
import {
  createAppError,
  toAppError,
  type AppError,
  type AppErrorCode,
  type Result,
} from "@/lib/utils/errors";
import {
  isServiceLevel,
  validateServicePrice,
  type ServiceInput,
  type ServiceLevel,
} from "@/lib/validations";

/**
 * Catálogo de servicios (tabla `services`). Lo lee todo el personal activo, con o
 * sin turno; lo crean, editan (también el precio) y desactivan el administrador y
 * el encargado (migración 0017). Nadie borra servicios. Quién puede qué lo decide
 * la base.
 *
 * Cambiar un precio no altera las citas ya hechas: cada una guarda el costo que se
 * le informó al cliente.
 */

const SERVICE_COLUMNS = `
  id, name, level, price, duration_minutes, is_active, updated_at, section_id,
  section:service_sections!services_section_id_fkey(name, sort_order)
`;

export interface Service {
  id: string;
  name: string;
  /** Nulo si no aplica (solo los cortes tienen nivel). */
  level: ServiceLevel | null;
  /** Pesos enteros. */
  price: number;
  /** Minutos; con ella la base calcula el fin de la cita (migración 0015). */
  durationMinutes: number;
  isActive: boolean;
  updatedAt: string;
  sectionId: string;
  sectionName: string;
  sectionOrder: number;
}

const SAVE_MESSAGES: Partial<Record<AppErrorCode, string>> = {
  CONFLICT: "Ya existe un servicio con ese nombre o la sección ya no existe.",
  FORBIDDEN: "Solo el administrador y el encargado modifican el catálogo.",
  VALIDATION: "No se pudo guardar: la sección está inactiva o algún dato no es válido.",
};

function toService(row: unknown): Service | null {
  if (typeof row !== "object" || row === null) return null;
  const r = row as Record<string, unknown>;
  const section =
    typeof r.section === "object" && r.section !== null
      ? (r.section as Record<string, unknown>)
      : {};
  const price = validateServicePrice(
    typeof r.price === "number" || typeof r.price === "string" ? r.price : null,
  );
  if (
    typeof r.id !== "string" ||
    typeof r.name !== "string" ||
    (r.level !== null && !isServiceLevel(r.level)) ||
    !price.ok ||
    typeof r.duration_minutes !== "number" ||
    typeof r.is_active !== "boolean" ||
    typeof r.updated_at !== "string" ||
    typeof r.section_id !== "string" ||
    typeof section.name !== "string" ||
    typeof section.sort_order !== "number"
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
    updatedAt: r.updated_at,
    sectionId: r.section_id,
    sectionName: section.name,
    sectionOrder: section.sort_order,
  };
}

function failure<T>(
  context: string,
  error: unknown,
  messages: Partial<Record<AppErrorCode, string>> = {},
): Result<T> {
  const appError: AppError = toAppError(error);
  console.error(`[servicios] ${context}: ${appError.technicalMessage}`);
  const userMessage = messages[appError.code];
  return { ok: false, error: userMessage ? { ...appError, userMessage } : appError };
}

/** Por sección (orden y nombre); dentro de ella, activos primero y de mayor a menor precio. */
function compareServices(a: Service, b: Service): number {
  return (
    a.sectionOrder - b.sectionOrder ||
    a.sectionName.localeCompare(b.sectionName, "es") ||
    Number(b.isActive) - Number(a.isActive) ||
    b.price - a.price ||
    a.name.localeCompare(b.name, "es")
  );
}

export async function listServices(): Promise<Result<Service[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.from("services").select(SERVICE_COLUMNS);

    if (error) return failure("No se pudo leer el catálogo", error);
    const rows: unknown[] = Array.isArray(data) ? data : [];
    return {
      ok: true,
      value: rows
        .map(toService)
        .filter((s): s is Service => s !== null)
        .sort(compareServices),
    };
  } catch (error) {
    return failure("Error inesperado al leer el catálogo", error);
  }
}

function toRow(input: ServiceInput) {
  return {
    name: input.name,
    section_id: input.sectionId,
    level: input.level,
    price: input.price,
    duration_minutes: input.durationMinutes,
  };
}

/** Crea un servicio, activo. */
export async function createService(input: ServiceInput): Promise<Result<null>> {
  try {
    const supabase = await createClient();
    const { error } = await supabase.from("services").insert(toRow(input));
    return error
      ? failure("No se pudo crear el servicio", error, SAVE_MESSAGES)
      : { ok: true, value: null };
  } catch (error) {
    return failure("Error inesperado al crear el servicio", error);
  }
}

async function patchService(id: string, changes: Record<string, unknown>): Promise<Result<null>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("services")
      .update(changes)
      .eq("id", id)
      .select("id")
      .maybeSingle();
    if (error) return failure("No se pudo guardar el servicio", error, SAVE_MESSAGES);
    // Sin fila: no existe o RLS no deja cambiarlo.
    return data
      ? { ok: true, value: null }
      : failure(
          "No se pudo guardar el servicio",
          createAppError("FORBIDDEN", `UPDATE sin filas para ${id}`),
          SAVE_MESSAGES,
        );
  } catch (error) {
    return failure("Error inesperado al guardar el servicio", error);
  }
}

export async function updateService(id: string, input: ServiceInput): Promise<Result<null>> {
  return patchService(id, toRow(input));
}

/** Activa o desactiva. La base rechaza activar un servicio de una sección inactiva. */
export async function setServiceActive(id: string, isActive: boolean): Promise<Result<null>> {
  return patchService(id, { is_active: isActive });
}
