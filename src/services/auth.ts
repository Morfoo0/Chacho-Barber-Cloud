import "server-only";
import { isAuthRetryableFetchError } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/server";
import { createAppError, toAppError, type AppError } from "@/lib/utils/errors";

/**
 * Autenticación con Supabase Auth (solo servidor).
 *
 * La sesión vive en cookies que administra @supabase/ssr; aquí nunca se leen
 * ni se guardan tokens a mano.
 */

/** Mensaje único para credenciales inválidas: no revela si el correo existe. */
export const INVALID_CREDENTIALS_MESSAGE = "Correo o contraseña incorrectos.";

/** Perfil desactivado (0018). permissions.ts lo reutiliza como INACTIVE_USER_MESSAGE. */
export const INACTIVE_ACCOUNT_MESSAGE =
  "Tu usuario está desactivado. Pide al administrador que lo reactive.";

const TOO_MANY_ATTEMPTS_MESSAGE =
  "Demasiados intentos de inicio de sesión. Espera unos minutos e inténtalo de nuevo.";

export interface CurrentUser {
  id: string;
  email: string | null;
}

/**
 * Inicia sesión con correo y contraseña. Devuelve `null` si todo salió bien
 * o un AppError con un mensaje seguro para el usuario.
 */
export async function signInWithEmail(email: string, password: string): Promise<AppError | null> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.auth.signInWithPassword({ email, password });
    if (!error) {
      // Un usuario desactivado (0018) no entra: se cierra la sesión recién creada.
      // Solo se llega aquí con la contraseña correcta, así que no revela cuentas.
      const { data: profile } = await supabase
        .from("profiles")
        .select("is_active")
        .eq("id", data.user.id)
        .maybeSingle();
      if (profile?.is_active === false) {
        await supabase.auth.signOut({ scope: "local" });
        return createAppError(
          "FORBIDDEN",
          "Inicio de sesión de un perfil inactivo",
          INACTIVE_ACCOUNT_MESSAGE,
        );
      }
      return null;
    }

    const appError = toAppError(error);
    // Solo el detalle técnico va al log del servidor (sin correo ni contraseña).
    console.error(`[auth] Inicio de sesión rechazado: ${appError.technicalMessage}`);

    if (isAuthRetryableFetchError(error)) {
      return createAppError("NETWORK", appError.technicalMessage);
    }
    if (error.status === 429) {
      return createAppError("FORBIDDEN", appError.technicalMessage, TOO_MANY_ATTEMPTS_MESSAGE);
    }
    if (error.status !== undefined && error.status >= 500) {
      return createAppError("UNKNOWN", appError.technicalMessage);
    }
    // Credenciales inválidas, correo sin confirmar, usuario bloqueado, etc.:
    // siempre el mismo mensaje, para no revelar si la cuenta existe.
    return createAppError("UNAUTHORIZED", appError.technicalMessage, INVALID_CREDENTIALS_MESSAGE);
  } catch (error) {
    const appError = toAppError(error);
    console.error(`[auth] Error inesperado al iniciar sesión: ${appError.technicalMessage}`);
    return appError;
  }
}

/** Cierra la sesión de este navegador (no la de otros dispositivos del usuario). */
export async function signOutCurrentSession(): Promise<void> {
  try {
    const supabase = await createClient();
    const { error } = await supabase.auth.signOut({ scope: "local" });
    if (error) {
      console.error(`[auth] Error al cerrar sesión: ${toAppError(error).technicalMessage}`);
    }
  } catch (error) {
    console.error(
      `[auth] Error inesperado al cerrar sesión: ${toAppError(error).technicalMessage}`,
    );
  }
}

/**
 * Usuario de la sesión actual, o `null` si no hay sesión válida.
 * `getClaims()` valida la firma del JWT; no confía solo en lo que trae la cookie.
 */
export async function getCurrentUser(): Promise<CurrentUser | null> {
  const supabase = await createClient();
  const { data, error } = await supabase.auth.getClaims();
  if (error || !data) return null;
  return { id: data.claims.sub, email: data.claims.email ?? null };
}
