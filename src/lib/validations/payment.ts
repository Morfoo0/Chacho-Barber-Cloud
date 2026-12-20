import { isUuid } from "./appointment";

/**
 * Cobro de citas y turnos de caja (migración 0019). Todo en pesos enteros: la
 * base rechaza centavos en cobros, propinas, descuentos, fondo y conteo.
 * Estas validaciones solo dan mensajes claros; la base vuelve a revisar todo.
 */

export const PAYMENT_METHODS = ["cash", "card", "transfer"] as const;
export type PaymentMethod = (typeof PAYMENT_METHODS)[number];

export const PAYMENT_METHOD_LABELS: Readonly<Record<PaymentMethod, string>> = {
  cash: "Efectivo",
  card: "Tarjeta",
  transfer: "Transferencia",
};

export function isPaymentMethod(value: unknown): value is PaymentMethod {
  return typeof value === "string" && (PAYMENT_METHODS as readonly string[]).includes(value);
}

/** Con qué paga el cliente el cargo por tarjeta. */
export type CardFeeMethod = "card" | "cash";

export const SHIFT_TYPES = ["morning", "afternoon", "sunday"] as const;
export type ShiftType = (typeof SHIFT_TYPES)[number];

export const SHIFT_TYPE_LABELS: Readonly<Record<ShiftType, string>> = {
  morning: "Mañana",
  afternoon: "Tarde",
  sunday: "Domingo",
};

export function isShiftType(value: unknown): value is ShiftType {
  return typeof value === "string" && (SHIFT_TYPES as readonly string[]).includes(value);
}

export const DISCOUNT_REASON_MAX_LENGTH = 200;
export const CLOSING_NOTES_MAX_LENGTH = 300;
export const TERMINAL_VOUCHER_MAX_LENGTH = 40;
/** Tope de captura: evita errores de dedo de muchos dígitos. */
const MAX_PESOS = 999_999;

/**
 * Pesos enteros escritos por el usuario: acepta "$" y comas de miles
 * ("$1,250"). Vacío = `emptyValue` (nulo si es obligatorio). Nulo si no es válido.
 */
export function parseWholePesos(input: string, emptyValue: number | null = null): number | null {
  const text = input
    .trim()
    .replace(/^\$/, "")
    .replace(/,(?=\d{3}(\D|$))/g, "");
  if (text === "") return emptyValue;
  if (!/^\d+$/.test(text)) return null;
  const value = Number(text);
  return value <= MAX_PESOS ? value : null;
}

const PESOS_MESSAGE = "Escribe un monto en pesos enteros, sin centavos.";

/** Una forma de pago del cobro, lista para cobrar_cita. */
export interface PaymentPart {
  method: PaymentMethod;
  /** Pesos del servicio que cubre esta parte, ya con descuento. */
  amount: number;
  tip: number;
  /** Solo tarjeta. */
  cardFeeMethod: CardFeeMethod | null;
  /** Número de recibo de la terminal: obligatorio con tarjeta, nulo con otro método. */
  terminalVoucher: string | null;
}

export interface ChargeInput {
  appointmentId: string;
  payments: PaymentPart[];
}

export type ChargeField =
  "method1" | "amount1" | "tip1" | "voucher1" | "method2" | "tip2" | "voucher2";
export type ChargeFieldErrors = Partial<Record<ChargeField, string>>;

export interface ChargeRawInput {
  appointmentId: string;
  /** "mixed" = dos formas de pago. */
  mode: string;
  method1: string;
  /** Solo en pago mixto: lo que cubre la primera forma; la segunda, el resto. */
  amount1: string;
  tip1: string;
  cardFeeMethod1: string;
  voucher1: string;
  method2: string;
  tip2: string;
  cardFeeMethod2: string;
  voucher2: string;
}

/**
 * Valida la captura del cobro. `due` es lo que se debe del servicio: precio
 * menos el descuento autorizado.
 */
