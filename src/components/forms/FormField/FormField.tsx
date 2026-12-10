import type { InputHTMLAttributes } from "react";
import { classNames } from "@/lib/utils/class-names";
import styles from "./FormField.module.css";

export interface FormFieldProps extends Omit<InputHTMLAttributes<HTMLInputElement>, "id"> {
  /** Id del input; también enlaza la etiqueta y el mensaje de error. */
  id: string;
  label: string;
  /** Mensaje de error para el usuario. Si existe, el campo se marca como inválido. */
  error?: string | null;
}

export function FormField({
  id,
  label,
  error,
  className,
  required,
  ...inputProps
}: FormFieldProps) {
  const errorId = `${id}-error`;
  const hasError = Boolean(error);

  return (
    <div className={classNames(styles.field, className)}>
      <label htmlFor={id} className={styles.label}>
        {label}
        {required ? (
          <span className={styles.required} aria-hidden="true">
            {" "}
            *
          </span>
        ) : null}
      </label>
      <input
        id={id}
        required={required}
        aria-invalid={hasError || undefined}
        aria-describedby={hasError ? errorId : undefined}
        className={classNames(styles.input, hasError && styles.inputError)}
        {...inputProps}
      />
      {hasError ? (
        <p id={errorId} className={styles.error}>
          {error}
        </p>
      ) : null}
    </div>
  );
}
