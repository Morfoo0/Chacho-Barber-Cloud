"use client";

import { startTransition, useActionState, useId, useState, type FormEvent } from "react";
import { FormField } from "@/components/forms/FormField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import {
  BARBER_DISPLAY_NAME_MAX_LENGTH,
  USER_ROLE_CODES,
  USER_ROLE_LABELS,
  type UserRoleCode,
  type UserRolesFieldErrors,
} from "@/lib/validations";
import styles from "./UserRolesForm.module.css";

export interface UserRolesFormState {
  /** Mensaje general (permiso, último administrador, red), seguro para el usuario. */
  error: string | null;
  fieldErrors: UserRolesFieldErrors;
}

export interface UserRolesFormProps {
  /** Server Action que valida y guarda; recibe "id", "roles" (varios) y "barberDisplayName". */
  action: (state: UserRolesFormState, formData: FormData) => Promise<UserRolesFormState>;
  userId: string;
  roles: ReadonlyArray<UserRoleCode>;
  /** Nombre que se propone para la agenda: el de su ficha o, si no tiene, el suyo. */
  barberDisplayName: string;
  /**
   * Por qué no se le puede quitar el rol de administrador (es la persona de la
   * sesión o el último administrador activo); nulo si se puede. La base lo
   * impide de todos modos (0018).
   */
  lockedAdminReason: string | null;
}

const ROLE_HINTS: Readonly<Record<UserRoleCode, string>> = {
  admin: "Todo, incluidos usuarios y roles.",
  manager: "Catálogo y motivos; consulta agenda y clientes.",
  cashier: "Caja, citas y clientes durante su turno.",
  barber: "Su agenda; aparece como barbero en la agenda.",
};

/**
 * Roles de un usuario: Administrador, Encargado, Cajero y Barbero (puede tener
 * varios). Al marcar Barbero se pide el nombre que se muestra en la agenda.
 */
export function UserRolesForm({
  action,
  userId,
  roles,
  barberDisplayName,
  lockedAdminReason,
}: UserRolesFormProps) {
  const [state, formAction, pending] = useActionState(action, { error: null, fieldErrors: {} });
  const [isBarber, setIsBarber] = useState(roles.includes("barber"));
  const baseId = useId();
  const adminLocked = lockedAdminReason !== null && roles.includes("admin");

  // Con onSubmit React no reinicia el formulario: si hay un error, lo marcado se conserva.
  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formData = new FormData(event.currentTarget);
    startTransition(() => formAction(formData));
  }

  return (
    <form onSubmit={handleSubmit} noValidate className={styles.form}>
      <input type="hidden" name="id" value={userId} />
      {/* Una casilla deshabilitada no se envía: el rol que no se puede quitar va oculto. */}
      {adminLocked ? <input type="hidden" name="roles" value="admin" /> : null}
      <ErrorMessage message={state.error} />

      <fieldset
        className={styles.fieldset}
        aria-describedby={state.fieldErrors.roles ? `${baseId}-roles-error` : undefined}
      >
        <legend className={styles.legend}>Roles</legend>
        <p className={styles.hint}>Puede tener varios. Sin ningún rol no verá ningún módulo.</p>
        <ul className={styles.options}>
          {USER_ROLE_CODES.map((code) => {
            const id = `${baseId}-${code}`;
            const locked = code === "admin" && adminLocked;
            return (
              <li key={code} className={styles.option}>
                <input
                  id={id}
                  type="checkbox"
                  name="roles"
                  value={code}
                  defaultChecked={roles.includes(code)}
                  disabled={locked}
                  aria-describedby={`${id}-hint`}
                  className={styles.checkbox}
                  onChange={
                    code === "barber" ? (event) => setIsBarber(event.target.checked) : undefined
                  }
                />
                <div className={styles.optionText}>
                  <label htmlFor={id} className={styles.optionLabel}>
                    {USER_ROLE_LABELS[code]}
                  </label>
                  <span id={`${id}-hint`} className={styles.optionHint}>
                    {locked ? lockedAdminReason : ROLE_HINTS[code]}
                  </span>
                </div>
              </li>
            );
          })}
        </ul>
        {state.fieldErrors.roles ? (
          <p id={`${baseId}-roles-error`} className={styles.error}>
            {state.fieldErrors.roles}
          </p>
        ) : null}
      </fieldset>

      {isBarber ? (
        <FormField
          id={`${baseId}-barberDisplayName`}
          name="barberDisplayName"
          label="Nombre en la agenda"
          autoComplete="off"
          required
          maxLength={BARBER_DISPLAY_NAME_MAX_LENGTH}
          defaultValue={barberDisplayName}
          error={state.fieldErrors.barberDisplayName}
        />
      ) : (
        <p className={styles.hint}>
          {roles.includes("barber")
            ? "Al quitar Barbero, su ficha se desactiva y deja de aparecer en la agenda. Sus citas se conservan."
            : "Al marcar Barbero se crea su ficha para la agenda."}
        </p>
      )}

      <div>
        <Button type="submit" disabled={pending}>
          {pending ? "Guardando…" : "Guardar roles"}
        </Button>
      </div>
    </form>
  );
}
