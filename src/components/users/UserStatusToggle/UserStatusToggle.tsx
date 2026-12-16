"use client";

import { useActionState, useState } from "react";
import { Button } from "@/components/ui/Button";
import { Dialog } from "@/components/ui/Dialog";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import styles from "./UserStatusToggle.module.css";

export interface UserStatusToggleState {
  error: string | null;
}

export interface UserStatusToggleProps {
  userId: string;
  /** Para el nombre accesible del botón: "Desactivar a Ana López". */
  name: string;
  isActive: boolean;
  /**
   * Por qué no se puede desactivar (es la persona de la sesión o el último
   * administrador activo); nulo si se puede. La base lo impide de todos modos (0018).
   */
  lockedReason: string | null;
  /** Server Action; recibe "id" e "isActive" ("true" o "false": el estado que se pide). */
  action: (state: UserStatusToggleState, formData: FormData) => Promise<UserStatusToggleState>;
}

/**
 * Desactivar (con confirmación) o reactivar a un usuario. Nada se borra: un
 * usuario inactivo no puede entrar, y sus datos y citas se conservan.
 */
export function UserStatusToggle({
  userId,
  name,
  isActive,
  lockedReason,
  action,
}: UserStatusToggleProps) {
  const [state, formAction, pending] = useActionState(action, { error: null });
  const [confirming, setConfirming] = useState(false);

  const form = (submitLabel: string, ariaLabel?: string) => (
    <form action={formAction} className={styles.form}>
      <input type="hidden" name="id" value={userId} />
      <input type="hidden" name="isActive" value={String(!isActive)} />
      <Button type="submit" variant="secondary" disabled={pending} aria-label={ariaLabel}>
        {pending ? "Guardando…" : submitLabel}
      </Button>
    </form>
  );

  if (!isActive) {
    return (
      <div className={styles.wrapper}>
        {form("Reactivar", `Reactivar a ${name}`)}
        <ErrorMessage message={state.error} />
      </div>
    );
  }

  if (lockedReason) {
    return (
      <div className={styles.wrapper}>
        <Button
          variant="secondary"
          disabled
          aria-label={`Desactivar a ${name}`}
          aria-describedby={`${userId}-locked`}
        >
          Desactivar
        </Button>
        <p id={`${userId}-locked`} className={styles.hint}>
          {lockedReason}
        </p>
      </div>
    );
  }

  return (
    <div className={styles.wrapper}>
      <Button
        variant="secondary"
        aria-label={`Desactivar a ${name}`}
        onClick={() => setConfirming(true)}
      >
        Desactivar
      </Button>
      {confirming ? (
        <Dialog title={`Desactivar a ${name}`} onClose={() => setConfirming(false)}>
          <div className={styles.confirm}>
            <p className={styles.text}>
              No podrá iniciar sesión y, si está dentro, se cerrará su sesión. Sus datos, roles y
              citas se conservan; si es barbero, deja de aparecer en la agenda. Puedes reactivarlo
              cuando quieras.
            </p>
            <ErrorMessage message={state.error} />
            <div className={styles.buttons}>
              {form("Sí, desactivar")}
              <Button variant="secondary" onClick={() => setConfirming(false)}>
                Cancelar
              </Button>
            </div>
          </div>
        </Dialog>
      ) : (
        <ErrorMessage message={state.error} />
      )}
    </div>
  );
}
