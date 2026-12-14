import { validatePositiveAmount } from "./amount";
import { isUuid } from "./appointment";
import { validateRequiredText } from "./required-text";
import { invalid, valid, type ValidationResult } from "./types";

/**
 * Niveles de corte, como los guarda `services.level` (0014). Opcional desde 0017:
 * no aplica a servicios que no son cortes.
 */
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

/** Límites de captura de la app (la base solo exige nombre no vacío y duración positiva). */
export const CATALOG_NAME_MAX_LENGTH = 60;
export const SERVICE_DURATION_MAX_MINUTES = 480;
export const SECTION_ORDER_MAX = 999;

function validateInteger(
  input: string,
  { label, min, max }: { label: string; min: number; max: number },
): ValidationResult<number> {
  const text = input.trim();
  const value = Number(text);
  return /^\d{1,4}$/.test(text) && value >= min && value <= max
    ? valid(value)
    : invalid(`${label} debe ser un número entero entre ${min} y ${max}.`);
}

/** Sección del catálogo, lista para guardarse en `service_sections`. */
export interface SectionInput {
  name: string;
  sortOrder: number;
}

export type SectionFieldErrors = Partial<Record<keyof SectionInput, string>>;

export function validateSectionInput(input: {
  name: string;
  sortOrder: string;
}): { ok: true; value: SectionInput } | { ok: false; fieldErrors: SectionFieldErrors } {
  const name = validateRequiredText(input.name, {
    label: "El nombre",
    maxLength: CATALOG_NAME_MAX_LENGTH,
  });
  const sortOrder = validateInteger(input.sortOrder, {
    label: "El orden",
    min: 0,
    max: SECTION_ORDER_MAX,
  });
  if (name.ok && sortOrder.ok) {
    return { ok: true, value: { name: name.value, sortOrder: sortOrder.value } };
  }
  return {
    ok: false,
    fieldErrors: {
      name: name.ok ? undefined : name.message,
      sortOrder: sortOrder.ok ? undefined : sortOrder.message,
    },
  };
}

/** Código del motivo que exige una nota, como lo guarda `cancellation_reasons.code` (0017). */
export const CANCELLATION_REASON_OTHER = "otro";

/** Motivo de cancelación, listo para guardarse en `cancellation_reasons`. */
export interface CancellationReasonInput extends SectionInput {
  /** Solo se usa al crear: no cambia aunque se edite el nombre. */
  code: string;
}

/**
 * Mismos campos que una sección. El código se deriva del nombre, sin acentos.
 *
 * @example
 * "El cliente enfermó" → code "el_cliente_enfermo"
 */
export function validateCancellationReasonInput(input: {
  name: string;
  sortOrder: string;
}): { ok: true; value: CancellationReasonInput } | { ok: false; fieldErrors: SectionFieldErrors } {
  const checked = validateSectionInput(input);
  if (!checked.ok) return checked;
  const code = checked.value.name
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "_")
    .replace(/^_+|_+$/g, "");
  return code
    ? { ok: true, value: { ...checked.value, code } }
    : { ok: false, fieldErrors: { name: "El nombre debe tener letras o números." } };
}

/** Servicio listo para guardarse en `services`. */
export interface ServiceInput {
  name: string;
  sectionId: string;
  /** Nulo si no aplica. */
  level: ServiceLevel | null;
  /** Pesos enteros. */
  price: number;
  durationMinutes: number;
}

export type ServiceFieldErrors = Partial<Record<keyof ServiceInput, string>>;

export function validateServiceInput(
  input: Record<keyof ServiceInput, string>,
): { ok: true; value: ServiceInput } | { ok: false; fieldErrors: ServiceFieldErrors } {
  const name = validateRequiredText(input.name, {
    label: "El nombre",
    maxLength: CATALOG_NAME_MAX_LENGTH,
  });
  const price = validateServicePrice(input.price);
  const duration = validateInteger(input.durationMinutes, {
    label: "La duración",
    min: 1,
    max: SERVICE_DURATION_MAX_MINUTES,
  });
  const level = input.level === "" ? null : input.level;
  const levelOk = level === null || isServiceLevel(level);
  const sectionOk = isUuid(input.sectionId);

  if (name.ok && price.ok && duration.ok && levelOk && sectionOk) {
    return {
      ok: true,
      value: {
        name: name.value,
        sectionId: input.sectionId,
        level,
        price: price.value,
        durationMinutes: duration.value,
      },
    };
  }
  return {
    ok: false,
    fieldErrors: {
      name: name.ok ? undefined : name.message,
      sectionId: sectionOk ? undefined : "Elige una sección.",
      level: levelOk ? undefined : "Elige un nivel de la lista.",
      price: price.ok ? undefined : price.message,
      durationMinutes: duration.ok ? undefined : duration.message,
    },
  };
}
