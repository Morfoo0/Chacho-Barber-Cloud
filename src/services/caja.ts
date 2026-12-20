import "server-only";
import { createClient } from "@/lib/supabase/server";
import { toAppError, type AppError, type AppErrorCode, type Result } from "@/lib/utils/errors";
import {
  isPaymentMethod,
  isShiftType,
  type ChargeInput,
  type DiscountInput,
  type PaymentMethod,
  type ShiftType,
} from "@/lib/validations";

/**
 * Cobro de citas y turnos de caja (migración 0019). Con la clave publicable y
 * la sesión del usuario; la base decide quién puede qué:
 *   * cobrar_cita: cajeros o administrador, en el turno abierto de la tienda
 *     (hay uno solo); solo citas terminadas; tarjeta con número de recibo.
 *   * autorizar_descuento: solo el administrador con su sesión.
 *   * abrir_turno: un cajero abre el turno de la tienda. cerrar_turno: cualquier
 *     cajero o el administrador. Un turno cerrado no se modifica.
 *   * resumen_turno: totales por forma de pago y efectivo esperado.
 * Nada aquí borra cobros ni turnos: la base tampoco lo permite.
 */

/** Reglas de la base que se distinguen por su `hint` (0019). */
const HINT_MESSAGES: Readonly<Record<string, string>> = {
  cita_no_terminada: "Solo se cobra una cita terminada.",
  cita_cancelada: "Una cita cancelada no se cobra.",
  cita_cobrada: "Esta cita ya está cobrada.",
  cita_no_cobrable: "La cita ya está cobrada o cancelada.",
  sin_turno: "No hay un turno de caja abierto para registrar el cobro.",
  suma_distinta: "Las formas de pago no suman lo que se debe del servicio.",
  pagos_invalidos: "Revisa las formas de pago: en un pago mixto deben ser distintas.",
  monto_invalido: "Los montos van en pesos enteros, sin centavos.",
  precio_invalido: "La cita no tiene un precio válido. Revisa sus servicios.",
  descuento_mayor: "El descuento autorizado es mayor que el precio actual de la cita.",
  descuento_existente: "Esta cita ya tiene un descuento autorizado.",
  motivo_descuento: "Escribe el motivo del descuento (hasta 200 caracteres).",
  turno_cerrado: "Ese turno ya está cerrado y no se modifica.",
  diferencia_sin_nota: "Hay diferencia entre lo contado y lo esperado: escribe el motivo.",
  nota_larga: "La nota de cierre admite hasta 300 caracteres.",
  dia_cerrado: "El día de operación ya está cerrado.",
  recibo_requerido: "El cobro con tarjeta necesita el número de recibo de la terminal.",
  recibo_largo: "El número de recibo admite hasta 40 caracteres.",
};

function failure<T>(
  context: string,
  error: unknown,
  messages: Partial<Record<AppErrorCode, string>> = {},
): Result<T> {
  const appError: AppError = toAppError(error);
  console.error(`[caja] ${context}: ${appError.technicalMessage}`);
  const hint =
    typeof error === "object" && error !== null && "hint" in error
      ? (error as { hint: unknown }).hint
      : null;
  const userMessage =
    (typeof hint === "string" ? HINT_MESSAGES[hint] : undefined) ?? messages[appError.code];
  return { ok: false, error: userMessage ? { ...appError, userMessage } : appError };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function num(value: unknown): number {
  const n = Number(value);
  return Number.isFinite(n) ? n : 0;
}

function numOrNull(value: unknown): number | null {
  if (value === null || value === undefined) return null;
  const n = Number(value);
  return Number.isFinite(n) ? n : null;
}

/** Cargo por tarjeta vigente (cash_settings.card_fee). */
export async function getCardFee(): Promise<Result<number>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("cash_settings")
      .select("card_fee")
      .eq("id", true)
      .maybeSingle();
    if (error) return failure("No se pudo leer el cargo por tarjeta", error);
    if (!isRecord(data)) return failure("Sin configuración de caja", "cash_settings vacía");
    return { ok: true, value: num(data.card_fee) };
  } catch (error) {
    return failure("Error inesperado al leer el cargo por tarjeta", error);
  }
}

export interface AppointmentDiscount {
  amount: number;
  reason: string;
}

/** Descuento autorizado de una cita, si tiene. */
export async function getAppointmentDiscount(
  appointmentId: string,
): Promise<Result<AppointmentDiscount | null>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("appointment_discounts")
      .select("amount, reason")
      .eq("appointment_id", appointmentId)
      .maybeSingle();
    if (error) return failure("No se pudo leer el descuento", error);
    if (!isRecord(data)) return { ok: true, value: null };
    return {
      ok: true,
      value: {
        amount: num(data.amount),
        reason: typeof data.reason === "string" ? data.reason : "",
      },
    };
  } catch (error) {
    return failure("Error inesperado al leer el descuento", error);
  }
}

