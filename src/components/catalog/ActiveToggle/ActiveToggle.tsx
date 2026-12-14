"use client";

import { useActionState } from "react";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import styles from "./ActiveToggle.module.css";

export interface ActiveToggleState {
  error: string | null;
}

export interface ActiveToggleProps {
  id: string;
  /** Para el nombre accesible del botón: "Desactivar Cortes". */
  name: string;
  isActive: boolean;
  /** Server Action; recibe "id" e "isActive" ("true" o "false": el estado que se pide). */
  action: (state: ActiveToggleState, formData: FormData) => Promise<ActiveToggleState>;
}

/** Desactivar o volver a activar un elemento del catálogo. Nada se borra. */
export function ActiveToggle({ id, name, isActive, action }: ActiveToggleProps) {
  const [state, formAction, pending] = useActionState(action, { error: null });
  const label = isActive ? "Desactivar" : "Activar";

  return (
    <form action={formAction} className={styles.form}>
      <input type="hidden" name="id" value={id} />
      <input type="hidden" name="isActive" value={String(!isActive)} />
      <Button type="submit" variant="secondary" disabled={pending} aria-label={`${label} ${name}`}>
        {label}
      </Button>
      <ErrorMessage message={state.error} />
    </form>
  );
}
