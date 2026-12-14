"use client";

import { startTransition, useActionState, useId, type FormEvent } from "react";
import { FormField } from "@/components/forms/FormField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import {
  CATALOG_NAME_MAX_LENGTH,
  SECTION_ORDER_MAX,
  type SectionFieldErrors,
} from "@/lib/validations";
import styles from "./SectionForm.module.css";

export interface SectionFormValues {
  name: string;
  sortOrder: number;
}

export interface SectionFormState {
  /** Mensaje general (permiso, nombre repetido, red), seguro para el usuario. */
  error: string | null;
  fieldErrors: SectionFieldErrors;
}

export interface SectionFormProps {
  /** Server Action que valida y guarda. */
  action: (state: SectionFormState, formData: FormData) => Promise<SectionFormState>;
  /** Para editar: id de la sección o del motivo (se envía como campo oculto "id"). */
  sectionId?: string;
  initialValues: SectionFormValues;
  submitLabel: string;
}

/**
 * Alta o edición de un elemento con nombre y orden: secciones y motivos de
 * cancelación. La validación real ocurre en el servidor.
 */
export function SectionForm({ action, sectionId, initialValues, submitLabel }: SectionFormProps) {
  const [state, formAction, pending] = useActionState(action, { error: null, fieldErrors: {} });
  const baseId = useId();

  // Con onSubmit React no reinicia el formulario: si hay un error, lo capturado se conserva.
  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formData = new FormData(event.currentTarget);
    startTransition(() => formAction(formData));
  }

  return (
    <form onSubmit={handleSubmit} noValidate className={styles.form}>
      {sectionId ? <input type="hidden" name="id" value={sectionId} /> : null}
      <ErrorMessage message={state.error} />
      <div className={styles.fields}>
        <FormField
          id={`${baseId}-name`}
          name="name"
          label="Nombre"
          autoComplete="off"
          required
          maxLength={CATALOG_NAME_MAX_LENGTH}
          defaultValue={initialValues.name}
          error={state.fieldErrors.name}
        />
        <FormField
          id={`${baseId}-sortOrder`}
          name="sortOrder"
          type="number"
          min={0}
          max={SECTION_ORDER_MAX}
          label="Orden en que aparece"
          required
          defaultValue={initialValues.sortOrder}
          error={state.fieldErrors.sortOrder}
        />
      </div>
      <div>
        <Button type="submit" disabled={pending}>
          {pending ? "Guardando…" : submitLabel}
        </Button>
      </div>
    </form>
  );
}
