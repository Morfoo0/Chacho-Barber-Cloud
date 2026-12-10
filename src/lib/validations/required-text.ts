import { invalid, valid, type ValidationResult } from "./types";

export interface RequiredTextOptions {
  /** Nombre del campo para el mensaje de error, p. ej. "El nombre". */
  label?: string;
  minLength?: number;
  maxLength?: number;
}

/**
 * Valida un texto obligatorio. Recorta espacios al inicio y al final
 * y colapsa espacios repetidos internos.
 */
export function validateRequiredText(
  input: string | null | undefined,
  { label = "Este campo", minLength = 1, maxLength }: RequiredTextOptions = {},
): ValidationResult<string> {
  const value = (input ?? "").trim().replace(/\s+/g, " ");

  if (value.length === 0) {
    return invalid(`${label} es obligatorio.`);
  }
  if (value.length < minLength) {
    return invalid(`${label} debe tener al menos ${minLength} caracteres.`);
  }
  if (maxLength !== undefined && value.length > maxLength) {
    return invalid(`${label} debe tener como máximo ${maxLength} caracteres.`);
  }
  return valid(value);
}
