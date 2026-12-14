"use client";

import { useEffect, useState, type CSSProperties } from "react";
import Link from "next/link";
import { appointmentTone } from "@/lib/utils/agenda-filters";
import { arrangeSideBySide } from "@/lib/utils/agenda-layout";
import {
  agendaHref,
  businessHours,
  currentInstant,
  formatGridMinutes,
  formatTime,
  GRID_SLOT_MINUTES,
  minutesIntoDay,
  toLocalDate,
} from "@/lib/utils/agenda-time";
import { classNames } from "@/lib/utils/class-names";
import { APPOINTMENT_STATUS_LABELS } from "@/lib/validations";
import type { Appointment, Barber } from "@/types/agenda";
import styles from "./AgendaGrid.module.css";

export interface AgendaGridProps {
  /** Día que se muestra, "AAAA-MM-DD" en la hora de la barbería. */
  date: string;
  barbers: ReadonlyArray<Barber>;
  /** Todas las citas del día, también las canceladas. */
  appointments: ReadonlyArray<Appointment>;
  /** Citas con las que choca cada cita en conflicto (ver findConflicts). */
  conflicts: ReadonlyMap<string, Appointment[]>;
  selectedId: string | null;
  /** Hora del servidor al cargar, en ISO. Después avanza sola. */
  loadedAt: string;
  /** Qué citas se dibujan (filtro). Las ocultas no cambian el horario que se muestra. */
  isVisible: (appointment: Appointment) => boolean;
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
 * su horario RESERVADO, con su duración exacta; las encimadas, lado a lado.
 */
export function AgendaGrid({
  date,
  barbers,
  appointments,
  conflicts,
  selectedId,
  loadedAt,
  isVisible,
}: AgendaGridProps) {
  const now = useNow(loadedAt);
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

  const nowMinutes = minutesIntoDay(date, now);
  const showNow =
    toLocalDate(new Date(now)) === date && nowMinutes >= gridStart && nowMinutes <= gridEnd;
  const nowStyle = position(nowMinutes, nowMinutes, gridStart);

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
          {showNow ? (
            <span className={styles.nowLabel} style={nowStyle}>
              {formatGridMinutes(Math.floor(nowMinutes))}
            </span>
          ) : null}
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
            {arrangeSideBySide(
              placed.filter(
                ({ appointment }) => appointment.barberId === barber.id && isVisible(appointment),
              ),
            ).map(({ appointment, start, end, lane, lanes }) => {
              const hasConflict = conflicts.has(appointment.id);
              const time = `${formatTime(appointment.scheduledAt)} – ${formatTime(appointment.endsAt)}`;
              const customer = appointment.customerName ?? "Sin cliente";
              const meta = [
                hasConflict ? "⚠ Traslape" : null,
                APPOINTMENT_STATUS_LABELS[appointment.status],
                appointment.isWalkIn ? "Sin cita" : null,
                appointment.isOutsideHours ? "Fuera de horario" : null,
              ]
                .filter(Boolean)
                .join(" · ");
              return (
                <li
                  key={appointment.id}
                  className={styles.item}
                  style={
                    {
                      ...position(start, end, gridStart),
                      "--lane": lane,
                      "--lanes": lanes,
                    } as CSSProperties
                  }
                >
                  <Link
                    href={agendaHref(date, appointment.id)}
                    scroll={false}
                    // En columnas angostas el texto se corta: completo al pasar el cursor.
                    title={[time, customer, meta].join("\n")}
                    aria-current={appointment.id === selectedId ? "true" : undefined}
                    className={classNames(
                      styles.appointment,
                      styles[appointmentTone(appointment, hasConflict)],
                      appointment.id === selectedId && styles.selected,
                    )}
                  >
                    {/* En 24 horas, como la columna de la izquierda: cabe en media columna. */}
                    <span className={styles.time}>
                      {formatGridMinutes(start)} – {formatGridMinutes(end)}
                    </span>
                    <span className={styles.customer}>{customer}</span>
                    <span className={styles.meta}>{meta}</span>
                  </Link>
                </li>
              );
            })}
            {showNow ? <li aria-hidden="true" className={styles.now} style={nowStyle} /> : null}
          </ul>
        ))}
      </div>
    </div>
  );
}

/** Hora actual en ISO. Empieza con la del servidor y avanza cada medio minuto. */
function useNow(loadedAt: string): string {
  const [now, setNow] = useState(loadedAt);
  useEffect(() => {
    const timer = setInterval(() => setNow(currentInstant().toISOString()), 30_000);
    return () => clearInterval(timer);
  }, []);
  return now;
}
