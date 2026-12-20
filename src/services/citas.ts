import "server-only";
import { createClient } from "@/lib/supabase/server";
import { localDayRange } from "@/lib/utils/agenda-time";
import {
  createAppError,
  toAppError,
  type AppErrorCode,
  type AppError,
  type Result,
} from "@/lib/utils/errors";
import {
  isAppointmentStatus,
  type AppointmentInput,
  type CancellationInput,
} from "@/lib/validations";
import type { Appointment, AppointmentServiceItem } from "@/types/agenda";

/**
 * Citas (tablas `appointments` y `appointment_services`). Usa la clave
 * publicable y la sesión del usuario: la base decide qué ve y qué puede hacer
 * cada quien (migraciones 0013 y 0015).
 *   * Crear y modificar: funciones create_appointment y update_appointment, que
 *     guardan la cita y sus servicios todo o nada.
 *   * Iniciar, terminar y cancelar: UPDATE de `status` (y, al cancelar, motivo y
 *     nota). La hora real, quién canceló y cuándo los pone la base.
 */

// Las relaciones se nombran por su llave foránea para que no sean ambiguas.
const APPOINTMENT_COLUMNS = `
  id, barber_id, customer_id, scheduled_at, ends_at, started_at, finished_at, status,
  is_walk_in, is_outside_hours, notes, created_by, updated_at, cancelled_at,
  cancellation_note,
  reason:cancellation_reasons!appointments_cancellation_reason_id_fkey(name),
  customer:customers!appointments_customer_id_fkey(full_name, phone),
  items:appointment_services!appointment_services_appointment_id_fkey(
    service_id, quoted_price,
    service:services!appointment_services_service_id_fkey(name)
  )
`;

const OVERLAP_MESSAGE =
  "El barbero ya tiene otra cita en ese horario. Elige otra hora u otro barbero.";

const SAVE_MESSAGES: Partial<Record<AppErrorCode, string>> = {
  CONFLICT: OVERLAP_MESSAGE,
  FORBIDDEN: "No tienes permiso para guardar esta cita.",
  VALIDATION: "No se pudo guardar: revisa el barbero, el cliente, los servicios y la hora.",
  NOT_FOUND: "La cita ya no existe o no tienes acceso a ella.",
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function text(value: unknown): string | null {
  return typeof value === "string" ? value : null;
}

function toServiceItem(row: unknown): AppointmentServiceItem | null {
  if (!isRecord(row) || typeof row.service_id !== "string") return null;
  const price = Number(row.quoted_price);
  if (!Number.isFinite(price)) return null;
  const name = isRecord(row.service) ? text(row.service.name) : null;
  return { serviceId: row.service_id, name: name ?? "Servicio", quotedPrice: price };
}

function toAppointment(row: unknown): Appointment | null {
  if (
    !isRecord(row) ||
    typeof row.id !== "string" ||
    typeof row.barber_id !== "string" ||
    typeof row.scheduled_at !== "string" ||
    typeof row.ends_at !== "string" ||
    typeof row.created_by !== "string" ||
    typeof row.updated_at !== "string" ||
    !isAppointmentStatus(row.status)
  ) {
    console.error("[citas] Fila con formato inesperado.");
    return null;
  }
  const customer = isRecord(row.customer) ? row.customer : null;
  const items: unknown[] = Array.isArray(row.items) ? row.items : [];
  return {
    id: row.id,
    barberId: row.barber_id,
    customerId: text(row.customer_id),
    customerName: text(customer?.full_name),
    customerPhone: text(customer?.phone)?.trim() ?? null,
    scheduledAt: row.scheduled_at,
    endsAt: row.ends_at,
    startedAt: text(row.started_at),
    finishedAt: text(row.finished_at),
    status: row.status,
    isWalkIn: row.is_walk_in === true,
    isOutsideHours: row.is_outside_hours === true,
    notes: text(row.notes),
    createdBy: row.created_by,
    updatedAt: row.updated_at,
    cancelledAt: text(row.cancelled_at),
    cancellationReason: isRecord(row.reason) ? text(row.reason.name) : null,
    cancellationNote: text(row.cancellation_note),
    services: items.map(toServiceItem).filter((s): s is AppointmentServiceItem => s !== null),
  };
}

function failure<T>(
  context: string,
  error: unknown,
  messages: Partial<Record<AppErrorCode, string>> = {},
): Result<T> {
  const appError: AppError = toAppError(error);
  console.error(`[citas] ${context}: ${appError.technicalMessage}`);
  const userMessage = messages[appError.code];
  return { ok: false, error: userMessage ? { ...appError, userMessage } : appError };
}

/** Citas de un día local ("AAAA-MM-DD"), según la hora reservada. */
export async function listAppointments(date: string): Promise<Result<Appointment[]>> {
  try {
    const supabase = await createClient();
    const { start, end } = localDayRange(date);
    const { data, error } = await supabase
      .from("appointments")
      .select(APPOINTMENT_COLUMNS)
      .gte("scheduled_at", start.toISOString())
      .lt("scheduled_at", end.toISOString())
      .order("scheduled_at", { ascending: true });

    if (error) return failure("No se pudo leer la agenda", error);
    const rows: unknown[] = Array.isArray(data) ? data : [];
    return { ok: true, value: rows.map(toAppointment).filter((a): a is Appointment => a !== null) };
  } catch (error) {
    return failure("Error inesperado al leer la agenda", error);
  }
}

/**
 * Quién canceló cada cita, por id de cita. La base decide qué responder (0017):
 * el nombre a administrador, encargado y cajero en turno; al barbero, su nombre si
 * fue él u "Otra persona" si no.
 */
export async function listCancellerNames(
  appointmentIds: ReadonlyArray<string>,
): Promise<Result<Map<string, string>>> {
  if (appointmentIds.length === 0) return { ok: true, value: new Map() };
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.rpc("list_appointment_cancellers", {
      p_appointment_ids: appointmentIds,
    });
    if (error) return failure("No se pudo leer quién canceló", error);
    const names = new Map<string, string>();
    for (const row of (Array.isArray(data) ? data : []) as unknown[]) {
      if (!isRecord(row)) continue;
      const id = text(row.appointment_id);
      const name = text(row.cancelled_by_name);
      if (id && name) names.set(id, name);
    }
    return { ok: true, value: names };
  } catch (error) {
    return failure("Error inesperado al leer quién canceló", error);
  }
}

