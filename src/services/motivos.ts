import "server-only";
import { createClient } from "@/lib/supabase/server";
import {
  createAppError,
  toAppError,
  type AppError,
  type AppErrorCode,
  type Result,
} from "@/lib/utils/errors";
import { CANCELLATION_REASON_OTHER, type CancellationReasonInput } from "@/lib/validations";

/**
 * Motivos de cancelación (tabla `cancellation_reasons`, migración 0017). Los lee
 * todo el personal activo; los crean, editan y desactivan el administrador y el
 * encargado. Nadie los borra. Quién puede qué lo decide la base.
 */

const REASON_COLUMNS = "id, code, name, sort_order, is_active, updated_at";

export interface CancellationReason {
  id: string;
  name: string;
  sortOrder: number;
  isActive: boolean;
  /** El motivo "otro" exige una nota. */
  requiresNote: boolean;
  updatedAt: string;
}

const SAVE_MESSAGES: Partial<Record<AppErrorCode, string>> = {
  CONFLICT: "Ya existe un motivo con ese nombre o uno casi igual, quizá inactivo.",
  FORBIDDEN: "Solo el administrador y el encargado modifican los motivos.",
};

function toReason(row: unknown): CancellationReason | null {
  if (typeof row !== "object" || row === null) return null;
  const r = row as Record<string, unknown>;
  if (
    typeof r.id !== "string" ||
    typeof r.code !== "string" ||
    typeof r.name !== "string" ||
    typeof r.sort_order !== "number" ||
    typeof r.is_active !== "boolean" ||
    typeof r.updated_at !== "string"
  ) {
    console.error("[motivos] Fila con formato inesperado.");
    return null;
  }
  return {
    id: r.id,
    name: r.name,
    sortOrder: r.sort_order,
    isActive: r.is_active,
    requiresNote: r.code === CANCELLATION_REASON_OTHER,
    updatedAt: r.updated_at,
  };
}

function failure<T>(
  context: string,
  error: unknown,
  messages: Partial<Record<AppErrorCode, string>> = {},
): Result<T> {
  const appError: AppError = toAppError(error);
  console.error(`[motivos] ${context}: ${appError.technicalMessage}`);
  const userMessage = messages[appError.code];
  return { ok: false, error: userMessage ? { ...appError, userMessage } : appError };
}

/** Todos los motivos, también los inactivos, en el orden en que se muestran. */
export async function listCancellationReasons(): Promise<Result<CancellationReason[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("cancellation_reasons")
      .select(REASON_COLUMNS)
      .order("sort_order", { ascending: true })
      .order("name", { ascending: true });

    if (error) return failure("No se pudieron leer los motivos", error);
    const rows: unknown[] = Array.isArray(data) ? data : [];
    return {
      ok: true,
      value: rows.map(toReason).filter((r): r is CancellationReason => r !== null),
    };
  } catch (error) {
    return failure("Error inesperado al leer los motivos", error);
  }
}

/** Crea un motivo, activo. El código sale del nombre y ya no cambia. */
export async function createCancellationReason(
  input: CancellationReasonInput,
): Promise<Result<null>> {
  try {
    const supabase = await createClient();
    const { error } = await supabase
      .from("cancellation_reasons")
      .insert({ code: input.code, name: input.name, sort_order: input.sortOrder });
    return error
      ? failure("No se pudo crear el motivo", error, SAVE_MESSAGES)
      : { ok: true, value: null };
  } catch (error) {
    return failure("Error inesperado al crear el motivo", error);
  }
}

async function patchReason(
  id: string,
  changes: Record<string, unknown>,
  messages: Partial<Record<AppErrorCode, string>> = SAVE_MESSAGES,
): Promise<Result<null>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("cancellation_reasons")
      .update(changes)
      .eq("id", id)
      .select("id")
      .maybeSingle();
    if (error) return failure("No se pudo guardar el motivo", error, messages);
    // Sin fila: no existe o RLS no deja cambiarlo.
    return data
      ? { ok: true, value: null }
      : failure(
          "No se pudo guardar el motivo",
          createAppError("FORBIDDEN", `UPDATE sin filas para ${id}`),
          messages,
        );
  } catch (error) {
    return failure("Error inesperado al guardar el motivo", error);
  }
}

export async function updateCancellationReason(
  id: string,
  input: CancellationReasonInput,
): Promise<Result<null>> {
  return patchReason(id, { name: input.name, sort_order: input.sortOrder });
}

/**
 * Activa o desactiva. Las citas ya canceladas conservan su motivo. La base rechaza
 * desactivar el último motivo activo.
 */
export async function setCancellationReasonActive(
  id: string,
  isActive: boolean,
): Promise<Result<null>> {
  return patchReason(
    id,
    { is_active: isActive },
    {
      ...SAVE_MESSAGES,
      VALIDATION: "Debe quedar al menos un motivo de cancelación activo. Activa otro primero.",
    },
  );
}
