import { isAuthError } from "@supabase/supabase-js";

/**
 * Manejo de errores de la aplicación.
 *
 * Regla: al usuario solo se le muestra `userMessage`. `technicalMessage` es para
 * logs del servidor y nunca debe renderizarse en la interfaz.
 */

export type AppErrorCode =
  | "VALIDATION"
  | "NOT_FOUND"
  | "UNAUTHORIZED"
  | "FORBIDDEN"
  | "CONFLICT"
  | "NETWORK"
  | "DATABASE"
  | "UNKNOWN";

export interface AppError {
  /** Categoría estable del error; útil para decidir qué hacer en la interfaz. */
  code: AppErrorCode;
  /** Mensaje en español, seguro para mostrar al usuario. */
  userMessage: string;
  /** Detalle técnico para logs. No mostrar al usuario. */
  technicalMessage: string;
}

/** Resultado de una operación de servicio: el valor o un AppError seguro. */
export type Result<T> = { ok: true; value: T } | { ok: false; error: AppError };

export const DEFAULT_USER_MESSAGES: Readonly<Record<AppErrorCode, string>> = {
  VALIDATION: "Revisa los datos capturados e inténtalo de nuevo.",
  NOT_FOUND: "No se encontró la información solicitada.",
  UNAUTHORIZED: "Tu sesión no es válida o expiró. Inicia sesión de nuevo.",
  FORBIDDEN: "No tienes permiso para realizar esta acción.",
  CONFLICT: "El registro ya existe o entra en conflicto con otro.",
  NETWORK: "No se pudo conectar con el servidor. Revisa tu conexión e inténtalo de nuevo.",
  DATABASE: "Ocurrió un error al guardar o consultar la información.",
  UNKNOWN: "Ocurrió un error inesperado. Inténtalo de nuevo.",
};

export function createAppError(
  code: AppErrorCode,
  technicalMessage: string,
  userMessage: string = DEFAULT_USER_MESSAGES[code],
): AppError {
  return { code, userMessage, technicalMessage };
}

export function isAppError(value: unknown): value is AppError {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return (
    typeof candidate.code === "string" &&
    candidate.code in DEFAULT_USER_MESSAGES &&
    typeof candidate.userMessage === "string" &&
    typeof candidate.technicalMessage === "string"
  );
}

/**
 * Códigos de PostgreSQL (SQLSTATE) y de PostgREST (PGRST*) más comunes.
 * Referencias: https://www.postgresql.org/docs/current/errcodes-appendix.html
 * y https://postgrest.org/en/stable/references/errors.html
 */
const POSTGRES_CODE_MAP: Readonly<Record<string, AppErrorCode>> = {
  "23505": "CONFLICT", // unique_violation
  "23503": "CONFLICT", // foreign_key_violation
  "23P01": "CONFLICT", // exclusion_violation (citas traslapadas)
  "23502": "VALIDATION", // not_null_violation
  "23514": "VALIDATION", // check_violation
  "22P02": "VALIDATION", // invalid_text_representation
  "22003": "VALIDATION", // numeric_value_out_of_range
  "42501": "FORBIDDEN", // insufficient_privilege (incluye RLS)
  P0002: "NOT_FOUND", // no_data_found
  PGRST116: "NOT_FOUND", // .single() sin resultados
  PGRST301: "UNAUTHORIZED", // JWT inválido o expirado
  PGRST302: "UNAUTHORIZED", // falta autenticación
};

/** Forma mínima de un error de PostgREST (PostgrestError de supabase-js). */
interface PostgrestLikeError {
  message: string;
  code: string;
  details?: string | null;
  hint?: string | null;
}

function isPostgrestLikeError(value: unknown): value is PostgrestLikeError {
  if (typeof value !== "object" || value === null) return false;
  const candidate = value as Record<string, unknown>;
  return typeof candidate.message === "string" && typeof candidate.code === "string";
}

function authStatusToCode(status: number | undefined): AppErrorCode {
  if (status === 401) return "UNAUTHORIZED";
  if (status === 403) return "FORBIDDEN";
  if (status === 404) return "NOT_FOUND";
  if (status === 422 || status === 400) return "VALIDATION";
  return "UNKNOWN";
}

/**
 * Convierte cualquier error (de Supabase Auth, PostgREST/PostgreSQL, de red o
 * desconocido) a un AppError con un mensaje genérico y seguro para el usuario.
 * El detalle original solo queda en `technicalMessage`.
 */
export function toAppError(error: unknown): AppError {
  if (isAppError(error)) return error;

  if (isAuthError(error)) {
    const code = authStatusToCode(error.status);
    return createAppError(code, `[auth${error.code ? `:${error.code}` : ""}] ${error.message}`);
  }

  if (isPostgrestLikeError(error)) {
    const code = POSTGRES_CODE_MAP[error.code] ?? "DATABASE";
    const extra = [error.details, error.hint].filter(Boolean).join(" | ");
    return createAppError(code, `[db:${error.code}] ${error.message}${extra ? ` (${extra})` : ""}`);
  }

  if (error instanceof TypeError && /fetch|network/i.test(error.message)) {
    return createAppError("NETWORK", error.message);
  }

  if (error instanceof Error) {
    return createAppError("UNKNOWN", error.message);
  }

  return createAppError("UNKNOWN", String(error));
}
