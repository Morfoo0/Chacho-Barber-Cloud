import { invalid, valid, type ValidationResult } from "./types";

/** Número de dígitos de un teléfono nacional en México. */
export const PHONE_DIGITS = 10;

/** Lada internacional de México. */
const MEXICO_COUNTRY_CODE = "52";

/**
 * Valida un teléfono de México y lo normaliza a 10 dígitos.
 *
 * Acepta espacios, guiones, puntos y paréntesis, y el prefijo +52 o 52,
 * porque así suelen copiarse los números desde WhatsApp
 * (p. ej. "+52 1 33 1234 5678" o "(33) 1234-5678").
 * Siempre devuelve solo los 10 dígitos, para que la búsqueda por teléfono
 * no genere clientes duplicados por diferencias de formato.
 *
 * @example
 * validatePhone("3312345678");          // { ok: true, value: "3312345678" }
 * validatePhone("(33) 1234-5678");      // { ok: true, value: "3312345678" }
 * validatePhone("+52 33 1234 5678");    // { ok: true, value: "3312345678" }
 * validatePhone("+52 1 33 1234 5678");  // { ok: true, value: "3312345678" }
 * validatePhone("12345");               // { ok: false, message: "El teléfono debe tener 10 dígitos." }
 */
export function validatePhone(input: string | null | undefined): ValidationResult<string> {
  const raw = (input ?? "").trim();

  if (raw.length === 0) {
    return invalid("El teléfono es obligatorio.");
  }
  if (!/^[\d\s().+-]+$/.test(raw)) {
    return invalid("El teléfono solo puede contener números.");
  }

  let digits = raw.replace(/\D/g, "");

  // +52 1 XXXXXXXXXX (formato antiguo de celulares) o +52 XXXXXXXXXX
  if (digits.length === 13 && digits.startsWith(`${MEXICO_COUNTRY_CODE}1`)) {
    digits = digits.slice(3);
  } else if (digits.length === 12 && digits.startsWith(MEXICO_COUNTRY_CODE)) {
    digits = digits.slice(2);
  }

  if (digits.length !== PHONE_DIGITS) {
    return invalid(`El teléfono debe tener ${PHONE_DIGITS} dígitos.`);
  }
  return valid(digits);
}
