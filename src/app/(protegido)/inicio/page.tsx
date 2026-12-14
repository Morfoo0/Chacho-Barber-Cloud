import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { PageHeader } from "@/components/layout/PageHeader";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { getCurrentUser } from "@/services/auth";
import {
  getUserAccess,
  INACTIVE_USER_MESSAGE,
  ROLE_LABELS,
  type UserAccess,
} from "@/services/permissions";
import { signOut } from "../actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Inicio · Chacho Barber Cloud",
};

/**
 * Acciones que se muestran según los permisos. Solo es experiencia: si una
 * acción no aparece, la base de datos tampoco la permite (y aunque apareciera
 * por error, la base la rechazaría). Los módulos llegan en sprints siguientes.
 */
const ACTIONS: ReadonlyArray<{ label: string; allowed: (access: UserAccess) => boolean }> = [
  { label: "Crear citas", allowed: (a) => a.canCreateAppointments },
  { label: "Modificar citas", allowed: (a) => a.canModifyAppointments },
  { label: "Cancelar tus propias citas", allowed: (a) => a.canCancelOwnAppointments },
  { label: "Administrar secciones, servicios y precios", allowed: (a) => a.canManageCatalog },
  { label: "Abrir tu turno de caja", allowed: (a) => a.canOpenShift },
  { label: "Operar la caja (cobros, movimientos, cierre)", allowed: (a) => a.canOperateCash },
];

/** Módulos disponibles. Mismo criterio: solo experiencia. */
const MODULES: ReadonlyArray<{
  href: string;
  label: string;
  allowed: (access: UserAccess) => boolean;
}> = [
  { href: "/agenda", label: "Agenda", allowed: (a) => a.canViewAgenda },
  { href: "/clientes", label: "Clientes", allowed: (a) => a.canViewCustomers },
  { href: "/servicios", label: "Servicios", allowed: (a) => a.canViewServices },
  { href: "/catalogo", label: "Catálogo", allowed: (a) => a.canManageCatalog },
];

/** Pantalla de inicio: sesión, permisos y módulos disponibles. */
export default async function InicioPage() {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  const access = await getUserAccess(user.id);
  const actions = access.ok ? ACTIONS.filter((action) => action.allowed(access.value)) : [];
  const modules = access.ok ? MODULES.filter((module) => module.allowed(access.value)) : [];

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
      {modules.length > 0 ? (
        <Card>
          <h2 className={styles.title}>Módulos</h2>
          <ul className={styles.list}>
            {modules.map((module) => (
              <li key={module.href}>
                <Link href={module.href}>{module.label}</Link>
              </li>
            ))}
          </ul>
        </Card>
      ) : null}
      <Card>
        <h2 className={styles.title}>Tu acceso</h2>
        {access.ok && !access.value.isActive ? (
          <ErrorMessage message={INACTIVE_USER_MESSAGE} />
        ) : access.ok ? (
          <>
            <p className={styles.text}>
              Roles:{" "}
              {access.value.roles.length > 0
                ? access.value.roles.map((role) => ROLE_LABELS[role]).join(", ")
                : "sin rol asignado. Pide al administrador que te asigne uno."}
            </p>
            {access.value.roles.includes("cashier") && (
              <p className={styles.text}>
                Turno de caja: {access.value.isCashierOnShift ? "abierto" : "sin turno abierto"}.
              </p>
            )}
            {actions.length > 0 ? (
              <ul className={styles.list}>
                {actions.map((action) => (
                  <li key={action.label}>{action.label}</li>
                ))}
              </ul>
            ) : (
              <p className={styles.text}>Por ahora no tienes acciones disponibles.</p>
            )}
          </>
        ) : (
          <ErrorMessage message={access.error.userMessage} />
        )}
      </Card>
    </main>
  );
}
