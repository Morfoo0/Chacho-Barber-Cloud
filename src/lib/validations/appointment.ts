import { isLocalDate, isLocalTime, localToInstant } from "@/lib/utils/agenda-time";
import { validateRequiredText } from "./required-text";
import type { ValidationResult } from "./types";

/** Estados de una cita, como los guarda `appointments.status` (migración 0015). */
export const APPOINTMENT_STATUSES = [
  "scheduled",
  "in_progress",
  "completed",
  "paid",
  "cancelled",
] as const;

export type AppointmentStatus = (typeof APPOINTMENT_STATUSES)[number];

export const APPOINTMENT_STATUS_LABELS: Readonly<Record<AppointmentStatus, string>> = {
  scheduled: "Programada",
  in_progress: "En curso",
  completed: "Terminada",
  paid: "Cobrada",
  cancelled: "Cancelada",
};

export function isAppointmentStatus(value: unknown): value is AppointmentStatus {
  return typeof value === "string" && (APPOINTMENT_STATUSES as readonly string[]).includes(value);
}

export const APPOINTMENT_NOTES_MAX_LENGTH = 500;
export const CANCELLATION_REASON_MAX_LENGTH = 200;

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isUuid(value: string): boolean {
  return UUID_PATTERN.test(value);
}

/** Datos de una cita listos para enviarse a la base. */
export interface AppointmentInput {
  barberId: string;
  /** Nulo solo en walk-ins. */
  customerId: string | null;
  serviceIds: string[];
  /** Inicio reservado (ISO). Nulo: la pone la base (walk-in) o no cambia. */
  scheduledAt: string | null;
  notes: string | null;
}

export type AppointmentField = "barberId" | "customerId" | "serviceIds" | "date" | "time" | "notes";
export type AppointmentFieldErrors = Partial<Record<AppointmentField, string>>;

export type AppointmentInputResult =
  { ok: true; value: AppointmentInput } | { ok: false; fieldErrors: AppointmentFieldErrors };

export interface AppointmentRules {
  /** Falso en un walk-in, que puede no tener cliente. */
  requireCustomer: boolean;
  /** Falso en un walk-in y al editar una cita que ya empezó. */
  requireTime: boolean;
}

/**
 * Valida la captura de una cita. No revisa el horario normal (se puede agendar
 * fuera de él) ni los traslapes: eso lo decide la base al guardar.
 */
export function validateAppointmentInput(
  input: {
    barberId: string;
    customerId: string;
    serviceIds: ReadonlyArray<string>;
    date: string;
    time: string;
    notes: string;
  },
  { requireCustomer, requireTime }: AppointmentRules,
): AppointmentInputResult {
  const fieldErrors: AppointmentFieldErrors = {};
  const serviceIds = [...new Set(input.serviceIds)];
  const notes = input.notes.trim();

  if (!isUuid(input.barberId)) fieldErrors.barberId = "Elige un barbero.";
  if (input.customerId === "" ? requireCustomer : !isUuid(input.customerId)) {
    fieldErrors.customerId = "Busca y elige un cliente registrado.";
  }
  if (serviceIds.length === 0 || !serviceIds.every(isUuid)) {
    fieldErrors.serviceIds = "Elige al menos un servicio.";
  }
  if (requireTime) {
    if (!isLocalDate(input.date)) fieldErrors.date = "Indica una fecha válida.";
    if (!isLocalTime(input.time)) fieldErrors.time = "Indica una hora válida.";
  }
  if (notes.length > APPOINTMENT_NOTES_MAX_LENGTH) {
    fieldErrors.notes = `Las notas deben tener como máximo ${APPOINTMENT_NOTES_MAX_LENGTH} caracteres.`;
  }

  if (Object.keys(fieldErrors).length > 0) return { ok: false, fieldErrors };
  return {
    ok: true,
    value: {
      barberId: input.barberId,
      customerId: input.customerId || null,
      serviceIds,
      scheduledAt: requireTime ? localToInstant(input.date, input.time).toISOString() : null,
      notes: notes || null,
    },
  };
}

/** El motivo de cancelación es obligatorio para todos (migración 0015). */
export function validateCancellationReason(input: string): ValidationResult<string> {
  return validateRequiredText(input, {
    label: "El motivo de cancelación",
    maxLength: CANCELLATION_REASON_MAX_LENGTH,
  });
}
