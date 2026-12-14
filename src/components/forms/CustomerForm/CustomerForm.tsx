"use client";

import { useActionState, useId } from "react";
import { FormField } from "@/components/forms/FormField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import styles from "./CustomerForm.module.css";

export interface CustomerFormValues {
  firstName: string;
  lastName: string;
  phone: string;
  notes: string;
}

/** Cliente recién guardado, como lo devuelve la base. */
export interface SavedCustomer {
  id: string;
  fullName: string;
  phone: string;
}

export interface CustomerFormState {
  /** Lo capturado, para no borrarlo si hay un error. */
  values: CustomerFormValues;
  /** Mensaje general (permiso, duplicado, red), seguro para el usuario. */
  error: string | null;
  fieldErrors: Partial<Record<keyof CustomerFormValues, string>>;
  /** Mensaje de éxito. */
  success: string | null;
  /** El cliente guardado; nulo si todavía no se guarda o hubo un error. */
  saved: SavedCustomer | null;
}

export const EMPTY_CUSTOMER_FORM_VALUES: CustomerFormValues = {
  firstName: "",
  lastName: "",
  phone: "",
  notes: "",
};

export function initialCustomerFormState(
  values: CustomerFormValues = EMPTY_CUSTOMER_FORM_VALUES,
): CustomerFormState {
  return { values, error: null, fieldErrors: {}, success: null, saved: null };
}

export interface CustomerFormProps {
  /** Server Action que valida y guarda. */
  action: (state: CustomerFormState, formData: FormData) => Promise<CustomerFormState>;
  /** Para editar: id del cliente (se envía como campo oculto "id"). */
  customerId?: string;
  initialValues?: CustomerFormValues;
  /** Falso para una captura rápida, sin notas. */
  showNotes?: boolean;
  /** Se llama después de guardar (p. ej. para cerrar la ventana y elegir al cliente). */
  onSaved?: (customer: SavedCustomer) => void;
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
  showNotes = true,
  onSaved,
  submitLabel,
  pendingLabel,
}: CustomerFormProps) {
  const [state, formAction, pending] = useActionState(
    async (previous: CustomerFormState, formData: FormData) => {
      const next = await action(previous, formData);
      if (next.saved) onSaved?.(next.saved);
      return next;
    },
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
          id={`${baseId}-firstName`}
          name="firstName"
          label="Nombre"
          autoComplete="off"
          required
          defaultValue={state.values.firstName}
          error={state.fieldErrors.firstName}
        />
        <FormField
          id={`${baseId}-lastName`}
          name="lastName"
          label="Apellidos"
          autoComplete="off"
          required
          defaultValue={state.values.lastName}
          error={state.fieldErrors.lastName}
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
        {showNotes ? (
          <FormField
            id={`${baseId}-notes`}
            name="notes"
            label="Notas"
            autoComplete="off"
            defaultValue={state.values.notes}
            error={state.fieldErrors.notes}
          />
        ) : null}
      </div>
      <div>
        <Button type="submit" disabled={pending}>
          {pending ? pendingLabel : submitLabel}
        </Button>
      </div>
    </form>
  );
}
