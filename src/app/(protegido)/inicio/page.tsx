import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { PageHeader } from "@/components/layout/PageHeader";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { getCurrentUser } from "@/services/auth";
import { signOut } from "../actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Inicio · Chacho Barber Cloud",
};

/** Pantalla provisional para comprobar la sesión. Sin funciones de negocio. */
export default async function InicioPage() {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  return (
    <main className={styles.main}>
      <PageHeader
        title="Inicio"
        description="Chacho Barber Cloud. Los módulos del sistema se agregarán en los siguientes sprints."
        actions={
          <form action={signOut}>
            <Button type="submit" variant="secondary">
              Cerrar sesión
            </Button>
          </form>
        }
      />
      <Card>
        <p className={styles.text}>
          Sesión iniciada como <strong>{user.email ?? "usuario sin correo"}</strong>.
        </p>
      </Card>
    </main>
  );
}
