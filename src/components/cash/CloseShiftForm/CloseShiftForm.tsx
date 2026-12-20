"use client";

import { startTransition, useActionState, useId, useState, type FormEvent } from "react";
import { FormField } from "@/components/forms/FormField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { classNames } from "@/lib/utils/class-names";
import { formatCashDifference, formatPesos } from "@/lib/utils/format";
import { CLOSING_NOTES_MAX_LENGTH, parseWholePesos } from "@/lib/validations";
import styles from "./CloseShiftForm.module.css";

export interface CloseShiftFormState {
  error: string | null;
  fieldErrors: { countedCash?: string; notes?: string };
}

export interface CloseShiftFormProps {
  shiftId: string;
  /** Efectivo esperado en este momento, para mostrar la diferencia antes de cerrar. */
  expectedCash: number;
  action: (state: CloseShiftFormState, formData: FormData) => Promise<CloseShiftFormState>;
}

/**
 * Cierra el turno con el efectivo contado (cerrar_turno, 0019). La base
 * recalcula el esperado al cerrar; aquí solo se adelanta la diferencia. Con
 * diferencia, la nota es obligatoria. Un turno cerrado ya no se modifica.
 */
export function CloseShiftForm({ shiftId, expectedCash, action }: CloseShiftFormProps) {
  const [state, formAction, pending] = useActionState(action, { error: null, fieldErrors: {} });
  const [counted, setCounted] = useState("");
  const baseId = useId();

  const countedValue = parseWholePesos(counted);
  const difference = countedValue === null ? null : countedValue - expectedCash;

  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formData = new FormData(event.currentTarget);
    startTransition(() => formAction(formData));
  }

  return (
    <form onSubmit={handleSubmit} noValidate className={styles.form}>
      <input type="hidden" name="shiftId" value={shiftId} />
      <FormField
        id={`${baseId}-counted`}
        name="countedCash"
        label="Efectivo contado en pesos"
        inputMode="numeric"
        autoComplete="off"
        required
        value={counted}
        onChange={(event) => setCounted(event.target.value)}
        error={state.fieldErrors.countedCash}
        className={styles.field}
      />
      <p
        className={classNames(
          styles.difference,
          difference !== null && (difference === 0 ? styles.even : styles.off),
        )}
        aria-live="polite"
      >
        {difference === null
          ? `Esperado: ${formatPesos(expectedCash)}`
          : `Esperado ${formatPesos(expectedCash)} · ${formatCashDifference(difference)}`}
      </p>
      <FormField
        id={`${baseId}-notes`}
        name="notes"
        label={
          difference !== null && difference !== 0 ? "Motivo de la diferencia" : "Nota (opcional)"
        }
        autoComplete="off"
        required={difference !== null && difference !== 0}
        maxLength={CLOSING_NOTES_MAX_LENGTH}
        error={state.fieldErrors.notes}
        className={styles.field}
      />
      <ErrorMessage message={state.error} />
      <Button type="submit" disabled={pending}>
        {pending ? "Cerrando…" : "Cerrar turno"}
      </Button>
    </form>
  );
}
