import { invalid, valid, type ValidationResult } from "./types";

/** Hasta dos decimales, sin signo, sin separador de miles. */
const AMOUNT_PATTERN = /^\d+(\.\d{1,2})?$/;

export interface AmountOptions {
  /** Nombre del campo para el mensaje de error, p. ej. "El precio". */
  label?: string;
}

/**
 * Valida un monto positivo (mayor que 0) con hasta dos decimales.
 *
 * Devuelve el monto como texto normalizado a dos decimales (p. ej. "170.00"),
 * no como número: así no se pierde precisión por los flotantes de JavaScript
 * y el valor puede enviarse tal cual a una columna `numeric` de PostgreSQL.
 * Acepta "$" al inicio y comas como separador de miles ("$1,250.50").
 * La columna en PostgreSQL debe ser `numeric(12,2)`.
 *
 * @example
 * validatePositiveAmount("170");       // { ok: true, value: "170.00" }
 * validatePositiveAmount("$1,250.5");  // { ok: true, value: "1250.50" }
 * validatePositiveAmount("0");         // { ok: false, message: "El monto debe ser mayor que cero." }
 * validatePositiveAmount("1.234");     // { ok: false, message: "El monto debe ser un número con hasta dos decimales." }
 */
export function validatePositiveAmount(
  input: string | number | null | undefined,
  { label = "El monto" }: AmountOptions = {},
): ValidationResult<string> {
  if (input === null || input === undefined || input === "") {
    return invalid(`${label} es obligatorio.`);
  }

  const text = (typeof input === "number" ? String(input) : input)
    .trim()
    .replace(/^\$/, "")
    .replace(/,(?=\d{3}(\D|$))/g, "");

  if (!AMOUNT_PATTERN.test(text)) {
    return invalid(`${label} debe ser un número con hasta dos decimales.`);
  }

  const [integerPart = "0", decimalPart = ""] = text.split(".");
  const integer = integerPart.replace(/^0+(?=\d)/, "");
  const normalized = `${integer}.${decimalPart.padEnd(2, "0")}`;

  if (/^0+\.00$/.test(normalized)) {
    return invalid(`${label} debe ser mayor que cero.`);
  }
  return valid(normalized);
}
