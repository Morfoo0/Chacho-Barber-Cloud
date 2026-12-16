import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { LoginForm } from "@/components/forms/LoginForm";
import { PageHeader } from "@/components/layout/PageHeader";
import { Card } from "@/components/ui/Card";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { getCurrentUser, INACTIVE_ACCOUNT_MESSAGE } from "@/services/auth";
import { signIn } from "./actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Iniciar sesión · Chacho Barber Cloud",
};

export default async function LoginPage({
  searchParams,
}: {
  searchParams: Promise<{ [key: string]: string | string[] | undefined }>;
}) {
  // Si ya hay sesión, no tiene caso mostrar el formulario.
  if (await getCurrentUser()) {
    redirect("/agenda");
  }

  // src/proxy.ts cerró la sesión de un usuario desactivado (0018).
  const { motivo } = await searchParams;
  const inactive = motivo === "inactivo";

  return (
    <main className={styles.main}>
      <PageHeader
        title="Iniciar sesión"
        description="Acceso para el equipo de El Chacho Barber Spa."
      />
      <Card>
        {inactive ? (
          <div className={styles.notice}>
            <ErrorMessage message={INACTIVE_ACCOUNT_MESSAGE} />
          </div>
        ) : null}
        <LoginForm action={signIn} />
      </Card>
      <p className={styles.note}>
        ¿No tienes cuenta? Pídela al administrador. No hay registro en línea.
      </p>
    </main>
  );
}
