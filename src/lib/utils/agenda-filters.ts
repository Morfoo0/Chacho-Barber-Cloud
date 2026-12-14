import type { Appointment } from "@/types/agenda";

/**
 * Filtros por estado y color de cada cita en la agenda. Funciones puras: trabajan
 * con las citas del día ya cargadas, sin consultas.
 */

export type AgendaFilter = "scheduled" | "in_progress" | "finished" | "walk_in" | "cancelled";

/** Color con el que se dibuja una cita. */
export type AppointmentTone =
  "scheduled" | "in_progress" | "completed" | "paid" | "walk_in" | "cancelled" | "conflict";

/** En el orden de las tarjetas. `tone` es el color de la tarjeta. */
export const AGENDA_FILTERS: ReadonlyArray<{
  key: AgendaFilter;
  label: string;
  tone: AppointmentTone;
}> = [
  { key: "scheduled", label: "Programadas", tone: "scheduled" },
  { key: "in_progress", label: "En curso", tone: "in_progress" },
  { key: "finished", label: "Terminadas", tone: "completed" },
  { key: "walk_in", label: "Sin cita", tone: "walk_in" },
  { key: "cancelled", label: "Canceladas", tone: "cancelled" },
];

/**
 * "Terminadas" incluye las cobradas. "Sin cita" se cruza con las demás: un cliente
 * sin cita que se está atendiendo cuenta ahí y también en "En curso".
 */
export function matchesFilter(appointment: Appointment, filter: AgendaFilter): boolean {
  const { status, isWalkIn } = appointment;
  switch (filter) {
    case "finished":
      return status === "completed" || status === "paid";
    case "walk_in":
      return isWalkIn && status !== "cancelled";
    default:
      return status === filter;
  }
}

/** Un solo color por cita. Gana, en este orden: cancelada, traslape, sin cita, estado. */
export function appointmentTone(appointment: Appointment, hasConflict: boolean): AppointmentTone {
  if (appointment.status === "cancelled") return "cancelled";
  if (hasConflict) return "conflict";
  return appointment.isWalkIn ? "walk_in" : appointment.status;
}
