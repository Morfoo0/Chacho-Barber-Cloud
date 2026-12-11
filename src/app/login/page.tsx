import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { LoginForm } from "@/components/forms/LoginForm";
import { PageHeader } from "@/components/layout/PageHeader";
import { Card } from "@/components/ui/Card";
import { getCurrentUser } from "@/services/auth";
import { signIn } from "./actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Iniciar sesión · Chacho Barber Cloud",
};

export default async function LoginPage() {
  // Si ya hay sesión, no tiene caso mostrar el formulario.
  if (await getCurrentUser()) {
    redirect("/inicio");
  }

  return (
    <main className={styles.main}>
      <PageHeader
        title="Iniciar sesión"
        description="Acceso para el equipo de El Chacho Barber Spa."
      />
      <Card>
        <LoginForm action={signIn} />
      </Card>
      <p className={styles.note}>
        ¿No tienes cuenta? Pídela al administrador. No hay registro en línea.
      </p>
    </main>
  );
}
