"use server";

import { revalidatePath } from "next/cache";
import type { UserRolesFormState } from "@/components/users/UserRolesForm";
import type { UserStatusToggleState } from "@/components/users/UserStatusToggle";
import { DEFAULT_USER_MESSAGES, type Result } from "@/lib/utils/errors";
import { isUuid, validateUserRolesInput } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { setUserActive, setUserRoles } from "@/services/usuarios";

/**
 * Server Actions de /usuarios. Validan en el servidor; quién puede asignar roles
 * y desactivar usuarios (solo el administrador) y las reglas del último
 * administrador las decide la base (0018).
 */

function readText(formData: FormData, name: string): string {
  const value = formData.get(name);
  return typeof value === "string" ? value : "";
}

/** Mensaje de error, o nulo si se guardó; en ese caso refresca lo que depende de roles. */
function finish(result: Result<null>): string | null {
  if (!result.ok) return result.error.userMessage;
  // El menú (layout) y la agenda dependen de roles y barberos activos.
  revalidatePath("/", "layout");
  return null;
}

export async function saveUserRolesAction(
  _prevState: UserRolesFormState,
  formData: FormData,
): Promise<UserRolesFormState> {
  if (!(await getCurrentUser())) {
    return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED, fieldErrors: {} };
  }
  const id = readText(formData, "id");
  if (!isUuid(id)) return { error: DEFAULT_USER_MESSAGES.VALIDATION, fieldErrors: {} };

  const checked = validateUserRolesInput({
    roles: formData.getAll("roles").filter((value): value is string => typeof value === "string"),
    barberDisplayName: readText(formData, "barberDisplayName"),
  });
  if (!checked.ok) return { error: null, fieldErrors: checked.fieldErrors };

  return { error: finish(await setUserRoles(id, checked.value)), fieldErrors: {} };
}

export async function toggleUserActiveAction(
  _prevState: UserStatusToggleState,
  formData: FormData,
): Promise<UserStatusToggleState> {
  if (!(await getCurrentUser())) return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED };
  const id = readText(formData, "id");
  const isActive = readText(formData, "isActive");
  if (!isUuid(id) || (isActive !== "true" && isActive !== "false")) {
    return { error: DEFAULT_USER_MESSAGES.VALIDATION };
  }
  return { error: finish(await setUserActive(id, isActive === "true")) };
}
