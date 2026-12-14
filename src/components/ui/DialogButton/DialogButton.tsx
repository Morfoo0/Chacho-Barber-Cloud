"use client";

import { useState, type ReactNode } from "react";
import { Button, type ButtonVariant } from "@/components/ui/Button";
import { Dialog } from "@/components/ui/Dialog";

export interface DialogButtonProps {
  label: string;
  /** Nombre accesible, si la etiqueta no basta por sí sola (p. ej. "Editar Corte grande"). */
  ariaLabel?: string;
  title: string;
  variant?: ButtonVariant;
  /** Contenido de la ventana. Solo se monta mientras está abierta. */
  children: ReactNode;
}

/**
 * Botón que abre una ventana emergente. Para cerrarla después de guardar, dale
 * una `key` que cambie con los datos guardados (p. ej. `updatedAt`).
 */
export function DialogButton({ label, ariaLabel, title, variant, children }: DialogButtonProps) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <Button variant={variant} aria-label={ariaLabel} onClick={() => setOpen(true)}>
        {label}
      </Button>
      {open ? (
        <Dialog title={title} onClose={() => setOpen(false)}>
          {children}
        </Dialog>
      ) : null}
    </>
  );
}
