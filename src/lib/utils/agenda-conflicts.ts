import type { Appointment } from "@/types/agenda";

/**
 * Conflictos de la agenda.
 *
 * La base impide RESERVAR dos citas encimadas del mismo barbero, pero una cita
 * puede empezar tarde o alargarse. En ese caso ninguna reserva se mueve sola:
 * aquí se detecta el choque para mostrarlo.
 */

interface Interval {
  start: number;
  end: number;
}

/** Tiempo que ocupa de verdad al barbero, según el estado de la cita. */
function occupiedInterval(appointment: Appointment, now: number): Interval | null {
  const scheduled = Date.parse(appointment.scheduledAt);
  const reservedEnd = Date.parse(appointment.endsAt);
  const started = appointment.startedAt ? Date.parse(appointment.startedAt) : scheduled;

  switch (appointment.status) {
    case "cancelled":
      return null;
    case "scheduled":
      return { start: scheduled, end: reservedEnd };
    case "in_progress":
      // Fin estimado: lo que dura la reserva, contado desde que empezó; si ya
      // se pasó de ese tiempo, sigue ocupando hasta ahora.
      return { start: started, end: Math.max(started + (reservedEnd - scheduled), now) };
    case "completed":
    case "paid":
      return {
        start: started,
        end: appointment.finishedAt ? Date.parse(appointment.finishedAt) : reservedEnd,
      };
  }
}

/** Por cada cita en conflicto, las citas del mismo barbero con las que choca. */
export function findConflicts(
  appointments: ReadonlyArray<Appointment>,
  now: Date,
): Map<string, Appointment[]> {
  const conflicts = new Map<string, Appointment[]>();
  const add = (id: string, other: Appointment) =>
    conflicts.set(id, [...(conflicts.get(id) ?? []), other]);

  const occupied = appointments.flatMap((appointment) => {
    const interval = occupiedInterval(appointment, now.getTime());
    return interval ? [{ appointment, interval }] : [];
  });

  occupied.forEach((a, index) => {
    for (const b of occupied.slice(index + 1)) {
      if (
        a.appointment.barberId === b.appointment.barberId &&
        a.interval.start < b.interval.end &&
        b.interval.start < a.interval.end
      ) {
        add(a.appointment.id, b.appointment);
        add(b.appointment.id, a.appointment);
      }
    }
  });
  return conflicts;
}
