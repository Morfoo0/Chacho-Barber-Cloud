"use client";

import { useActionState, useId } from "react";
import { FormField } from "@/components/forms/FormField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { CANCELLATION_REASON_MAX_LENGTH } from "@/lib/validations";
import styles from "./AppointmentActions.module.css";

export interface AppointmentActionState {
  error: string | null;
  /** Lo capturado, para no borrarlo si hay un error. */
  reason: string;
}

export interface AppointmentActionsProps {
  appointmentId: string;
  /**
   * Server Action única: el campo "status" dice qué hacer (in_progress,
   * completed o cancelled).
   */
  action: (state: AppointmentActionState, formData: FormData) => Promise<AppointmentActionState>;
  canStart: boolean;
  canFinish: boolean;
  canCancel: boolean;
}

const INITIAL_STATE: AppointmentActionState = { error: null, reason: "" };

/** Iniciar, terminar o cancelar una cita. Cancelar siempre pide el motivo. */
export function AppointmentActions({
  appointmentId,
  action,
  canStart,
  canFinish,
  canCancel,
}: AppointmentActionsProps) {
  const [state, formAction, pending] = useActionState(action, INITIAL_STATE);
  const reasonId = useId();

  if (!canStart && !canFinish && !canCancel) return null;

  return (
    <div className={styles.container}>
      <ErrorMessage message={state.error} />
      {canStart || canFinish ? (
        <form action={formAction}>
          <input type="hidden" name="id" value={appointmentId} />
          <input type="hidden" name="status" value={canStart ? "in_progress" : "completed"} />
          <Button type="submit" disabled={pending}>
            {canStart ? "Iniciar ahora" : "Terminar ahora"}
          </Button>
        </form>
      ) : null}
      {canCancel ? (
        <details className={styles.cancel}>
          <summary className={styles.summary}>Cancelar cita</summary>
          <form action={formAction} className={styles.cancelForm}>
            <input type="hidden" name="id" value={appointmentId} />
            <input type="hidden" name="status" value="cancelled" />
            <FormField
              id={reasonId}
              name="reason"
              label="Motivo de la cancelación"
              autoComplete="off"
              required
              maxLength={CANCELLATION_REASON_MAX_LENGTH}
              defaultValue={state.reason}
              className={styles.reason}
            />
            <Button type="submit" variant="secondary" disabled={pending}>
              Confirmar cancelación
            </Button>
          </form>
        </details>
      ) : null}
    </div>
  );
}
