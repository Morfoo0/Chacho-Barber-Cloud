import "server-only";
import { createClient } from "@/lib/supabase/server";
import {
  createAppError,
  toAppError,
  type AppError,
  type AppErrorCode,
  type Result,
} from "@/lib/utils/errors";
import type { SectionInput } from "@/lib/validations";

/**
 * Secciones del catálogo (tabla `service_sections`, migración 0017). Las lee todo
 * el personal activo; las crean, editan y desactivan el administrador y el
 * encargado. Nadie las borra. Quién puede qué lo decide la base.
 */

const SECTION_COLUMNS = "id, name, sort_order, is_active, updated_at";

export interface ServiceSection {
  id: string;
  name: string;
  sortOrder: number;
  isActive: boolean;
  updatedAt: string;
}

const SAVE_MESSAGES: Partial<Record<AppErrorCode, string>> = {
  CONFLICT: "Ya existe una sección con ese nombre.",
  FORBIDDEN: "Solo el administrador y el encargado modifican el catálogo.",
};

function toSection(row: unknown): ServiceSection | null {
  if (typeof row !== "object" || row === null) return null;
  const r = row as Record<string, unknown>;
  if (
    typeof r.id !== "string" ||
    typeof r.name !== "string" ||
    typeof r.sort_order !== "number" ||
    typeof r.is_active !== "boolean" ||
    typeof r.updated_at !== "string"
  ) {
    console.error("[secciones] Fila con formato inesperado.");
    return null;
  }
  return {
    id: r.id,
    name: r.name,
    sortOrder: r.sort_order,
    isActive: r.is_active,
    updatedAt: r.updated_at,
  };
}

function failure<T>(
  context: string,
  error: unknown,
  messages: Partial<Record<AppErrorCode, string>> = {},
): Result<T> {
  const appError: AppError = toAppError(error);
  console.error(`[secciones] ${context}: ${appError.technicalMessage}`);
  const userMessage = messages[appError.code];
  return { ok: false, error: userMessage ? { ...appError, userMessage } : appError };
}

/** Todas las secciones, en el orden en que se muestran. */
export async function listSections(): Promise<Result<ServiceSection[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("service_sections")
      .select(SECTION_COLUMNS)
      .order("sort_order", { ascending: true })
      .order("name", { ascending: true });

    if (error) return failure("No se pudieron leer las secciones", error);
    const rows: unknown[] = Array.isArray(data) ? data : [];
    return { ok: true, value: rows.map(toSection).filter((s): s is ServiceSection => s !== null) };
  } catch (error) {
    return failure("Error inesperado al leer las secciones", error);
  }
}

/** Crea una sección, activa. */
export async function createSection(input: SectionInput): Promise<Result<null>> {
  try {
    const supabase = await createClient();
    const { error } = await supabase
      .from("service_sections")
      .insert({ name: input.name, sort_order: input.sortOrder });
    return error
      ? failure("No se pudo crear la sección", error, SAVE_MESSAGES)
      : { ok: true, value: null };
  } catch (error) {
    return failure("Error inesperado al crear la sección", error);
  }
}

async function patchSection(
  id: string,
  changes: Record<string, unknown>,
  messages: Partial<Record<AppErrorCode, string>>,
): Promise<Result<null>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("service_sections")
      .update(changes)
      .eq("id", id)
      .select("id")
      .maybeSingle();
    if (error) return failure("No se pudo guardar la sección", error, messages);
    // Sin fila: no existe o RLS no deja cambiarla.
    return data
      ? { ok: true, value: null }
      : failure(
          "No se pudo guardar la sección",
          createAppError("FORBIDDEN", `UPDATE sin filas para ${id}`),
          messages,
        );
  } catch (error) {
    return failure("Error inesperado al guardar la sección", error);
  }
}

export async function updateSection(id: string, input: SectionInput): Promise<Result<null>> {
  return patchSection(id, { name: input.name, sort_order: input.sortOrder }, SAVE_MESSAGES);
}

/** Activa o desactiva. La base rechaza desactivar una sección con servicios activos. */
export async function setSectionActive(id: string, isActive: boolean): Promise<Result<null>> {
  return patchSection(
    id,
    { is_active: isActive },
    {
      ...SAVE_MESSAGES,
      VALIDATION:
        "Esta sección tiene servicios activos. Desactívalos o pásalos a otra sección primero.",
    },
  );
}
