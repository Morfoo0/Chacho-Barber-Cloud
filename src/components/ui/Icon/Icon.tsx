import type { ReactNode } from "react";
import { classNames } from "@/lib/utils/class-names";
import styles from "./Icon.module.css";

/** Trazos de Tabler Icons (outline, licencia MIT), copiados para no instalar la librería. */
const PATHS = {
  category: (
    <>
      <path d="M4 4h6v6h-6l0 -6" />
      <path d="M14 4h6v6h-6l0 -6" />
      <path d="M4 14h6v6h-6l0 -6" />
      <path d="M14 17a3 3 0 1 0 6 0a3 3 0 1 0 -6 0" />
    </>
  ),
  scissors: (
    <>
      <path d="M3 7a3 3 0 1 0 6 0a3 3 0 1 0 -6 0" />
      <path d="M3 17a3 3 0 1 0 6 0a3 3 0 1 0 -6 0" />
      <path d="M8.6 8.6l10.4 10.4" />
      <path d="M8.6 15.4l10.4 -10.4" />
    </>
  ),
  ban: (
    <>
      <path d="M3 12a9 9 0 1 0 18 0a9 9 0 1 0 -18 0" />
      <path d="M5.7 5.7l12.6 12.6" />
    </>
  ),
  plus: (
    <>
      <path d="M12 5l0 14" />
      <path d="M5 12l14 0" />
    </>
  ),
  chevronLeft: <path d="M15 6l-6 6l6 6" />,
} satisfies Record<string, ReactNode>;

export type IconName = keyof typeof PATHS;

export interface IconProps {
  name: IconName;
  className?: string;
}

/** Icono decorativo: el texto de al lado dice lo mismo. Un botón de solo icono necesita `aria-label`. */
export function Icon({ name, className }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={2}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      focusable="false"
      className={classNames(styles.icon, className)}
    >
      {PATHS[name]}
    </svg>
  );
}
