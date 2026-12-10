/**
 * Resultado de una validación.
 * Si es válida, `value` contiene el valor normalizado listo para guardarse.
 * Si no, `message` contiene un mensaje en español para mostrar al usuario.
 */
export type ValidationResult<T> = { ok: true; value: T } | { ok: false; message: string };

export function valid<T>(value: T): ValidationResult<T> {
  return { ok: true, value };
}

export function invalid<T = never>(message: string): ValidationResult<T> {
  return { ok: false, message };
}