/** Crea una cita o registra un walk-in. Devuelve su id. */
export async function createAppointment(
  input: AppointmentInput,
  { isWalkIn }: { isWalkIn: boolean },
): Promise<Result<string>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.rpc("create_appointment", {
      p_barber_id: input.barberId,
      p_service_ids: input.serviceIds,
      p_customer_id: input.customerId,
      p_scheduled_at: input.scheduledAt,
      p_notes: input.notes,
      p_is_walk_in: isWalkIn,
    });
    if (error) return failure("No se pudo crear la cita", error, SAVE_MESSAGES);
    if (typeof data !== "string") {
      return failure("Respuesta inesperada al crear la cita", "sin id");
    }
    return { ok: true, value: data };
  } catch (error) {
    return failure("Error inesperado al crear la cita", error);
  }
}

/** Modifica o reasigna una cita. `scheduledAt` nulo conserva la hora reservada. */
export async function updateAppointment(
  id: string,
  input: AppointmentInput,
): Promise<Result<string>> {
  try {
    const supabase = await createClient();
    const { error } = await supabase.rpc("update_appointment", {
      p_appointment_id: id,
      p_barber_id: input.barberId,
      p_service_ids: input.serviceIds,
      p_customer_id: input.customerId,
      p_scheduled_at: input.scheduledAt,
      p_notes: input.notes,
    });
    if (error) return failure("No se pudo modificar la cita", error, SAVE_MESSAGES);
    return { ok: true, value: id };
  } catch (error) {
    return failure("Error inesperado al modificar la cita", error);
  }
}

export type AppointmentChange =
  | { status: "in_progress" }
  | { status: "completed" }
  | ({ status: "cancelled" } & CancellationInput);

/** Inicia, termina o cancela una cita. */
export async function changeAppointmentStatus(
  id: string,
  change: AppointmentChange,
): Promise<Result<string>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("appointments")
      .update(
        change.status === "cancelled"
          ? {
              status: change.status,
              cancellation_reason_id: change.reasonId,
              cancellation_note: change.note,
            }
          : { status: change.status },
      )
      .eq("id", id)
      // Si alguien más ya hizo el cambio, no se repite.
      .neq("status", change.status)
      .select("id")
      .maybeSingle();

    if (error) {
      return failure("No se pudo cambiar el estado", error, {
        FORBIDDEN: "No tienes permiso para hacer ese cambio en la cita.",
        VALIDATION: "Ese cambio ya no es posible. Actualiza la página para ver el estado actual.",
      });
    }
    if (!isRecord(data)) {
      // Sin fila: ya estaba en ese estado o RLS no deja cambiarla.
      const appError = createAppError(
        "FORBIDDEN",
        `UPDATE sin filas para ${id}`,
        "No se pudo hacer el cambio: la cita ya cambió o no tienes permiso.",
      );
      console.error(`[citas] ${appError.technicalMessage}`);
      return { ok: false, error: appError };
    }
    return { ok: true, value: id };
  } catch (error) {
    return failure("Error inesperado al cambiar el estado", error);
  }
}

/**
 * Precio de una cita: suma de lo informado al cliente (appointment_services).
 * NOT_FOUND si no existe o RLS no deja verla. La base recalcula el precio al cobrar.
 */
export async function getAppointmentPrice(id: string): Promise<Result<number>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("appointment_services")
      .select("quoted_price")
      .eq("appointment_id", id);
    if (error) return failure("No se pudo leer el precio de la cita", error);
    const rows: unknown[] = Array.isArray(data) ? data : [];
    if (rows.length === 0) {
      return failure("Cita sin servicios visibles", `sin servicios para ${id}`, {
        UNKNOWN: "La cita ya no existe o no tienes acceso a ella.",
      });
    }
    const price = rows.reduce<number>(
      (sum, row) => sum + (isRecord(row) ? Number(row.quoted_price) || 0 : 0),
      0,
    );
    return { ok: true, value: price };
  } catch (error) {
    return failure("Error inesperado al leer el precio de la cita", error);
  }
}
