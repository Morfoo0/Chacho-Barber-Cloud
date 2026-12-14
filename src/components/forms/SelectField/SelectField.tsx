import type { SelectHTMLAttributes } from "react";
import { classNames } from "@/lib/utils/class-names";
import styles from "./SelectField.module.css";

export interface SelectOption {
  value: string;
  label: string;
}

export interface SelectFieldProps extends Omit<SelectHTMLAttributes<HTMLSelectElement>, "id"> {
  /** Id del select; también enlaza la etiqueta y el mensaje de error. */
  id: string;
  label: string;
  options: ReadonlyArray<SelectOption>;
  /** Primera opción, sin valor (p. ej. "Elige un barbero"). */
  placeholder?: string;
  /** Mensaje de error para el usuario. Si existe, el campo se marca como inválido. */
  error?: string | null;
}

/** Lista desplegable con etiqueta y error, equivalente a FormField. */
export function SelectField({
  id,
  label,
  options,
  placeholder,
  error,
  className,
  required,
  ...selectProps
}: SelectFieldProps) {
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
      <select
        id={id}
        required={required}
        aria-invalid={hasError || undefined}
        aria-describedby={hasError ? errorId : undefined}
        className={classNames(styles.select, hasError && styles.selectError)}
        {...selectProps}
      >
        {placeholder !== undefined ? <option value="">{placeholder}</option> : null}
        {options.map((option) => (
          <option key={option.value} value={option.value}>
            {option.label}
          </option>
        ))}
      </select>
      {hasError ? (
        <p id={errorId} className={styles.error}>
          {error}
        </p>
      ) : null}
    </div>
  );
}
