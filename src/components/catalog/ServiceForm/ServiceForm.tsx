"use client";

import { startTransition, useActionState, useId, type FormEvent } from "react";
import { FormField } from "@/components/forms/FormField";
import { SelectField, type SelectOption } from "@/components/forms/SelectField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import {
  CATALOG_NAME_MAX_LENGTH,
  SERVICE_DURATION_MAX_MINUTES,
  SERVICE_LEVEL_LABELS,
  SERVICE_LEVELS,
  type ServiceFieldErrors,
} from "@/lib/validations";
import styles from "./ServiceForm.module.css";

/** Como los muestra el formulario; vacío en un servicio nuevo. */
export interface ServiceFormValues {
  name: string;
  sectionId: string;
  level: string;
  price: string;
  durationMinutes: string;
}

export interface ServiceFormState {
  /** Mensaje general (permiso, nombre repetido, red), seguro para el usuario. */
  error: string | null;
  fieldErrors: ServiceFieldErrors;
}

export interface ServiceFormProps {
  /** Server Action que valida y guarda. */
  action: (state: ServiceFormState, formData: FormData) => Promise<ServiceFormState>;
  /** Para editar: id del servicio (se envía como campo oculto "id"). */
  serviceId?: string;
  sections: ReadonlyArray<SelectOption>;
  initialValues: ServiceFormValues;
  submitLabel: string;
}

const LEVEL_OPTIONS: ReadonlyArray<SelectOption> = SERVICE_LEVELS.map((level) => ({
  value: level,
  label: SERVICE_LEVEL_LABELS[level],
}));

/** Alta o edición de un servicio. La validación real ocurre en el servidor. */
export function ServiceForm({
  action,
  serviceId,
  sections,
  initialValues,
  submitLabel,
}: ServiceFormProps) {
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
      {serviceId ? <input type="hidden" name="id" value={serviceId} /> : null}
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
        <SelectField
          id={`${baseId}-section`}
          name="sectionId"
          label="Sección"
          required
          placeholder="Elige una sección"
          options={sections}
          defaultValue={initialValues.sectionId}
          error={state.fieldErrors.sectionId}
        />
        <FormField
          id={`${baseId}-price`}
          name="price"
          inputMode="numeric"
          label="Precio (pesos, sin centavos)"
          autoComplete="off"
          required
          defaultValue={initialValues.price}
          error={state.fieldErrors.price}
        />
        <FormField
          id={`${baseId}-duration`}
          name="durationMinutes"
          type="number"
          min={1}
          max={SERVICE_DURATION_MAX_MINUTES}
          label="Duración (minutos)"
          required
          defaultValue={initialValues.durationMinutes}
          error={state.fieldErrors.durationMinutes}
        />
        <SelectField
          id={`${baseId}-level`}
          name="level"
          label="Nivel (solo cortes)"
          placeholder="No aplica"
          options={LEVEL_OPTIONS}
          defaultValue={initialValues.level}
          error={state.fieldErrors.level}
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
