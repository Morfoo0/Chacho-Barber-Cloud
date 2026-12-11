"use client";

import { useActionState } from "react";
import { FormField } from "@/components/forms/FormField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import styles from "./LoginForm.module.css";

export interface LoginFormState {
  /** Correo capturado, para no borrarlo si hay un error. */
  email: string;
  /** Mensaje general (p. ej. credenciales incorrectas), seguro para el usuario. */
  error: string | null;
  fieldErrors: { email?: string; password?: string };
}

export const INITIAL_LOGIN_FORM_STATE: LoginFormState = {
  email: "",
  error: null,
  fieldErrors: {},
};

export interface LoginFormProps {
  /** Server Action que valida e inicia sesión. */
  action: (state: LoginFormState, formData: FormData) => Promise<LoginFormState>;
}

/**
 * Formulario de inicio de sesión. La validación real ocurre en el servidor;
 * `noValidate` evita los mensajes del navegador (que no siempre están en
 * español) para mostrar siempre los nuestros.
 */
export function LoginForm({ action }: LoginFormProps) {
  const [state, formAction, pending] = useActionState(action, INITIAL_LOGIN_FORM_STATE);

  return (
    <form action={formAction} noValidate className={styles.form}>
      <ErrorMessage message={state.error} />
      <FormField
        id="email"
        name="email"
        type="email"
        label="Correo"
        autoComplete="username"
        required
        defaultValue={state.email}
        error={state.fieldErrors.email}
      />
      <FormField
        id="password"
        name="password"
        type="password"
        label="Contraseña"
        autoComplete="current-password"
        required
        error={state.fieldErrors.password}
      />
      <Button type="submit" disabled={pending}>
        {pending ? "Entrando…" : "Iniciar sesión"}
      </Button>
    </form>
  );
}
