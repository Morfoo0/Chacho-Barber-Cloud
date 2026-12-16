import { invalid, valid, type ValidationResult } from "./types";

/**
 * Roles que se asignan desde /usuarios, en el orden en que se muestran. Son los
 * códigos de `public.roles` (0002); los nombres, los de la pantalla.
 */
export const USER_ROLE_CODES = ["admin", "manager", "cashier", "barber"] as const;

export type UserRoleCode = (typeof USER_ROLE_CODES)[number];

export const USER_ROLE_LABELS: Readonly<Record<UserRoleCode, string>> = {
  admin: "Administrador",
  manager: "Encargado",
  cashier: "Cajero",
  barber: "Barbero",
};

/** Lo mismo que acepta `set_user_roles` (0018). */
export const BARBER_DISPLAY_NAME_MAX_LENGTH = 60;

export const USER_SEARCH_MAX_LENGTH = 80;

export function isUserRoleCode(value: unknown): value is UserRoleCode {
  return typeof value === "string" && (USER_ROLE_CODES as readonly string[]).includes(value);
}

export interface UserRolesInput {
  roles: UserRoleCode[];
  /** Nombre para la agenda; solo con el rol barbero. Nulo: lo decide la base. */
  barberDisplayName: string | null;
}

export type UserRolesFieldErrors = Partial<Record<"roles" | "barberDisplayName", string>>;

/**
 * Valida los roles marcados y el nombre para la agenda. Un código desconocido es
 * un formulario alterado: se rechaza. Ningún rol es válido (deja al usuario sin
 * acceso); quitarse el propio rol de administrador lo rechaza la base.
 */
export function validateUserRolesInput(input: {
  roles: ReadonlyArray<string>;
  barberDisplayName: string;
}): { ok: true; value: UserRolesInput } | { ok: false; fieldErrors: UserRolesFieldErrors } {
  if (!input.roles.every(isUserRoleCode)) {
    return { ok: false, fieldErrors: { roles: "Elige roles de la lista." } };
  }
  const roles = USER_ROLE_CODES.filter((code) => input.roles.includes(code));

  if (!roles.includes("barber")) {
    return { ok: true, value: { roles, barberDisplayName: null } };
  }

  const name = validateBarberDisplayName(input.barberDisplayName);
  return name.ok
    ? { ok: true, value: { roles, barberDisplayName: name.value } }
    : { ok: false, fieldErrors: { barberDisplayName: name.message } };
}

function validateBarberDisplayName(input: string): ValidationResult<string> {
  const name = input.trim().replace(/\s+/g, " ");
  if (name.length === 0) return invalid("Escribe el nombre que se muestra en la agenda.");
  if (name.length > BARBER_DISPLAY_NAME_MAX_LENGTH) {
    return invalid(
      `El nombre para la agenda admite hasta ${BARBER_DISPLAY_NAME_MAX_LENGTH} caracteres.`,
    );
  }
  return valid(name);
}
