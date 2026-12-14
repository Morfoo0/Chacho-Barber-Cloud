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
import { listSections } from "@/services/secciones";
import { listServices, type Service } from "@/services/servicios";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Servicios · Chacho Barber Cloud",
};

const COLUMNS: ReadonlyArray<DataTableColumn<Service>> = [
  { key: "name", header: "Servicio", render: (s) => s.name },
  { key: "level", header: "Nivel", render: (s) => (s.level ? SERVICE_LEVEL_LABELS[s.level] : "—") },
  { key: "price", header: "Precio", render: (s) => formatPesos(s.price) },
  { key: "duration", header: "Duración", render: (s) => `${s.durationMinutes} min` },
  { key: "status", header: "Estado", render: (s) => (s.isActive ? "Activo" : "Inactivo") },
];

/** Catálogo por secciones, solo lectura, para todo el personal. Se modifica en /catalogo. */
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
        description="Catálogo de servicios y precios vigentes. Solo lectura."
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
              ? "No tienes acceso al catálogo: tu usuario no tiene ningún rol asignado."
              : INACTIVE_USER_MESSAGE}
          </p>
        ) : (
          <ServicesBySection canManage={access.value.canManageCatalog} />
        )}
      </Card>
    </main>
  );
}

async function ServicesBySection({ canManage }: { canManage: boolean }) {
  const [sections, services] = await Promise.all([listSections(), listServices()]);
  if (!sections.ok) return <ErrorMessage message={sections.error.userMessage} />;
  if (!services.ok) return <ErrorMessage message={services.error.userMessage} />;

  return (
    <div className={styles.sections}>
      {sections.value.map((section) => (
        <section key={section.id} aria-labelledby={`seccion-${section.id}`}>
          <h2 id={`seccion-${section.id}`} className={styles.title}>
            {section.name}
            {section.isActive ? null : " (inactiva)"}
          </h2>
          <DataTable
            caption={`Servicios de ${section.name}`}
            columns={COLUMNS}
            rows={services.value.filter((service) => service.sectionId === section.id)}
            getRowKey={(s) => s.id}
            emptyMessage="Todavía no hay servicios en esta sección."
          />
        </section>
      ))}
      {sections.value.length === 0 ? (
        <p className={styles.text}>No hay secciones en el catálogo.</p>
      ) : null}
      <p className={styles.hint}>
        {canManage ? (
          <Link href="/catalogo" className={styles.link}>
            Modificar el catálogo
          </Link>
        ) : (
          "Los precios y servicios los cambian el administrador y el encargado."
        )}
      </p>
    </div>
  );
}
