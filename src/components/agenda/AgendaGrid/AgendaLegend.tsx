import type { AppointmentTone } from "@/lib/utils/agenda-filters";
import { classNames } from "@/lib/utils/class-names";
import styles from "./AgendaGrid.module.css";

const ITEMS: ReadonlyArray<{ tone: AppointmentTone; label: string }> = [
  { tone: "scheduled", label: "Programada" },
  { tone: "in_progress", label: "En curso" },
  { tone: "completed", label: "Terminada" },
  { tone: "paid", label: "Cobrada" },
  { tone: "walk_in", label: "Sin cita" },
  { tone: "cancelled", label: "Cancelada" },
  { tone: "conflict", label: "Traslape" },
];

/** Colores de la cuadrícula. Usa las mismas clases que las citas. */
export function AgendaLegend() {
  return (
    <ul className={styles.legend} aria-label="Colores de la agenda">
      {ITEMS.map(({ tone, label }) => (
        <li key={tone} className={styles.legendItem}>
          <span className={classNames(styles.swatch, styles[tone])} aria-hidden="true" />
          {label}
        </li>
      ))}
      <li className={styles.legendItem}>
        <span className={classNames(styles.swatch, styles.swatchClosed)} aria-hidden="true" />
        Fuera de horario (también se puede agendar)
      </li>
    </ul>
  );
}
