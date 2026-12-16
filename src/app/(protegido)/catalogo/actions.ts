"use server";

import { revalidatePath } from "next/cache";
import type { ActiveToggleState } from "@/components/catalog/ActiveToggle";
import type { SectionFormState } from "@/components/catalog/SectionForm";
import type { ServiceFormState } from "@/components/catalog/ServiceForm";
import { DEFAULT_USER_MESSAGES, type Result } from "@/lib/utils/errors";
import {
  isUuid,
  validateCancellationReasonInput,
  validateSectionInput,
  validateServiceInput,
} from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import {
  createCancellationReason,
  setCancellationReasonActive,
  updateCancellationReason,
} from "@/services/motivos";
import { createSection, setSectionActive, updateSection } from "@/services/secciones";
import { createService, setServiceActive, updateService } from "@/services/servicios";

/**
 * Server Actions de /catalogo. Validan en el servidor; quién puede modificar el
 * catálogo (administrador y encargado) lo decide la base (0017).
 */

function readText(formData: FormData, name: string): string {
  const value = formData.get(name);
  return typeof value === "string" ? value : "";
}

/** Mensaje de error, o nulo si se guardó; en ese caso refresca lo que usa el catálogo. */
function finish(result: Result<null>): string | null {
  if (!result.ok) return result.error.userMessage;
  revalidatePath("/catalogo");
  revalidatePath("/catalogo/secciones");
  revalidatePath("/catalogo/servicios");
  revalidatePath("/catalogo/motivos");
  revalidatePath("/servicios");
  revalidatePath("/agenda");
  return null;
}

/** Sin id es un alta; con id, una edición. */
export async function saveSectionAction(
  _prevState: SectionFormState,
  formData: FormData,
): Promise<SectionFormState> {
  if (!(await getCurrentUser())) {
    return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED, fieldErrors: {} };
  }
  const id = formData.has("id") ? readText(formData, "id") : null;
  if (id !== null && !isUuid(id)) {
    return { error: DEFAULT_USER_MESSAGES.VALIDATION, fieldErrors: {} };
  }

  const checked = validateSectionInput({
    name: readText(formData, "name"),
    sortOrder: readText(formData, "sortOrder"),
  });
  if (!checked.ok) return { error: null, fieldErrors: checked.fieldErrors };

  const result = id ? await updateSection(id, checked.value) : await createSection(checked.value);
  return { error: finish(result), fieldErrors: {} };
}

/** Sin id es un alta; con id, una edición. */
export async function saveServiceAction(
  _prevState: ServiceFormState,
  formData: FormData,
): Promise<ServiceFormState> {
  if (!(await getCurrentUser())) {
    return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED, fieldErrors: {} };
  }
  const id = formData.has("id") ? readText(formData, "id") : null;
  if (id !== null && !isUuid(id)) {
    return { error: DEFAULT_USER_MESSAGES.VALIDATION, fieldErrors: {} };
  }

  const checked = validateServiceInput({
    name: readText(formData, "name"),
    sectionId: readText(formData, "sectionId"),
    level: readText(formData, "level"),
    price: readText(formData, "price"),
    durationMinutes: readText(formData, "durationMinutes"),
  });
  if (!checked.ok) return { error: null, fieldErrors: checked.fieldErrors };

  const result = id ? await updateService(id, checked.value) : await createService(checked.value);
  return { error: finish(result), fieldErrors: {} };
}

/** Motivos de cancelación: los mismos campos que una sección. Sin id es un alta. */
export async function saveReasonAction(
  _prevState: SectionFormState,
  formData: FormData,
): Promise<SectionFormState> {
  if (!(await getCurrentUser())) {
    return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED, fieldErrors: {} };
  }
  const id = formData.has("id") ? readText(formData, "id") : null;
  if (id !== null && !isUuid(id)) {
    return { error: DEFAULT_USER_MESSAGES.VALIDATION, fieldErrors: {} };
  }

  const checked = validateCancellationReasonInput({
    name: readText(formData, "name"),
    sortOrder: readText(formData, "sortOrder"),
  });
  if (!checked.ok) return { error: null, fieldErrors: checked.fieldErrors };

  const result = id
    ? await updateCancellationReason(id, checked.value)
    : await createCancellationReason(checked.value);
  return { error: finish(result), fieldErrors: {} };
}

async function toggle(
  formData: FormData,
  save: (id: string, isActive: boolean) => Promise<Result<null>>,
): Promise<ActiveToggleState> {
  if (!(await getCurrentUser())) return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED };
  const id = readText(formData, "id");
  const isActive = readText(formData, "isActive");
  if (!isUuid(id) || (isActive !== "true" && isActive !== "false")) {
    return { error: DEFAULT_USER_MESSAGES.VALIDATION };
  }
  return { error: finish(await save(id, isActive === "true")) };
}

export async function toggleSectionAction(
  _prevState: ActiveToggleState,
  formData: FormData,
): Promise<ActiveToggleState> {
  return toggle(formData, setSectionActive);
}

export async function toggleServiceAction(
  _prevState: ActiveToggleState,
  formData: FormData,
): Promise<ActiveToggleState> {
  return toggle(formData, setServiceActive);
}

export async function toggleReasonAction(
  _prevState: ActiveToggleState,
  formData: FormData,
): Promise<ActiveToggleState> {
  return toggle(formData, setCancellationReasonActive);
}
