"use client";

import { startTransition, useActionState, useId, useState, type FormEvent } from "react";
import { FormField } from "@/components/forms/FormField";
import { SelectField } from "@/components/forms/SelectField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import {
  CANCELLATION_NOTE_MAX_LENGTH,
  type CancellationFieldErrors,
  type CancellationReasonOption,
} from "@/lib/validations";
import styles from "./AppointmentActions.module.css";

export interface AppointmentActionState {
  error: string | null;
  fieldErrors: CancellationFieldErrors;
}

export interface AppointmentActionsProps {
  appointmentId: string;
  /**
   * Server Action única: el campo "status" dice qué hacer (in_progress,
   * completed o cancelled). Al cancelar recibe además "reasonId" y "note".
   */
  action: (state: AppointmentActionState, formData: FormData) => Promise<AppointmentActionState>;
  canStart: boolean;
  canFinish: boolean;
  canCancel: boolean;
  /** Motivos activos, en orden. */
  reasons: ReadonlyArray<CancellationReasonOption>;
}

const INITIAL_STATE: AppointmentActionState = { error: null, fieldErrors: {} };

/** Iniciar, terminar o cancelar una cita. Cancelar siempre pide el motivo. */
export function AppointmentActions({
  appointmentId,
  action,
  canStart,
  canFinish,
  canCancel,
  reasons,
}: AppointmentActionsProps) {
  const [state, formAction, pending] = useActionState(action, INITIAL_STATE);
  const [reasonId, setReasonId] = useState("");
  const baseId = useId();

  if (!canStart && !canFinish && !canCancel) return null;

  const requiresNote = reasons.some((reason) => reason.id === reasonId && reason.requiresNote);

  // Con onSubmit React no reinicia el formulario: si hay un error, lo capturado se conserva.
  function handleCancel(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formData = new FormData(event.currentTarget);
    startTransition(() => formAction(formData));
  }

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
          <form onSubmit={handleCancel} noValidate className={styles.cancelForm}>
            <input type="hidden" name="id" value={appointmentId} />
            <input type="hidden" name="status" value="cancelled" />
            <SelectField
              id={`${baseId}-reason`}
              name="reasonId"
              label="Motivo de la cancelación"
              required
              placeholder="Elige un motivo"
              options={reasons.map((reason) => ({ value: reason.id, label: reason.name }))}
              value={reasonId}
              onChange={(event) => setReasonId(event.target.value)}
              error={state.fieldErrors.reasonId}
              className={styles.field}
            />
            <FormField
              id={`${baseId}-note`}
              name="note"
              label={requiresNote ? "Nota" : "Nota (opcional)"}
              autoComplete="off"
              required={requiresNote}
              maxLength={CANCELLATION_NOTE_MAX_LENGTH}
              error={state.fieldErrors.note}
              className={styles.field}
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
