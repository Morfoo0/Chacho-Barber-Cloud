"use server";

import { revalidatePath } from "next/cache";
import type {
  CustomerFormState,
  CustomerFormValues,
  SavedCustomer,
} from "@/components/forms/CustomerForm";
import { DEFAULT_USER_MESSAGES, type AppError } from "@/lib/utils/errors";
import { splitFullName, validateCustomerInput } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { createCustomer, updateCustomer, type Customer } from "@/services/clientes";
import { customerDenialReason, getUserAccess } from "@/services/permissions";

/**
 * Server Actions de clientes, también del alta desde la agenda. Validan en el servidor (aunque el navegador ya
 * lo haya hecho); quién puede dar de alta o editar lo decide la base
 * (0014 y 0016).
 */

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function readText(formData: FormData, name: string): string {
  const value = formData.get(name);
  return typeof value === "string" ? value : "";
}

function readValues(formData: FormData): CustomerFormValues {
  return {
    firstName: readText(formData, "firstName"),
    lastName: readText(formData, "lastName"),
    phone: readText(formData, "phone"),
    notes: readText(formData, "notes"),
  };
}

function errorState(values: CustomerFormValues, error: string): CustomerFormState {
  return { values, error, fieldErrors: {}, success: null, saved: null };
}

function toSaved({ id, fullName, phone }: Customer): SavedCustomer {
  return { id, fullName, phone };
}

/**
 * Mensaje para el usuario cuando la base rechaza. Si fue por permisos, se
 * consulta su acceso para decir el motivo real (desactivado, sin rol, sin turno).
 */
async function rejectionMessage(
  error: AppError,
  userId: string,
  action: "create" | "edit",
): Promise<string> {
  if (error.code !== "FORBIDDEN") return error.userMessage;
  const access = await getUserAccess(userId);
  return (access.ok && customerDenialReason(access.value, action)) || error.userMessage;
}

export async function createCustomerAction(
  _prevState: CustomerFormState,
  formData: FormData,
): Promise<CustomerFormState> {
  const values = readValues(formData);
  const user = await getCurrentUser();
  if (!user) return errorState(values, DEFAULT_USER_MESSAGES.UNAUTHORIZED);

  const checked = validateCustomerInput(values);
  if (!checked.ok) {
    return { values, error: null, fieldErrors: checked.fieldErrors, success: null, saved: null };
  }

  const result = await createCustomer(checked.value, user.id);
  if (!result.ok) {
    return errorState(values, await rejectionMessage(result.error, user.id, "create"));
  }

  revalidatePath("/clientes");
  return {
    values: { firstName: "", lastName: "", phone: "", notes: "" },
    error: null,
    fieldErrors: {},
    success: `Cliente registrado: ${result.value.fullName}.`,
    saved: toSaved(result.value),
  };
}

export async function updateCustomerAction(
  _prevState: CustomerFormState,
  formData: FormData,
): Promise<CustomerFormState> {
  const values = readValues(formData);
  const id = readText(formData, "id");
  if (!UUID_PATTERN.test(id)) return errorState(values, DEFAULT_USER_MESSAGES.VALIDATION);

  const user = await getCurrentUser();
  if (!user) return errorState(values, DEFAULT_USER_MESSAGES.UNAUTHORIZED);

  const checked = validateCustomerInput(values);
  if (!checked.ok) {
    return { values, error: null, fieldErrors: checked.fieldErrors, success: null, saved: null };
  }

  const result = await updateCustomer(id, checked.value);
  if (!result.ok) {
    return errorState(values, await rejectionMessage(result.error, user.id, "edit"));
  }

  revalidatePath("/clientes");
  return {
    values: {
      ...splitFullName(result.value.fullName),
      phone: result.value.phone,
      notes: result.value.notes ?? "",
    },
    error: null,
    fieldErrors: {},
    success: "Cambios guardados.",
    saved: toSaved(result.value),
  };
}
