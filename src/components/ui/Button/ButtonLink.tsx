import type { ComponentProps } from "react";
import Link from "next/link";
import { classNames } from "@/lib/utils/class-names";
import type { ButtonVariant } from "./Button";
import styles from "./Button.module.css";

export interface ButtonLinkProps extends ComponentProps<typeof Link> {
  variant?: ButtonVariant;
}

/** Enlace con la apariencia de un botón, para navegar a otra pantalla. */
export function ButtonLink({ variant = "primary", className, ...props }: ButtonLinkProps) {
  return <Link className={classNames(styles.button, styles[variant], className)} {...props} />;
}
