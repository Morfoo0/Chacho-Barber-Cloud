import { validatePositiveAmount } from "./amount";
import { invalid, valid, type ValidationResult } from "./types";

/** Niveles de servicio, como los guarda `services.level` (migración 0014). */
export const SERVICE_LEVELS = ["large", "medium"] as const;

export type ServiceLevel = (typeof SERVICE_LEVELS)[number];

export const SERVICE_LEVEL_LABELS: Readonly<Record<ServiceLevel, string>> = {
  large: "Grande",
  medium: "Mediano",
};

export function isServiceLevel(value: unknown): value is ServiceLevel {
  return typeof value === "string" && (SERVICE_LEVELS as readonly string[]).includes(value);
}

/**
 * Valida un precio de servicio: positivo y en pesos enteros (la base lo exige
 * con CHECK price > 0 y price = trunc(price)). Reutiliza validatePositiveAmount
 * y devuelve el número de pesos.
 *
 * @example
 * validateServicePrice(170);       // { ok: true, value: 170 }
 * validateServicePrice("170.00");  // { ok: true, value: 170 }
 * validateServicePrice("170.50");  // { ok: false, message: "El precio debe ser en pesos enteros, sin centavos." }
 */
export function validateServicePrice(
  input: string | number | null | undefined,
): ValidationResult<number> {
  const amount = validatePositiveAmount(input, { label: "El precio" });
  if (!amount.ok) return invalid(amount.message);
  if (!amount.value.endsWith(".00")) {
    return invalid("El precio debe ser en pesos enteros, sin centavos.");
  }
  return valid(Number(amount.value.slice(0, -3)));
}
