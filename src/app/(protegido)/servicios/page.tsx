import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { PageHeader } from "@/components/layout/PageHeader";
import { DataTable, type DataTableColumn } from "@/components/tables/DataTable";
import { Card } from "@/components/ui/Card";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { formatPesos } from "@/lib/utils/format";
import { SERVICE_LEVEL_LABELS } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { getUserAccess, INACTIVE_USER_MESSAGE } from "@/services/permissions";
import { listServices, type Service } from "@/services/servicios";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Servicios · Chacho Barber Cloud",
};

const COLUMNS: ReadonlyArray<DataTableColumn<Service>> = [
  { key: "name", header: "Servicio", render: (s) => s.name },
  { key: "level", header: "Nivel", render: (s) => SERVICE_LEVEL_LABELS[s.level] },
  { key: "price", header: "Precio", render: (s) => formatPesos(s.price) },
  { key: "duration", header: "Duración", render: (s) => `${s.durationMinutes} min` },
  { key: "status", header: "Estado", render: (s) => (s.isActive ? "Activo" : "Inactivo") },
];

/** Catálogo de servicios, solo lectura. Cambiar precios depende de P30. */
export default async function ServiciosPage() {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  const access = await getUserAccess(user.id);

  return (
    <main className={styles.main}>
      <PageHeader
        title="Servicios"
        description="Catálogo de cortes y precios vigentes. Solo lectura."
        actions={
          <Link href="/inicio" className={styles.link}>
            Volver al inicio
          </Link>
        }
      />
      <Card>
        {!access.ok ? (
          <ErrorMessage message={access.error.userMessage} />
        ) : !access.value.canViewServices ? (
          <p className={styles.text}>
            {access.value.isActive
              ? "No tienes acceso al catálogo. Lo tienen los barberos, el cajero con turno abierto y el administrador."
              : INACTIVE_USER_MESSAGE}
          </p>
        ) : (
          <ServicesTable />
        )}
      </Card>
    </main>
  );
}

async function ServicesTable() {
  const result = await listServices();
  if (!result.ok) {
    return <ErrorMessage message={result.error.userMessage} />;
  }
  return (
    <>
      <DataTable
        caption="Catálogo de servicios"
        columns={COLUMNS}
        rows={result.value}
        getRowKey={(s) => s.id}
        emptyMessage="No hay servicios en el catálogo."
      />
      <p className={styles.hint}>
        Los precios se cambiarán desde el sistema cuando se definan los permisos de administración.
      </p>
    </>
  );
}