/** Cobra una cita terminada con una o dos formas de pago. */
export async function chargeAppointment(input: ChargeInput): Promise<Result<string[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.rpc("cobrar_cita", {
      p_appointment_id: input.appointmentId,
      p_payments: input.payments.map((p) => ({
        method: p.method,
        amount: p.amount,
        tip: p.tip,
        ...(p.method === "card"
          ? {
              card_fee_method: p.cardFeeMethod ?? "card",
              terminal_voucher: p.terminalVoucher,
            }
          : {}),
      })),
    });
    if (error) {
      return failure("No se pudo cobrar la cita", error, {
        FORBIDDEN: "Solo los cajeros y el administrador cobran.",
        NOT_FOUND: "La cita ya no existe.",
      });
    }
    const ids = Array.isArray(data)
      ? data.filter((id): id is string => typeof id === "string")
      : [];
    return { ok: true, value: ids };
  } catch (error) {
    return failure("Error inesperado al cobrar la cita", error);
  }
}

/** Registra el descuento de una cita. Solo el administrador. */
export async function authorizeDiscount(
  appointmentId: string,
  input: DiscountInput,
): Promise<Result<string>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.rpc("autorizar_descuento", {
      p_appointment_id: appointmentId,
      p_amount: input.amount,
      p_reason: input.reason,
    });
    if (error) {
      return failure("No se pudo registrar el descuento", error, {
        FORBIDDEN: "Solo el administrador autoriza descuentos.",
        NOT_FOUND: "La cita ya no existe.",
      });
    }
    return { ok: true, value: typeof data === "string" ? data : appointmentId };
  } catch (error) {
    return failure("Error inesperado al registrar el descuento", error);
  }
}

/** Abre el turno del cajero de la sesión. */
export async function openShift(
  shiftType: ShiftType,
  openingFloat: number,
): Promise<Result<string>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.rpc("abrir_turno", {
      p_shift_type: shiftType,
      p_opening_float: openingFloat,
    });
    if (error) {
      return failure("No se pudo abrir el turno", error, {
        FORBIDDEN: "Solo un cajero abre turno.",
        CONFLICT:
          "No se pudo abrir: ya hay un turno abierto en la tienda o ese turno de hoy ya se registró.",
      });
    }
    return { ok: true, value: typeof data === "string" ? data : "" };
  } catch (error) {
    return failure("Error inesperado al abrir el turno", error);
  }
}

export interface ShiftClosing {
  expectedCash: number;
  countedCash: number;
  difference: number;
}

/** Cierra un turno con el efectivo contado. */
export async function closeShift(
  shiftId: string,
  countedCash: number,
  notes: string | null,
): Promise<Result<ShiftClosing>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.rpc("cerrar_turno", {
      p_cash_shift_id: shiftId,
      p_counted_cash: countedCash,
      p_notes: notes,
    });
    if (error) {
      return failure("No se pudo cerrar el turno", error, {
        FORBIDDEN: "Solo un cajero o el administrador cierran el turno.",
        NOT_FOUND: "El turno ya no existe.",
      });
    }
    const row: unknown = Array.isArray(data) ? data[0] : data;
    if (!isRecord(row)) return failure("Respuesta inesperada al cerrar el turno", "sin fila");
    return {
      ok: true,
      value: {
        expectedCash: num(row.expected_cash),
        countedCash: num(row.counted_cash),
        difference: num(row.cash_difference),
      },
    };
  } catch (error) {
    return failure("Error inesperado al cerrar el turno", error);
  }
}

export interface ShiftSummary {
  id: string;
  cashierId: string;
  cashierName: string;
  shiftType: ShiftType | null;
  status: "open" | "closed";
  openedAt: string;
  closedAt: string | null;
  openingFloat: number;
  paymentsCount: number;
  totals: Record<PaymentMethod, number>;
  tipsTotal: number;
  cardFeesTotal: number;
  cardFeesCash: number;
  discountsTotal: number;
  expectedCash: number;
  countedCash: number | null;
  difference: number | null;
  closingNotes: string | null;
}

