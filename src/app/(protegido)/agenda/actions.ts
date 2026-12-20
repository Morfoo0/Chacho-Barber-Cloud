"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { AppointmentActionState } from "@/components/agenda/AppointmentActions";
import type { AppointmentFormState } from "@/components/agenda/AppointmentForm";
import type { ChargeFormState, DiscountFormState } from "@/components/cash/ChargeForm";
import type { CustomerSearchResult } from "@/components/agenda/CustomerPicker";
import { currentInstant, isLocalDate, toLocalDate } from "@/lib/utils/agenda-time";
import { DEFAULT_USER_MESSAGES, type Result } from "@/lib/utils/errors";
import {
  CUSTOMER_SEARCH_MAX_LENGTH,
  isUuid,
  parseCustomerSearch,
  validateAppointmentInput,
  validateCancellation,
  validateChargeInput,
  validateDiscountInput,
  type AppointmentInput,
  type AppointmentRules,
} from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { authorizeDiscount, chargeAppointment, getAppointmentDiscount } from "@/services/caja";
import {
  changeAppointmentStatus,
  createAppointment,
  getAppointmentPrice,
  updateAppointment,
  type AppointmentChange,
} from "@/services/citas";
import { searchCustomers } from "@/services/clientes";
import { listCancellationReasons } from "@/services/motivos";

/**
 * Server Actions de /agenda. Validan en el servidor; quién puede crear,
 * modificar o cancelar, y si hay traslape, lo decide la base (0013, 0015 y 0017).
 */

function readText(formData: FormData, name: string): string {
  const value = formData.get(name);
  return typeof value === "string" ? value : "";
}

/** Valida, guarda y, si sale bien, abre la cita en el día que le corresponde. */
async function saveAppointment(
  formData: FormData,
  rules: AppointmentRules,
  save: (input: AppointmentInput) => Promise<Result<string>>,
): Promise<AppointmentFormState> {
  if (!(await getCurrentUser())) {
    return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED, fieldErrors: {} };
  }

  const date = readText(formData, "date");
  const checked = validateAppointmentInput(
    {
      barberId: readText(formData, "barberId"),
      customerId: readText(formData, "customerId"),
      serviceIds: formData.getAll("serviceIds").filter((v): v is string => typeof v === "string"),
      date,
      time: readText(formData, "time"),
      notes: readText(formData, "notes"),
    },
    rules,
  );
  if (!checked.ok) return { error: null, fieldErrors: checked.fieldErrors };

  const result = await save(checked.value);
  if (!result.ok) return { error: result.error.userMessage, fieldErrors: {} };

  revalidatePath("/agenda");
  // Sin hora capturada: walk-in (hoy) o cita ya iniciada (su día va en "day").
  const day = readText(formData, "day");
  const target = rules.requireTime ? date : isLocalDate(day) ? day : toLocalDate(currentInstant());
  redirect(`/agenda?fecha=${target}&cita=${result.value}`);
}

export async function createAppointmentAction(
  _prevState: AppointmentFormState,
  formData: FormData,
): Promise<AppointmentFormState> {
  return saveAppointment(formData, { requireCustomer: true, requireTime: true }, (input) =>
    createAppointment(input, { isWalkIn: false }),
  );
}

export async function createWalkInAction(
  _prevState: AppointmentFormState,
  formData: FormData,
): Promise<AppointmentFormState> {
  return saveAppointment(formData, { requireCustomer: false, requireTime: false }, (input) =>
    createAppointment(input, { isWalkIn: true }),
  );
}

export async function updateAppointmentAction(
  _prevState: AppointmentFormState,
  formData: FormData,
): Promise<AppointmentFormState> {
  const id = readText(formData, "id");
  if (!isUuid(id)) return { error: DEFAULT_USER_MESSAGES.VALIDATION, fieldErrors: {} };

  // El formulario solo incluye la hora si la cita sigue programada. Que una cita
  // normal tenga cliente lo exige la base; en un walk-in es opcional.
  return saveAppointment(
    formData,
    { requireCustomer: false, requireTime: formData.has("time") },
    (input) => updateAppointment(id, input),
  );
}

