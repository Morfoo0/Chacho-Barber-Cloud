"use client";

import { useActionState, useId } from "react";
import { FormField } from "@/components/forms/FormField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import styles from "./CustomerForm.module.css";

export interface CustomerFormValues {
  fullName: string;
  phone: string;
  notes: string;
}

export interface CustomerFormState {
  /** Lo capturado, para no borrarlo si hay un error. */
  values: CustomerFormValues;
  /** Mensaje general (permiso, duplicado, red), seguro para el usuario. */
  error: string | null;
  fieldErrors: Partial<Record<keyof CustomerFormValues, string>>;
  /** Mensaje de éxito. */
  success: string | null;
}

export const EMPTY_CUSTOMER_FORM_VALUES: CustomerFormValues = {
  fullName: "",
  phone: "",
  notes: "",
};

export function initialCustomerFormState(
  values: CustomerFormValues = EMPTY_CUSTOMER_FORM_VALUES,
): CustomerFormState {
  return { values, error: null, fieldErrors: {}, success: null };
}

export interface CustomerFormProps {
  /** Server Action que valida y guarda. */
  action: (state: CustomerFormState, formData: FormData) => Promise<CustomerFormState>;
  /** Para editar: id del cliente (se envía como campo oculto "id"). */
  customerId?: string;
  initialValues?: CustomerFormValues;
  submitLabel: string;
  pendingLabel: string;
}

/**
 * Alta o edición de un cliente. La validación real (y la normalización del
 * teléfono a 10 dígitos) ocurre en el servidor; los permisos, en la base.
 */
export function CustomerForm({
  action,
  customerId,
  initialValues,
  submitLabel,
  pendingLabel,
}: CustomerFormProps) {
  const [state, formAction, pending] = useActionState(
    action,
    initialCustomerFormState(initialValues),
  );
  const baseId = useId();

  return (
    <form action={formAction} noValidate className={styles.form}>
      {customerId ? <input type="hidden" name="id" value={customerId} /> : null}
      <ErrorMessage message={state.error} />
      {state.success ? (
        <p role="status" className={styles.success}>
          {state.success}
        </p>
      ) : null}
      <div className={styles.fields}>
        <FormField
          id={`${baseId}-fullName`}
          name="fullName"
          label="Nombre"
          autoComplete="off"
          required
          defaultValue={state.values.fullName}
          error={state.fieldErrors.fullName}
        />
        <FormField
          id={`${baseId}-phone`}
          name="phone"
          type="tel"
          inputMode="tel"
          label="Teléfono (10 dígitos, acepta +52)"
          autoComplete="off"
          required
          defaultValue={state.values.phone}
          error={state.fieldErrors.phone}
        />
        <FormField
          id={`${baseId}-notes`}
          name="notes"
          label="Notas"
          autoComplete="off"
          defaultValue={state.values.notes}
          error={state.fieldErrors.notes}
        />
      </div>
      <div>
        <Button type="submit" disabled={pending}>
          {pending ? pendingLabel : submitLabel}
        </Button>
      </div>
    </form>
  );
}
