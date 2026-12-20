import "server-only";
import { createClient } from "@/lib/supabase/server";
import { INACTIVE_ACCOUNT_MESSAGE } from "@/services/auth";
import { toAppError, type AppError } from "@/lib/utils/errors";

/**
 * Permisos del usuario de la sesión, para decidir qué mostrar en la interfaz.
 *
 * IMPORTANTE: esto es solo una capa de experiencia (ocultar botones). La
 * barrera real está en la base de datos (RLS, privilegios y triggers de las
 * migraciones 0013 a 0019): aunque alguien llame a la API directamente, las
 * mismas reglas se cumplen. Ver docs/seguridad.md.
 *
 * Las consultas usan el cliente con la clave publicable y la sesión del
 * usuario: RLS solo le deja ver su perfil, sus propios roles, su ficha de barbero y sus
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
  /** Perfil activo. Si no lo está, la base ignora sus roles y aquí todo es falso. */
  isActive: boolean;
  /** Roles activos asignados, aunque el perfil esté inactivo. */
  roles: RoleCode[];
  /** Rol barber y ficha de barbero activa (como lo exige la base). */
  isBarber: boolean;
  /** `barbers.id` de su ficha activa; nulo si no es barbero. */
  barberId: string | null;
  /** Rol cashier, con o sin turno abierto. */
  isCashier: boolean;
  /**
   * Cajero en turno (0019): rol cashier activo y el turno de la tienda abierto,
   * lo haya abierto él u otro cajero. Igual que private.is_cashier_on_shift.
   */
  isCashierOnShift: boolean;
  /** Rol admin (hoy, el dueño). */
  isAdmin: boolean;
  /** Ver la agenda: al menos la propia. */
  canViewAgenda: boolean;
  /** Ver la agenda de todos: cajero en turno, administrador (0015) y encargado (0017). */
  canViewAllAppointments: boolean;
  /** Barbero (para sí mismo), cajero en turno o administrador. El encargado no (0017). */
  canCreateAppointments: boolean;
  /** Modificar, reasignar, iniciar, terminar y registrar walk-ins: cajero en turno o administrador (0015). */
  canModifyAppointments: boolean;
  /** El barbero cancela (eliminación lógica, P3) las citas que creó para sí mismo. */
  canCancelOwnAppointments: boolean;
  /** Toda operación de caja exige turno abierto. */
  canOperateCash: boolean;
  canOpenShift: boolean;
  /** Hay un turno de caja abierto en la tienda (uno solo, 0005/0019). */
  shopShiftOpen: boolean;
  /** Cobrar citas terminadas: cajero o administrador, con el turno de la tienda abierto (0019). */
  canChargeAppointments: boolean;
  /** Cerrar el turno de la tienda: cualquier cajero o el administrador (0019). */
  canCloseShift: boolean;
  /** Registrar el descuento de una cita: solo el administrador con su sesión (0019). */
  canAuthorizeDiscounts: boolean;
  /** Pantalla de caja: los cajeros (abren, ven y cierran el turno de la tienda) y el administrador. */
  canUseCashRegister: boolean;
  /** Buscar clientes: barbero, cajero (con o sin turno), administrador (0016) o encargado (0017). */
  canViewCustomers: boolean;
  /** Dar de alta clientes: los mismos, menos el encargado (0016). */
  canCreateCustomers: boolean;
  /** Editar clientes: cajero en turno o administrador. El barbero no edita (0014). */
  canEditCustomers: boolean;
  /** Leer el catálogo: todo el personal activo, con o sin turno (0017). */
  canViewServices: boolean;
  /** Crear, editar y desactivar secciones, servicios y motivos de cancelación: administrador o encargado (0017). */
  canManageCatalog: boolean;
  /** Ver usuarios, asignar roles y desactivar o reactivar usuarios: solo administrador (0018). */
  canManageUsers: boolean;
}

export const INACTIVE_USER_MESSAGE = INACTIVE_ACCOUNT_MESSAGE;

/**
 * Por qué no puede ver, registrar o editar clientes, en palabras del usuario. La base
 * responde lo mismo a cualquier falta de permiso (42501 o 0 filas), así que el
 * motivo se deduce de su perfil y sus roles. Nulo si nada lo explica.
 */
export function customerDenialReason(
  access: UserAccess,
  action: "view" | "create" | "edit",
): string | null {
  if (!access.isActive) return INACTIVE_USER_MESSAGE;

  if (!access.canViewCustomers) {
    return access.roles.includes("barber")
      ? "Tienes rol de barbero, pero no una ficha de barbero activa. Pide al administrador que la revise."
      : "Tu usuario no tiene un rol que permita trabajar con clientes: barbero, cajero, encargado o administrador.";
  }
  if (action === "create" && !access.canCreateCustomers) {
    return "El encargado consulta clientes, pero no los registra. Pídeselo al cajero o al administrador.";
  }
  if (action === "edit" && !access.canEditCustomers) {
    return access.isCashier
      ? "Para editar clientes, el turno de caja de la tienda debe estar abierto."
      : "Solo el cajero en turno y el administrador editan clientes.";
  }
  return null;
}

