import { AGENDA_FILTERS, matchesFilter, type AgendaFilter } from "@/lib/utils/agenda-filters";
import { classNames } from "@/lib/utils/class-names";
import type { Appointment } from "@/types/agenda";
import styles from "./AgendaFilters.module.css";

export interface AgendaFiltersProps {
  /** Todas las citas del día: de aquí salen los conteos. */
  appointments: ReadonlyArray<Appointment>;
  /** Filtro activo; solo uno a la vez. */
  value: AgendaFilter | null;
  onChange: (filter: AgendaFilter | null) => void;
}

/** Tarjetas con el conteo del día. Otro clic en la activa quita el filtro. */
export function AgendaFilters({ appointments, value, onChange }: AgendaFiltersProps) {
  return (
    <div className={styles.filters} role="group" aria-label="Filtrar citas del día">
      {AGENDA_FILTERS.map(({ key, label, tone }) => (
        <button
          key={key}
          type="button"
          aria-pressed={value === key}
          className={classNames(styles.filter, styles[tone])}
          onClick={() => onChange(value === key ? null : key)}
        >
          <span className={styles.label}>{label}</span>{" "}
          <span className={styles.count}>
            {appointments.filter((appointment) => matchesFilter(appointment, key)).length}
          </span>
        </button>
      ))}
    </div>
  );
}
