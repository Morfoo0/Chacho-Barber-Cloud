import "server-only";
import { createClient } from "@/lib/supabase/server";
import { toAppError, type AppError } from "@/lib/utils/errors";

/**
 * Permisos del usuario de la sesión, para decidir qué mostrar en la interfaz.
 *
 * IMPORTANTE: esto es solo una capa de experiencia (ocultar botones). La
 * barrera real está en la base de datos (RLS, privilegios y triggers de las
 * migraciones 0013 a 0015): aunque alguien llame a la API directamente, las mismas
 * reglas se cumplen. Ver docs/seguridad.md.
 *
 * Las consultas usan el cliente con la clave publicable y la sesión del
 * usuario: RLS solo le deja ver sus propios roles, su ficha de barbero y sus
 * turnos.
 */

export type RoleCode = "admin" | "manager" | "cashier" | "barber";

export const ROLE_LABELS: Readonly<Record<RoleCode, string>> = {
  admin: "Administrador",
  manager: "Encargado",
  cashier: "Cajero",
  barber: "Barbero",
};

export interface UserAccess {
  roles: RoleCode[];
  /** Rol barber y ficha de barbero activa (como lo exige la base). */
  isBarber: boolean;
  /** `barbers.id` de su ficha activa; nulo si no es barbero. */
  barberId: string | null;
  /** Rol cashier y un turno abierto a su nombre. */
  isCashierOnShift: boolean;
  /** Rol admin (hoy, el dueño). */
  isAdmin: boolean;
  /** Ver la agenda: el barbero, la suya; cajero en turno y administrador, todas (0015). */
  canViewAgenda: boolean;
  canCreateAppointments: boolean;
  /** Modificar, reasignar, iniciar, terminar y registrar walk-ins: cajero en turno o administrador (0015). */
  canModifyAppointments: boolean;
  /** El barbero cancela (eliminación lógica, P3) las citas que creó para sí mismo. */
  canCancelOwnAppointments: boolean;
  /** Toda operación de caja exige turno abierto. */
  canOperateCash: boolean;
  canOpenShift: boolean;
  /** Consultar y dar de alta clientes: barbero, cajero en turno o administrador (0014). */
  canManageCustomers: boolean;
  /** Editar clientes: cajero en turno o administrador. El barbero no edita (0014). */
  canEditCustomers: boolean;
  /** Leer el catálogo de servicios: barbero, cajero en turno o administrador (0014). */
  canViewServices: boolean;
}

export type UserAccessResult = { ok: true; value: UserAccess } | { ok: false; error: AppError };

const ROLE_CODES = Object.keys(ROLE_LABELS) as RoleCode[];

function isRoleCode(value: unknown): value is RoleCode {
  return typeof value === "string" && (ROLE_CODES as string[]).includes(value);
}

/** Filas de una respuesta de Supabase sin depender de tipos generados. */
function rowsOf(data: unknown): Record<string, unknown>[] {
  return Array.isArray(data)
    ? data.filter((row): row is Record<string, unknown> => typeof row === "object" && row !== null)
    : [];
}

export async function getUserAccess(userId: string): Promise<UserAccessResult> {
  try {
    const supabase = await createClient();
    const [roles, profileRoles, barber, openShift] = await Promise.all([
      supabase.from("roles").select("id, code"),
      supabase.from("profile_roles").select("role_id").eq("profile_id", userId),
      supabase.from("barbers").select("id").eq("profile_id", userId).eq("is_active", true).limit(1),
      supabase
        .from("cash_shifts")
        .select("id")
        .eq("cashier_id", userId)
        .eq("status", "open")
        .limit(1),
    ]);

    const failed = roles.error ?? profileRoles.error ?? barber.error ?? openShift.error;
    if (failed) {
      const error = toAppError(failed);
      console.error(`[permisos] No se pudieron leer los permisos: ${error.technicalMessage}`);
      return { ok: false, error };
    }

    const codeById = new Map(rowsOf(roles.data).map((row) => [row.id, row.code]));
    const userRoles = rowsOf(profileRoles.data)
      .map((row) => codeById.get(row.role_id))
      .filter(isRoleCode);

    const ownBarberId = rowsOf(barber.data)[0]?.id;
    const barberId =
      userRoles.includes("barber") && typeof ownBarberId === "string" ? ownBarberId : null;
    const isBarber = barberId !== null;
    const isCashier = userRoles.includes("cashier");
    const isCashierOnShift = isCashier && rowsOf(openShift.data).length > 0;
    const isAdmin = userRoles.includes("admin");
    const isStaff = isBarber || isCashierOnShift || isAdmin;

    return {
      ok: true,
      value: {
        roles: userRoles,
        isBarber,
        barberId,
        isCashierOnShift,
        isAdmin,
        canViewAgenda: isStaff,
        canCreateAppointments: isStaff,
        canModifyAppointments: isCashierOnShift || isAdmin,
        canCancelOwnAppointments: isBarber,
        canOperateCash: isCashierOnShift,
        canOpenShift: isCashier && !isCashierOnShift,
        canManageCustomers: isStaff,
        canEditCustomers: isCashierOnShift || isAdmin,
        canViewServices: isStaff,
      },
    };
  } catch (error) {
    const appError = toAppError(error);
    console.error(`[permisos] Error inesperado: ${appError.technicalMessage}`);
    return { ok: false, error: appError };
  }
}
