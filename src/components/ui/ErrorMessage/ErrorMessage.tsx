import { classNames } from "@/lib/utils/class-names";
import styles from "./ErrorMessage.module.css";

export interface ErrorMessageProps {
  /** Mensaje para el usuario. Si está vacío, no se renderiza nada. */
  message?: string | null;
  id?: string;
  className?: string;
}

/**
 * Muestra un mensaje de error para el usuario.
 * Recibe solo texto seguro (p. ej. `AppError.userMessage`), nunca detalles técnicos.
 */
export function ErrorMessage({ message, id, className }: ErrorMessageProps) {
  if (!message) return null;

  return (
    <p id={id} role="alert" className={classNames(styles.error, className)}>
      {message}
    </p>
  );
}
