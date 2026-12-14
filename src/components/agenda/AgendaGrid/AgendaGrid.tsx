import type { CSSProperties } from "react";
import Link from "next/link";
import {
  businessHours,
  formatGridMinutes,
  formatTime,
  GRID_SLOT_MINUTES,
  minutesIntoDay,
} from "@/lib/utils/agenda-time";
import { classNames } from "@/lib/utils/class-names";
import { APPOINTMENT_STATUS_LABELS } from "@/lib/validations";
import type { Appointment, Barber } from "@/types/agenda";
import styles from "./AgendaGrid.module.css";

export interface AgendaGridProps {
  /** Día que se muestra, "AAAA-MM-DD" en la hora de la barbería. */
  date: string;
  barbers: ReadonlyArray<Barber>;
  /** Citas del día, sin canceladas (una cancelada no ocupa lugar). */
  appointments: ReadonlyArray<Appointment>;
  /** Citas con las que choca cada cita en conflicto (ver findConflicts). */
  conflicts: ReadonlyMap<string, Appointment[]>;
  selectedId: string | null;
  /** Enlace al detalle de una cita. */
  getHref: (appointment: Appointment) => string;
}

/** Posición en filas de 15 minutos; las citas pueden caer entre dos filas. */
function position(start: number, end: number, gridStart: number): CSSProperties {
  return {
    "--start": (start - gridStart) / GRID_SLOT_MINUTES,
    "--span": (end - start) / GRID_SLOT_MINUTES,
  } as CSSProperties;
}

/**
 * Cuadrícula del día: una columna por barbero y filas de 15 minutos. Muestra el
 * horario normal y se extiende si hay citas fuera de él. Cada cita se dibuja en
 * su horario RESERVADO, con su duración exacta.
 */
export function AgendaGrid({
  date,
  barbers,
  appointments,
  conflicts,
  selectedId,
  getHref,
}: AgendaGridProps) {
  const { open, close } = businessHours(date);
  const placed = appointments.map((appointment) => ({
    appointment,
    start: minutesIntoDay(date, appointment.scheduledAt),
    end: minutesIntoDay(date, appointment.endsAt),
  }));

  // Se extiende por horas completas para que las etiquetas queden alineadas.
  const gridStart = Math.floor(Math.min(open, ...placed.map((p) => p.start)) / 60) * 60;
  const gridEnd = Math.ceil(Math.max(close, ...placed.map((p) => p.end)) / 60) * 60;
  const hours = Array.from(
    { length: (gridEnd - gridStart) / 60 },
    (_, index) => gridStart + index * 60,
  );

  return (
    <div className={styles.wrapper} role="region" aria-label="Agenda del día" tabIndex={0}>
      <div
        className={styles.grid}
        style={
          {
            "--slots": (gridEnd - gridStart) / GRID_SLOT_MINUTES,
            "--columns": barbers.length,
          } as CSSProperties
        }
      >
        <div className={styles.corner} aria-hidden="true" />
        {barbers.map((barber) => (
          <h3 key={barber.id} className={styles.barber}>
            {/* Icono genérico: las fotos de los barberos están pausadas. */}
            <span className={styles.avatar} aria-hidden="true">
              <svg viewBox="0 0 24 24" fill="currentColor">
                <circle cx="12" cy="8" r="4" />
                <path d="M4 20c0-4 3.6-6.5 8-6.5s8 2.5 8 6.5z" />
              </svg>
            </span>
            <span>
              {barber.displayName}
              {barber.isActive ? null : " (inactivo)"}
            </span>
          </h3>
        ))}

        <div className={styles.times} aria-hidden="true">
          {hours.map((minutes) => (
            <span
              key={minutes}
              className={styles.hour}
              style={position(minutes, minutes + 60, gridStart)}
            >
              {formatGridMinutes(minutes)}
            </span>
          ))}
        </div>

        {barbers.map((barber) => (
          <ul
            key={barber.id}
            className={styles.column}
            aria-label={`Citas de ${barber.displayName}`}
          >
            {gridStart < open ? (
              <li
                aria-hidden="true"
                className={styles.closed}
                style={position(gridStart, open, gridStart)}
              />
            ) : null}
            {gridEnd > close ? (
              <li
                aria-hidden="true"
                className={styles.closed}
                style={position(close, gridEnd, gridStart)}
              />
            ) : null}
            {placed
              .filter(({ appointment }) => appointment.barberId === barber.id)
              .map(({ appointment, start, end }) => (
                <li
                  key={appointment.id}
                  className={styles.item}
                  style={position(start, end, gridStart)}
                >
                  <Link
                    href={getHref(appointment)}
                    scroll={false}
                    aria-current={appointment.id === selectedId ? "true" : undefined}
                    className={classNames(
                      styles.appointment,
                      styles[appointment.status],
                      conflicts.has(appointment.id) && styles.conflict,
                      appointment.id === selectedId && styles.selected,
                    )}
                  >
                    <span className={styles.time}>
                      {formatTime(appointment.scheduledAt)} – {formatTime(appointment.endsAt)}
                    </span>
                    <span className={styles.customer}>
                      {appointment.customerName ?? "Sin cliente"}
                    </span>
                    <span className={styles.meta}>
                      {[
                        conflicts.has(appointment.id) ? "⚠ Conflicto" : null,
                        APPOINTMENT_STATUS_LABELS[appointment.status],
                        appointment.isWalkIn ? "Sin cita" : null,
                        appointment.isOutsideHours ? "Fuera de horario" : null,
                      ]
                        .filter(Boolean)
                        .join(" · ")}
                    </span>
                  </Link>
                </li>
              ))}
          </ul>
        ))}
      </div>
    </div>
  );
}
