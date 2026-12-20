"use server";

import { revalidatePath } from "next/cache";
import type { CloseShiftFormState } from "@/components/cash/CloseShiftForm";
import type { OpenShiftFormState } from "@/components/cash/OpenShiftForm";
import { DEFAULT_USER_MESSAGES } from "@/lib/utils/errors";
import { validateCloseShiftInput, validateOpenShiftInput } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { closeShift, openShift } from "@/services/caja";

/**
 * Server Actions de /caja. Validan en el servidor; quién abre y quién cierra,
 * el esperado y que un turno cerrado no cambie lo decide la base (0019).
 * No hay acción para borrar cobros ni turnos.
 */

function readText(formData: FormData, name: string): string {
  const value = formData.get(name);
  return typeof value === "string" ? value : "";
}

export async function openShiftAction(
  _prevState: OpenShiftFormState,
  formData: FormData,
): Promise<OpenShiftFormState> {
  if (!(await getCurrentUser())) {
    return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED, fieldErrors: {} };
  }
  const checked = validateOpenShiftInput({
    shiftType: readText(formData, "shiftType"),
    openingFloat: readText(formData, "openingFloat"),
  });
  if (!checked.ok) return { error: null, fieldErrors: checked.fieldErrors };

  const result = await openShift(checked.value.shiftType, checked.value.openingFloat);
  if (!result.ok) return { error: result.error.userMessage, fieldErrors: {} };

  // El turno abierto cambia los permisos de toda la app (agenda, clientes, menú).
  revalidatePath("/", "layout");
  return { error: null, fieldErrors: {} };
}

export async function closeShiftAction(
  _prevState: CloseShiftFormState,
  formData: FormData,
): Promise<CloseShiftFormState> {
  if (!(await getCurrentUser())) {
    return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED, fieldErrors: {} };
  }
  const checked = validateCloseShiftInput({
    shiftId: readText(formData, "shiftId"),
    countedCash: readText(formData, "countedCash"),
    notes: readText(formData, "notes"),
  });
  if (!checked.ok) {
    return Object.keys(checked.fieldErrors).length > 0
      ? { error: null, fieldErrors: checked.fieldErrors }
      : { error: DEFAULT_USER_MESSAGES.VALIDATION, fieldErrors: {} };
  }

  const result = await closeShift(
    checked.value.shiftId,
    checked.value.countedCash,
    checked.value.notes,
  );
  if (!result.ok) return { error: result.error.userMessage, fieldErrors: {} };

  revalidatePath("/", "layout");
  return { error: null, fieldErrors: {} };
}
