import { classNames } from "@/lib/utils/class-names";
import styles from "./StatusBadge.module.css";

export interface StatusBadgeProps {
  isActive: boolean;
  /** Para concordar con el sustantivo: "Activa" / "Inactiva". */
  feminine?: boolean;
}

/** Estado de un registro: activo en color de éxito; inactivo en neutro (no es un error). */
export function StatusBadge({ isActive, feminine = false }: StatusBadgeProps) {
  const ending = feminine ? "a" : "o";
  return (
    <span className={classNames(styles.badge, isActive ? styles.active : styles.inactive)}>
      {isActive ? `Activ${ending}` : `Inactiv${ending}`}
    </span>
  );
}
