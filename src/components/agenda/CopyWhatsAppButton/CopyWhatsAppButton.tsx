"use client";

import { useState } from "react";
import { Button } from "@/components/ui/Button";
import styles from "./CopyWhatsAppButton.module.css";

export interface CopyWhatsAppButtonProps {
  /** Texto ya armado (ver buildAppointmentMessage). */
  message: string;
}

/** Muestra el texto para WhatsApp y lo copia. No envía nada. */
export function CopyWhatsAppButton({ message }: CopyWhatsAppButtonProps) {
  // Se guarda el texto copiado: si la cita cambia, el aviso deja de aplicar.
  const [copied, setCopied] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);

  async function copy() {
    try {
      await navigator.clipboard.writeText(message);
      setCopied(message);
      setFailed(false);
    } catch {
      setFailed(true);
    }
  }

  return (
    <div className={styles.container}>
      <pre className={styles.message}>{message}</pre>
      <div className={styles.actions}>
        <Button variant="secondary" onClick={copy}>
          Copiar texto para WhatsApp
        </Button>
        <span role="status" className={styles.status}>
          {failed
            ? "No se pudo copiar. Selecciona el texto y cópialo a mano."
            : copied === message
              ? "Copiado. Pégalo en WhatsApp."
              : ""}
        </span>
      </div>
    </div>
  );
}
