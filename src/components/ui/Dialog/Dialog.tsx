"use client";

import { useId, useLayoutEffect, useRef, type ReactNode } from "react";
import styles from "./Dialog.module.css";

export interface DialogProps {
  title: string;
  /** Se llama al cerrar con el botón o con Escape. Quien la usa deja de mostrarla. */
  onClose: () => void;
  children: ReactNode;
}

/**
 * Ventana emergente sobre el <dialog> del navegador: atrapa el foco, se cierra
 * con Escape y puede abrirse sobre otra. Se abre al montarse, así que lo
 * capturado se descarta al cerrarla. Un clic fuera NO la cierra, para no perder
 * la captura por accidente.
 *
 * No la pongas dentro de un <form>: HTML no permite formularios anidados.
 */
export function Dialog({ title, onClose, children }: DialogProps) {
  const ref = useRef<HTMLDialogElement>(null);
  const titleId = useId();

  useLayoutEffect(() => {
    const dialog = ref.current;
    dialog?.showModal();
    // close() regresa el foco al botón que la abrió.
    return () => dialog?.close();
  }, []);

  return (
    <dialog
      ref={ref}
      aria-labelledby={titleId}
      className={styles.dialog}
      onClose={(event) => {
        // En React, "close" también llega aquí desde una ventana interior.
        if (!event.currentTarget.open) onClose();
      }}
    >
      <h2 id={titleId} className={styles.title}>
        {title}
      </h2>
      {children}
      {/* Al final para que el foco inicial quede en el primer campo. */}
      <button
        type="button"
        aria-label="Cerrar"
        className={styles.close}
        onClick={() => ref.current?.close()}
      >
        ✕
      </button>
    </dialog>
  );
}
