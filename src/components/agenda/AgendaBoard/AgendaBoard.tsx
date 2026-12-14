"use client";

import { useEffect, useId, useRef, useState, type ReactNode } from "react";
import { AgendaFilters } from "@/components/agenda/AgendaFilters";
import { AgendaGrid, AgendaLegend, type AgendaGridProps } from "@/components/agenda/AgendaGrid";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { matchesFilter, type AgendaFilter } from "@/lib/utils/agenda-filters";
import styles from "./AgendaBoard.module.css";

export interface AgendaBoardProps extends Omit<AgendaGridProps, "isVisible"> {
  /** Flechas, fecha y salto a otro día. */
  dateNavigation: ReactNode;
  /** Botón "Sin cita"; nulo si la persona no puede usarlo. */
  walkInButton: ReactNode;
  /** Formulario del panel "Nueva cita"; nulo si la persona no puede agendar. */
  appointmentForm: ReactNode;
  /** Avisos que van arriba de la cuadrícula. */
  notice: ReactNode;
}

/**
 * Agenda del día con sus filtros y el panel "Nueva cita". El filtro vive aquí, no
 * en la URL: trabaja con las citas ya cargadas y no vuelve a consultar la base.
 * Dale `key={date}` para que el filtro y el panel se reinicien al cambiar de día.
 */
export function AgendaBoard({
  dateNavigation,
  walkInButton,
  appointmentForm,
  notice,
  appointments,
  ...gridProps
}: AgendaBoardProps) {
  const [filter, setFilter] = useState<AgendaFilter | null>(null);
  const [panelOpen, setPanelOpen] = useState(false);
  const toggleRef = useRef<HTMLButtonElement>(null);
  const panelId = useId();

  return (
    <>
      <AgendaFilters appointments={appointments} value={filter} onChange={setFilter} />

      <Card>
        <div className={styles.toolbar}>
          {dateNavigation}
          <div className={styles.actions}>
            {walkInButton}
            {appointmentForm ? (
              <Button
                ref={toggleRef}
                aria-expanded={panelOpen}
                aria-controls={panelOpen ? panelId : undefined}
                onClick={() => setPanelOpen((open) => !open)}
              >
                Nueva cita
              </Button>
            ) : null}
          </div>
        </div>

        {notice}

        <div className={styles.area}>
          {gridProps.barbers.length === 0 ? (
            <p className={styles.empty}>No hay barberos registrados</p>
          ) : (
            <AgendaGrid
              {...gridProps}
              appointments={appointments}
              isVisible={(appointment) => filter === null || matchesFilter(appointment, filter)}
            />
          )}
          {panelOpen ? (
            <AppointmentPanel
              id={panelId}
              onClose={() => {
                setPanelOpen(false);
                toggleRef.current?.focus();
              }}
            >
              {appointmentForm}
            </AppointmentPanel>
          ) : null}
        </div>

        {gridProps.barbers.length === 0 ? null : <AgendaLegend />}
      </Card>
    </>
  );
}

/** Flota sobre la cuadrícula sin moverla ni bloquearla. Lo capturado se pierde al cerrar. */
function AppointmentPanel({
  id,
  onClose,
  children,
}: {
  id: string;
  onClose: () => void;
  children: ReactNode;
}) {
  const ref = useRef<HTMLElement>(null);

  useEffect(() => {
    // Sin desplazar la página: el panel abre junto al botón.
    ref.current?.focus({ preventScroll: true });
  }, []);

  return (
    <section
      ref={ref}
      id={id}
      tabIndex={-1}
      aria-labelledby={`${id}-title`}
      className={styles.panel}
    >
      <div className={styles.panelHeader}>
        <h2 id={`${id}-title`} className={styles.panelTitle}>
          Nueva cita
        </h2>
        <button
          type="button"
          aria-label="Cerrar nueva cita"
          className={styles.close}
          onClick={onClose}
        >
          ✕
        </button>
      </div>
      {children}
    </section>
  );
}
