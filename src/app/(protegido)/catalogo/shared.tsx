import type { ReactNode } from "react";
import Link from "next/link";
import { redirect } from "next/navigation";
import { PageHeader } from "@/components/layout/PageHeader";
import { Card } from "@/components/ui/Card";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { Icon } from "@/components/ui/Icon";
import type { Result } from "@/lib/utils/errors";
import { SECTION_ORDER_MAX } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { getUserAccess, INACTIVE_USER_MESSAGE } from "@/services/permissions";
import styles from "./page.module.css";

/** Piezas que comparten /catalogo y sus vistas de administración. */

export function Notice({ text, error }: { text?: string; error?: string }) {
  return (
    <Card>{error ? <ErrorMessage message={error} /> : <p className={styles.text}>{text}</p>}</Card>
  );
}

/**
 * Nulo si la persona puede administrar el catálogo; si no, el aviso que se
 * muestra en lugar del contenido. Solo experiencia: la base rechaza lo demás (0017).
 */
export async function catalogDenial(): Promise<ReactNode | null> {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }
  const access = await getUserAccess(user.id);
  if (!access.ok) return <Notice error={access.error.userMessage} />;
  if (access.value.canManageCatalog) return null;
  return (
    <Notice
      text={
        access.value.isActive
          ? "Solo el administrador y el encargado modifican el catálogo. Puedes consultarlo en Servicios."
          : INACTIVE_USER_MESSAGE
      }
    />
  );
}

/** El aviso del primer resultado que falló, o nulo si todos salieron bien. */
export function firstFailure(...results: ReadonlyArray<Result<unknown>>): ReactNode | null {
  const failed = results.find((result) => !result.ok);
  return failed && !failed.ok ? <Notice error={failed.error.userMessage} /> : null;
}

/** El orden que sigue al último, para proponerlo en un alta. */
export function nextOrder(items: ReadonlyArray<{ sortOrder: number }>): number {
  return Math.min(SECTION_ORDER_MAX, Math.max(0, ...items.map((item) => item.sortOrder)) + 1);
}

/** Marco de una vista de administración: regreso al catálogo, título y contenido. */
export function AdminView({
  title,
  description,
  children,
}: {
  title: string;
  description: string;
  children: ReactNode;
}) {
  return (
    <main className={styles.main}>
      <Link href="/catalogo" className={styles.back}>
        <Icon name="chevronLeft" />
        Catálogo
      </Link>
      <PageHeader title={title} description={description} />
      {children}
    </main>
  );
}
