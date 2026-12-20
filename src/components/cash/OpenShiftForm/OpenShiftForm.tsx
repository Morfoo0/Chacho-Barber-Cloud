"use client";

import { startTransition, useActionState, useId, type FormEvent } from "react";
import { FormField } from "@/components/forms/FormField";
import { SelectField } from "@/components/forms/SelectField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { SHIFT_TYPE_LABELS, SHIFT_TYPES, type ShiftType } from "@/lib/validations";
import styles from "./OpenShiftForm.module.css";

export interface OpenShiftFormState {
  error: string | null;
  fieldErrors: { shiftType?: string; openingFloat?: string };
}

export interface OpenShiftFormProps {
  /** Turno sugerido según el día y la hora. */
  defaultShiftType: ShiftType;
  action: (state: OpenShiftFormState, formData: FormData) => Promise<OpenShiftFormState>;
}

const OPTIONS = SHIFT_TYPES.map((t) => ({ value: t, label: SHIFT_TYPE_LABELS[t] }));

/** Abre el turno del cajero con su fondo inicial (abrir_turno, 0019). */
export function OpenShiftForm({ defaultShiftType, action }: OpenShiftFormProps) {
  const [state, formAction, pending] = useActionState(action, { error: null, fieldErrors: {} });
  const baseId = useId();

  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formData = new FormData(event.currentTarget);
    startTransition(() => formAction(formData));
  }

  return (
    <form onSubmit={handleSubmit} noValidate className={styles.form}>
      <SelectField
        id={`${baseId}-type`}
        name="shiftType"
        label="Turno"
        required
        options={OPTIONS}
        defaultValue={defaultShiftType}
        error={state.fieldErrors.shiftType}
        className={styles.field}
      />
      <FormField
        id={`${baseId}-float`}
        name="openingFloat"
        label="Fondo inicial en pesos"
        inputMode="numeric"
        autoComplete="off"
        required
        error={state.fieldErrors.openingFloat}
        className={styles.field}
      />
      <Button type="submit" disabled={pending}>
        {pending ? "Abriendo…" : "Abrir turno"}
      </Button>
      <ErrorMessage message={state.error} className={styles.error} />
    </form>
  );
}
