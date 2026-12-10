"use client"; // Los error boundaries deben ser Client Components.

import { useEffect } from "react";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import styles from "./error.module.css";

interface ErrorPageProps {
  error: unknown;
  retry: () => void;
}

/**
 * Pantalla para errores inesperados en tiempo de ejecución.
 * Nunca muestra el mensaje técnico: en producción Next.js ya lo oculta y aquí
 * solo se muestra el identificador (`digest`) para buscarlo en los logs.
 */
export default function ErrorPage({ error, retry }: ErrorPageProps) {
  useEffect(() => {
    console.error(error);
  }, [error]);

  const digest =
    error instanceof Error && "digest" in error && typeof error.digest === "string"
      ? error.digest
      : undefined;

  return (
    <main className={styles.main}>
      <Card className={styles.card}>
        <h1 className={styles.title}>Algo salió mal</h1>
        <p className={styles.text}>
          Ocurrió un error inesperado. Inténtalo de nuevo y, si el problema continúa, avisa al
          administrador.
        </p>
        {digest ? (
          <p className={styles.reference}>
            Referencia del error: <code>{digest}</code>
          </p>
        ) : null}
        <Button onClick={() => retry()}>Intentar de nuevo</Button>
      </Card>
    </main>
  );
}