function toSummary(row: unknown): ShiftSummary | null {
  if (
    !isRecord(row) ||
    typeof row.cash_shift_id !== "string" ||
    typeof row.cashier_id !== "string" ||
    typeof row.opened_at !== "string" ||
    (row.status !== "open" && row.status !== "closed")
  ) {
    console.error("[caja] Resumen con formato inesperado.");
    return null;
  }
  return {
    id: row.cash_shift_id,
    cashierId: row.cashier_id,
    cashierName: typeof row.cashier_name === "string" ? row.cashier_name : "Cajero",
    shiftType: isShiftType(row.shift_type) ? row.shift_type : null,
    status: row.status,
    openedAt: row.opened_at,
    closedAt: typeof row.closed_at === "string" ? row.closed_at : null,
    openingFloat: num(row.opening_float),
    paymentsCount: num(row.payments_count),
    totals: {
      cash: num(row.cash_total),
      card: num(row.card_total),
      transfer: num(row.transfer_total),
    },
    tipsTotal: num(row.tips_total),
    cardFeesTotal: num(row.card_fees_total),
    cardFeesCash: num(row.card_fees_cash),
    discountsTotal: num(row.discounts_total),
    expectedCash: num(row.expected_cash),
    countedCash: numOrNull(row.counted_cash),
    difference: numOrNull(row.cash_difference),
    closingNotes: typeof row.closing_notes === "string" ? row.closing_notes : null,
  };
}

/** Resumen de un turno: totales por forma de pago, esperado y cierre. */
export async function getShiftSummary(shiftId: string): Promise<Result<ShiftSummary>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.rpc("resumen_turno", { p_cash_shift_id: shiftId });
    if (error) {
      return failure("No se pudo leer el resumen del turno", error, {
        FORBIDDEN: "Solo los cajeros y el administrador ven el resumen del turno.",
        NOT_FOUND: "El turno ya no existe.",
      });
    }
    const summary = toSummary(Array.isArray(data) ? data[0] : data);
    if (!summary) return failure("Resumen vacío", "sin fila");
    return { ok: true, value: summary };
  } catch (error) {
    return failure("Error inesperado al leer el resumen del turno", error);
  }
}

/**
 * Turnos recientes que la persona puede revisar, del más nuevo al más viejo.
 * Lo decide RLS de cash_shifts (0013 y 0019): el cajero ve el turno abierto de
 * la tienda y los suyos; el administrador, todos.
 */
export async function listRecentShiftIds(limit: number): Promise<Result<string[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("cash_shifts")
      .select("id")
      .order("opened_at", { ascending: false })
      .limit(limit);
    if (error) return failure("No se pudieron leer los turnos", error);
    const rows: unknown[] = Array.isArray(data) ? data : [];
    return {
      ok: true,
      value: rows
        .map((row) => (isRecord(row) && typeof row.id === "string" ? row.id : null))
        .filter((id): id is string => id !== null),
    };
  } catch (error) {
    return failure("Error inesperado al leer los turnos", error);
  }
}

export interface ShiftPayment {
  id: string;
  chargedAt: string;
  method: PaymentMethod;
  serviceAmount: number;
  discountAmount: number;
  tipAmount: number;
  cardFee: number;
  cardFeeInCash: boolean;
  totalAmount: number;
  /** Número de recibo de la terminal (cobros con tarjeta). */
  terminalVoucher: string | null;
}

/** Cobros de un turno, en orden. Solo lectura. */
export async function listShiftPayments(shiftId: string): Promise<Result<ShiftPayment[]>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("appointment_payments")
      .select(
        "id, charged_at, method, service_amount, discount_amount, tip_amount, card_fee, card_fee_method, total_amount, terminal_voucher",
      )
      .eq("cash_shift_id", shiftId)
      .order("charged_at", { ascending: true });
    if (error) return failure("No se pudieron leer los cobros del turno", error);
    const rows: unknown[] = Array.isArray(data) ? data : [];
    const payments: ShiftPayment[] = [];
    for (const row of rows) {
      if (
        !isRecord(row) ||
        typeof row.id !== "string" ||
        typeof row.charged_at !== "string" ||
        !isPaymentMethod(row.method)
      ) {
        continue;
      }
      payments.push({
        id: row.id,
        chargedAt: row.charged_at,
        method: row.method,
        serviceAmount: num(row.service_amount),
        discountAmount: num(row.discount_amount),
        tipAmount: num(row.tip_amount),
        cardFee: num(row.card_fee),
        cardFeeInCash: row.card_fee_method === "cash",
        totalAmount: num(row.total_amount),
        terminalVoucher: typeof row.terminal_voucher === "string" ? row.terminal_voucher : null,
      });
    }
    return { ok: true, value: payments };
  } catch (error) {
    return failure("Error inesperado al leer los cobros del turno", error);
  }
}