export interface AppModule {
  href: string;
  label: string;
}

const MODULES: ReadonlyArray<AppModule & { allowed: (access: UserAccess) => boolean }> = [
  { href: "/agenda", label: "Agenda", allowed: (a) => a.canViewAgenda },
  { href: "/caja", label: "Caja", allowed: (a) => a.canUseCashRegister },
  { href: "/clientes", label: "Clientes", allowed: (a) => a.canViewCustomers },
  { href: "/servicios", label: "Servicios", allowed: (a) => a.canViewServices },
  { href: "/catalogo", label: "Catálogo", allowed: (a) => a.canManageCatalog },
  { href: "/usuarios", label: "Usuarios", allowed: (a) => a.canManageUsers },
];

/** Módulos que la persona puede abrir, en el orden del menú. Solo experiencia. */
export function listAllowedModules(access: UserAccess): AppModule[] {
  return MODULES.filter((module) => module.allowed(access)).map(({ href, label }) => ({
    href,
    label,
  }));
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
    const [profile, roles, profileRoles, barber, shopShift] = await Promise.all([
      supabase.from("profiles").select("is_active").eq("id", userId).limit(1),
      supabase.from("roles").select("id, code"),
      // "*" y no "role_id, is_active": así funciona con o sin la columna is_active (0018).
      supabase.from("profile_roles").select("*").eq("profile_id", userId),
      supabase.from("barbers").select("id").eq("profile_id", userId).eq("is_active", true).limit(1),
      // El turno de la tienda (uno solo). RLS deja verlo a cualquier cajero
      // activo y al administrador (0013 y 0019); al barbero no le hace falta.
      supabase.from("cash_shifts").select("id").eq("status", "open").limit(1),
    ]);

    const failed =
      profile.error ?? roles.error ?? profileRoles.error ?? barber.error ?? shopShift.error;
    if (failed) {
      const error = toAppError(failed);
      console.error(`[permisos] No se pudieron leer los permisos: ${error.technicalMessage}`);
      return { ok: false, error };
    }

    const codeById = new Map(rowsOf(roles.data).map((row) => [row.id, row.code]));
    // Un rol quitado queda inactivo (0018); la base ya no lo cuenta.
    const userRoles = rowsOf(profileRoles.data)
      .filter((row) => row.is_active !== false)
      .map((row) => codeById.get(row.role_id))
      .filter(isRoleCode);

    // Igual que has_role en la base: sin perfil activo, ningún rol cuenta.
    const isActive = rowsOf(profile.data)[0]?.is_active === true;
    const hasRole = (role: RoleCode) => isActive && userRoles.includes(role);

    const ownBarberId = rowsOf(barber.data)[0]?.id;
    const barberId = hasRole("barber") && typeof ownBarberId === "string" ? ownBarberId : null;
    const isBarber = barberId !== null;
    const isCashier = hasRole("cashier");
    const shopShiftOpen = rowsOf(shopShift.data).length > 0;
    const isCashierOnShift = isCashier && shopShiftOpen;
    const isAdmin = hasRole("admin");
    const isManager = hasRole("manager");
    const isStaff = isBarber || isCashierOnShift || isAdmin;

    return {
      ok: true,
      value: {
        isActive,
        roles: userRoles,
        isBarber,
        barberId,
        isCashier,
        isCashierOnShift,
        isAdmin,
        canViewAgenda: isStaff || isManager,
        canViewAllAppointments: isCashierOnShift || isAdmin || isManager,
        canCreateAppointments: isStaff,
        canModifyAppointments: isCashierOnShift || isAdmin,
        canCancelOwnAppointments: isBarber,
        canOperateCash: isCashierOnShift,
        // Un solo turno abierto en la tienda: se abre solo si no hay otro.
        canOpenShift: isCashier && !shopShiftOpen,
        shopShiftOpen,
        canChargeAppointments: isCashierOnShift || (isAdmin && shopShiftOpen),
        canCloseShift: isCashier || isAdmin,
        canAuthorizeDiscounts: isAdmin,
        canUseCashRegister: isCashier || isAdmin,
        canViewCustomers: isStaff || isCashier || isManager,
        canCreateCustomers: isStaff || isCashier,
        canEditCustomers: isCashierOnShift || isAdmin,
        canViewServices: isActive && userRoles.length > 0,
        canManageCatalog: isAdmin || isManager,
        canManageUsers: isAdmin,
      },
    };
  } catch (error) {
    const appError = toAppError(error);
    console.error(`[permisos] Error inesperado: ${appError.technicalMessage}`);
    return { ok: false, error: appError };
  }
}