export function validateChargeInput(
  raw: ChargeRawInput,
  due: number,
): { ok: true; value: ChargeInput } | { ok: false; fieldErrors: ChargeFieldErrors } {
  const fieldErrors: ChargeFieldErrors = {};
  const mixed = raw.mode === "mixed";

  const part = (n: 1 | 2, amount: number | null): PaymentPart | null => {
    const method = n === 1 ? raw.method1 : raw.method2;
    const tip = parseWholePesos(n === 1 ? raw.tip1 : raw.tip2, 0);
    const voucher = (n === 1 ? raw.voucher1 : raw.voucher2).trim();
    const feeMethod = n === 1 ? raw.cardFeeMethod1 : raw.cardFeeMethod2;

    if (!isPaymentMethod(method)) {
      fieldErrors[`method${n}`] = "Elige la forma de pago.";
      return null;
    }
    if (tip === null) {
      fieldErrors[`tip${n}`] = PESOS_MESSAGE;
      return null;
    }
    const isCard = method === "card";
    // La base también lo exige (0019): sin recibo no se guarda un cobro con tarjeta.
    if (isCard && voucher === "") {
      fieldErrors[`voucher${n}`] = "Escribe el número de recibo de la terminal.";
      return null;
    }
    if (voucher.length > TERMINAL_VOUCHER_MAX_LENGTH) {
      fieldErrors[`voucher${n}`] =
        `El número de recibo admite hasta ${TERMINAL_VOUCHER_MAX_LENGTH} caracteres.`;
      return null;
    }
    if (amount === null) return null;
    return {
      method,
      amount,
      tip,
      cardFeeMethod: isCard ? (feeMethod === "cash" ? "cash" : "card") : null,
      terminalVoucher: isCard && voucher !== "" ? voucher : null,
    };
  };

  let amount1: number | null = due;
  if (mixed) {
    amount1 = parseWholePesos(raw.amount1);
    if (amount1 === null) {
      fieldErrors.amount1 = PESOS_MESSAGE;
    } else if (amount1 > due) {
      fieldErrors.amount1 = `No puede ser mayor que lo que se debe del servicio.`;
      amount1 = null;
    }
  }

  const first = part(1, amount1);
  const second = mixed ? part(2, amount1 === null ? null : due - amount1) : null;

  if (mixed && first && second) {
    if (first.method === second.method) {
      fieldErrors.method2 = "Un pago mixto usa dos formas de pago distintas.";
    }
    if (first.amount + first.tip === 0) {
      fieldErrors.amount1 = "Cada forma de pago debe cobrar algo.";
    }
    if (second.amount + second.tip === 0) {
      fieldErrors.amount1 = "La segunda forma de pago no cobraría nada: baja este monto.";
    }
  }

  if (!isUuid(raw.appointmentId) || Object.keys(fieldErrors).length > 0 || !first) {
    return { ok: false, fieldErrors };
  }
  if (mixed && !second) return { ok: false, fieldErrors };

  return {
    ok: true,
    value: { appointmentId: raw.appointmentId, payments: second ? [first, second] : [first] },
  };
}

/** Cargo por tarjeta de una parte (solo tarjeta). */
export function cardFeeFor(method: string, cardFee: number): number {
  return method === "card" ? cardFee : 0;
}

/** Total que paga el cliente en una parte: servicio + propina + cargo por tarjeta. */
export function partTotal(amount: number, tip: number, method: string, cardFee: number): number {
  return amount + tip + cardFeeFor(method, cardFee);
}

export interface DiscountInput {
  amount: number;
  reason: string;
}

export function validateDiscountInput(
  raw: { amount: string; reason: string },
  price: number,
):
  | { ok: true; value: DiscountInput }
  | { ok: false; fieldErrors: { amount?: string; reason?: string } } {
  const fieldErrors: { amount?: string; reason?: string } = {};
  const amount = parseWholePesos(raw.amount);
  const reason = raw.reason.trim();

  if (amount === null || amount <= 0) {
    fieldErrors.amount = "Escribe el descuento en pesos enteros, mayor que cero.";
  } else if (amount > price) {
    fieldErrors.amount = "El descuento no puede ser mayor que el precio.";
  }
  if (reason === "") {
    fieldErrors.reason = "Escribe el motivo del descuento.";
  } else if (reason.length > DISCOUNT_REASON_MAX_LENGTH) {
    fieldErrors.reason = `El motivo admite hasta ${DISCOUNT_REASON_MAX_LENGTH} caracteres.`;
  }

  if (amount === null || Object.keys(fieldErrors).length > 0) return { ok: false, fieldErrors };
  return { ok: true, value: { amount, reason } };
}

export function validateOpenShiftInput(raw: {
  shiftType: string;
  openingFloat: string;
}):
  | { ok: true; value: { shiftType: ShiftType; openingFloat: number } }
  | { ok: false; fieldErrors: { shiftType?: string; openingFloat?: string } } {
  const fieldErrors: { shiftType?: string; openingFloat?: string } = {};
  const openingFloat = parseWholePesos(raw.openingFloat);
  if (!isShiftType(raw.shiftType)) fieldErrors.shiftType = "Elige el turno.";
  if (openingFloat === null) fieldErrors.openingFloat = PESOS_MESSAGE;

  if (!isShiftType(raw.shiftType) || openingFloat === null) return { ok: false, fieldErrors };
  return { ok: true, value: { shiftType: raw.shiftType, openingFloat } };
}

export function validateCloseShiftInput(raw: {
  shiftId: string;
  countedCash: string;
  notes: string;
}):
  | { ok: true; value: { shiftId: string; countedCash: number; notes: string | null } }
  | { ok: false; fieldErrors: { countedCash?: string; notes?: string } } {
  const fieldErrors: { countedCash?: string; notes?: string } = {};
  const countedCash = parseWholePesos(raw.countedCash);
  const notes = raw.notes.trim();
  if (countedCash === null) fieldErrors.countedCash = PESOS_MESSAGE;
  if (notes.length > CLOSING_NOTES_MAX_LENGTH) {
    fieldErrors.notes = `La nota admite hasta ${CLOSING_NOTES_MAX_LENGTH} caracteres.`;
  }

  if (!isUuid(raw.shiftId) || countedCash === null || Object.keys(fieldErrors).length > 0) {
    return { ok: false, fieldErrors };
  }
  return { ok: true, value: { shiftId: raw.shiftId, countedCash, notes: notes || null } };
}
