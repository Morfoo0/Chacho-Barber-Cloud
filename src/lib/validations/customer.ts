import { PHONE_DIGITS, validatePhone } from "./phone";
import { validateRequiredText } from "./required-text";
import { invalid, valid, type ValidationResult } from "./types";

/** Límites de captura de la app (la base solo exige que el nombre no esté vacío). */
export const CUSTOMER_NAME_MAX_LENGTH = 120;
export const CUSTOMER_NOTES_MAX_LENGTH = 500;
export const CUSTOMER_SEARCH_MAX_LENGTH = 60;

/** Cliente normalizado, listo para guardarse en `customers`. */
export interface CustomerInput {
  fullName: string;
  /** Siempre 10 dígitos (sin +52), como lo exige el CHECK de la base. */
  phone: string;
  notes: string | null;
}

export type CustomerField = keyof CustomerInput;
export type CustomerFieldErrors = Partial<Record<CustomerField, string>>;

export type CustomerInputResult =
  { ok: true; value: CustomerInput } | { ok: false; fieldErrors: CustomerFieldErrors };

function validateNotes(input: string | null | undefined): ValidationResult<string | null> {
  const value = (input ?? "").trim();
  if (value.length === 0) return valid(null);
  if (value.length > CUSTOMER_NOTES_MAX_LENGTH) {
    return invalid(`Las notas deben tener como máximo ${CUSTOMER_NOTES_MAX_LENGTH} caracteres.`);
  }
  return valid(value);
}

/**
 * Valida y normaliza el alta o la edición de un cliente.
 * El teléfono acepta +52 y separadores, y se guarda como 10 dígitos.
 */
export function validateCustomerInput(input: {
  fullName?: string | null;
  phone?: string | null;
  notes?: string | null;
}): CustomerInputResult {
  const fullName = validateRequiredText(input.fullName, {
    label: "El nombre",
    maxLength: CUSTOMER_NAME_MAX_LENGTH,
  });
  const phone = validatePhone(input.phone);
  const notes = validateNotes(input.notes);

  if (fullName.ok && phone.ok && notes.ok) {
    return {
      ok: true,
      value: { fullName: fullName.value, phone: phone.value, notes: notes.value },
    };
  }
  return {
    ok: false,
    fieldErrors: {
      fullName: fullName.ok ? undefined : fullName.message,
      phone: phone.ok ? undefined : phone.message,
      notes: notes.ok ? undefined : notes.message,
    },
  };
}

/** Qué buscar en la lista de clientes. */
export type CustomerSearch =
  { kind: "all" } | { kind: "name"; term: string } | { kind: "phone"; digits: string };

/**
 * Interpreta el texto de búsqueda:
 *   * Solo dígitos (con espacios, guiones, paréntesis o +): búsqueda por
 *     PREFIJO del teléfono normalizado. Un teléfono completo con +52 se
 *     normaliza con validatePhone; un "+52" al inicio de un número incompleto
 *     se quita.
 *   * Si hay letras: búsqueda por nombre parcial, sin distinguir mayúsculas.
 *   * Vacío: todos (la lista tiene un límite).
 *
 * @example
 * parseCustomerSearch("55 1234");           // { kind: "phone", digits: "551234" }
 * parseCustomerSearch("+52 55 1234 5678");  // { kind: "phone", digits: "5512345678" }
 * parseCustomerSearch("ana");               // { kind: "name", term: "ana" }
 */
export function parseCustomerSearch(input: string | null | undefined): CustomerSearch {
  const text = (input ?? "").trim().replace(/\s+/g, " ").slice(0, CUSTOMER_SEARCH_MAX_LENGTH);
  if (text.length === 0) return { kind: "all" };

  if (/^[\d\s().+-]+$/.test(text)) {
    const fullPhone = validatePhone(text);
    if (fullPhone.ok) return { kind: "phone", digits: fullPhone.value };

    let digits = text.replace(/\D/g, "");
    if (text.startsWith("+52")) digits = digits.slice(2);
    if (digits.length === 0) return { kind: "all" };
    // Más de 10 dígitos que no forman un teléfono válido no coincidirán con
    // nadie: se busca tal cual y la lista sale vacía.
    return { kind: "phone", digits: digits.slice(0, PHONE_DIGITS + 1) };
  }

  return { kind: "name", term: text };
}