export async function changeStatusAction(
  _prevState: AppointmentActionState,
  formData: FormData,
): Promise<AppointmentActionState> {
  const id = readText(formData, "id");
  const status = readText(formData, "status");
  const fail = (error: string): AppointmentActionState => ({ error, fieldErrors: {} });

  if (!(await getCurrentUser())) return fail(DEFAULT_USER_MESSAGES.UNAUTHORIZED);
  if (!isUuid(id)) return fail(DEFAULT_USER_MESSAGES.VALIDATION);

  let change: AppointmentChange;
  if (status === "cancelled") {
    const reasons = await listCancellationReasons();
    if (!reasons.ok) return fail(reasons.error.userMessage);
    const checked = validateCancellation(
      { reasonId: readText(formData, "reasonId"), note: readText(formData, "note") },
      reasons.value.filter((reason) => reason.isActive),
    );
    if (!checked.ok) return { error: null, fieldErrors: checked.fieldErrors };
    change = { status, ...checked.value };
  } else if (status === "in_progress" || status === "completed") {
    change = { status };
  } else {
    return fail(DEFAULT_USER_MESSAGES.VALIDATION);
  }

  const result = await changeAppointmentStatus(id, change);
  if (!result.ok) return fail(result.error.userMessage);

  revalidatePath("/agenda");
  return { error: null, fieldErrors: {} };
}

/**
 * Cobra una cita terminada (una forma de pago, o dos si es mixto). Lo que se
 * debe se recalcula aquí con el descuento guardado, y la base vuelve a revisar
 * todo: precio, descuento, cargo por tarjeta, comisión y quién cobra (0019).
 */
export async function chargeAppointmentAction(
  _prevState: ChargeFormState,
  formData: FormData,
): Promise<ChargeFormState> {
  if (!(await getCurrentUser())) {
    return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED, fieldErrors: {} };
  }
  const id = readText(formData, "id");
  if (!isUuid(id)) return { error: DEFAULT_USER_MESSAGES.VALIDATION, fieldErrors: {} };

  const [price, discount] = await Promise.all([
    getAppointmentPrice(id),
    getAppointmentDiscount(id),
  ]);
  if (!price.ok) return { error: price.error.userMessage, fieldErrors: {} };
  if (!discount.ok) return { error: discount.error.userMessage, fieldErrors: {} };

  const checked = validateChargeInput(
    {
      appointmentId: id,
      mode: readText(formData, "mode"),
      method1: readText(formData, "method1"),
      amount1: readText(formData, "amount1"),
      tip1: readText(formData, "tip1"),
      cardFeeMethod1: readText(formData, "cardFeeMethod1"),
      voucher1: readText(formData, "voucher1"),
      method2: readText(formData, "method2"),
      tip2: readText(formData, "tip2"),
      cardFeeMethod2: readText(formData, "cardFeeMethod2"),
      voucher2: readText(formData, "voucher2"),
    },
    price.value - (discount.value?.amount ?? 0),
  );
  if (!checked.ok) return { error: null, fieldErrors: checked.fieldErrors };

  const result = await chargeAppointment(checked.value);
  if (!result.ok) return { error: result.error.userMessage, fieldErrors: {} };

  revalidatePath("/agenda");
  revalidatePath("/caja");
  return { error: null, fieldErrors: {} };
}

/** Registra el descuento de una cita. La base solo lo acepta del administrador (0019). */
export async function authorizeDiscountAction(
  _prevState: DiscountFormState,
  formData: FormData,
): Promise<DiscountFormState> {
  if (!(await getCurrentUser())) {
    return { error: DEFAULT_USER_MESSAGES.UNAUTHORIZED, fieldErrors: {} };
  }
  const id = readText(formData, "id");
  if (!isUuid(id)) return { error: DEFAULT_USER_MESSAGES.VALIDATION, fieldErrors: {} };

  const price = await getAppointmentPrice(id);
  if (!price.ok) return { error: price.error.userMessage, fieldErrors: {} };

  const checked = validateDiscountInput(
    { amount: readText(formData, "amount"), reason: readText(formData, "reason") },
    price.value,
  );
  if (!checked.ok) return { error: null, fieldErrors: checked.fieldErrors };

  const result = await authorizeDiscount(id, checked.value);
  if (!result.ok) return { error: result.error.userMessage, fieldErrors: {} };

  revalidatePath("/agenda");
  return { error: null, fieldErrors: {} };
}

/** Busca clientes ya registrados para elegir uno en la cita. */
export async function searchCustomersAction(query: string): Promise<CustomerSearchResult> {
  if (!(await getCurrentUser())) {
    return { customers: [], error: DEFAULT_USER_MESSAGES.UNAUTHORIZED };
  }
  // El argumento llega del navegador: el tipo no está garantizado.
  const text = typeof query === "string" ? query.slice(0, CUSTOMER_SEARCH_MAX_LENGTH) : "";
  const search = parseCustomerSearch(text);
  if (search.kind === "all") return { customers: [], error: null };

  const result = await searchCustomers(search);
  if (!result.ok) return { customers: [], error: result.error.userMessage };
  return {
    customers: result.value.map(({ id, fullName, phone }) => ({ id, fullName, phone })),
    error: null,
  };
}
