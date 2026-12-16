import "server-only";
import { createClient } from "@/lib/supabase/server";
import { toAppError, type AppError, type AppErrorCode, type Result } from "@/lib/utils/errors";
import { isUserRoleCode, type UserRoleCode, type UserRolesInput } from "@/lib/validations";

/**
 * Usuarios y roles (migración 0018). Todo pasa por tres funciones RPC que
 * validan por dentro que quien llama sea administrador activo: list_users,
 * set_user_roles y set_user_active. Las tablas siguen cerradas a escritura
 * directa, y la base también impide quedarse sin administrador activo,
 * desactivarse a uno mismo y quitarse el propio rol de administrador.
 * Nada se borra: quitar un rol o desactivar a alguien solo lo marca inactivo.
 */

export interface AppUser {
  id: string;
  fullName: string;
  email: string | null;
  isActive: boolean;
  roles: UserRoleCode[];
  /** Ficha en `barbers`, si alguna vez fue barbero. */
  barber: { displayName: string; isActive: boolean } | null;
}

const FORBIDDEN_MESSAGE = "Solo el administrador administra usuarios y roles.";

/** Reglas de la base que se distinguen por su `hint` (0018). */
const HINT_MESSAGES: Readonly<Record<string, string>> = {
  ultimo_admin: "Debe quedar al menos un administrador activo.",
  propio_usuario: "No puedes desactivar tu propio usuario.",
  propio_admin: "No puedes quitarte tu propio rol de administrador.",
  nombre_largo: "El nombre para la agenda admite hasta 60 caracteres.",
};

const CODE_MESSAGES: Partial<Record<AppErrorCode, string>> = {
  FORBIDDEN: FORBIDDEN_MESSAGE,
  NOT_FOUND: "El usuario ya no existe.",
};

function failure<T>(context: string, error: unknown): Result<T> {
  const appError: AppError = toAppError(error);
  console.error(`[usuarios] ${context}: ${appError.technicalMessage}`);

  const hint =
    typeof error === "object" && error !== null && "hint" in error
      ? (error as { hint: unknown }).hint
      : null;
  const userMessage =
    (typeof hint === "string" ? HINT_MESSAGES[hint] : undefined) ?? CODE_MESSAGES[appError.code];
  return { ok: false, error: userMessage ? { ...appError, userMessage } : appError };
}

function toUser(row: unknown): AppUser | null {
  if (typeof row !== "object" || row === null) return null;
  const r = row as Record<string, unknown>;
  if (
    typeof r.profile_id !== "string" ||
    typeof r.full_name !== "string" ||
    typeof r.is_active !== "boolean" ||
    !Array.isArray(r.role_codes)
  ) {
    console.error("[usuarios] Fila con formato inesperado.");
    return null;
  }
  return {
    id: r.profile_id,
    fullName: r.full_name,
    email: typeof r.email === "string" ? r.email : null,
    isActive: r.is_active,
    roles: r.role_codes.filter(isUserRoleCode),
    barber:
      typeof r.barber_display_name === "string"
        ? { displayName: r.barber_display_name, isActive: r.barber_is_active === true }
        : null,
  };
}

/** Todos los usuarios, ordenados por nombre. Solo administrador. */
export async function listUsers(): Promise<Result<AppUser[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.rpc("list_users");
    if (error) return failure("No se pudieron leer los usuarios", error);
    const rows: unknown[] = Array.isArray(data) ? data : [];
    return { ok: true, value: rows.map(toUser).filter((u): u is AppUser => u !== null) };
  } catch (error) {
    return failure("Error inesperado al leer los usuarios", error);
  }
}

/** Deja al usuario con exactamente estos roles; con barbero, crea o reactiva su ficha. */
export async function setUserRoles(userId: string, input: UserRolesInput): Promise<Result<null>> {
  try {
    const supabase = await createClient();
    const { error } = await supabase.rpc("set_user_roles", {
      p_profile_id: userId,
      p_role_codes: input.roles,
      p_barber_display_name: input.barberDisplayName,
    });
    return error ? failure("No se pudieron guardar los roles", error) : { ok: true, value: null };
  } catch (error) {
    return failure("Error inesperado al guardar los roles", error);
  }
}

/** Desactiva o reactiva a un usuario. Sus datos y citas se conservan. */
export async function setUserActive(userId: string, isActive: boolean): Promise<Result<null>> {
  try {
    const supabase = await createClient();
    const { error } = await supabase.rpc("set_user_active", {
      p_profile_id: userId,
      p_is_active: isActive,
    });
    return error ? failure("No se pudo cambiar el estado", error) : { ok: true, value: null };
  } catch (error) {
    return failure("Error inesperado al cambiar el estado", error);
  }
}

/**
 * Filtra por nombre o correo, sin distinguir mayúsculas ni acentos. La lista de
 * usuarios es corta (el equipo de la barbería): se filtra en el servidor de la app.
 */
export function filterUsers(users: ReadonlyArray<AppUser>, query: string): AppUser[] {
  const needle = normalize(query);
  if (!needle) return [...users];
  return users.filter(
    (user) =>
      normalize(user.fullName).includes(needle) || normalize(user.email ?? "").includes(needle),
  );
}

function normalize(text: string): string {
  return text
    .normalize("NFD")
    .replace(/\p{Diacritic}/gu, "")
    .toLowerCase()
    .trim();
}
