import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { ActiveToggle } from "@/components/catalog/ActiveToggle";
import { SectionForm } from "@/components/catalog/SectionForm";
import { ServiceForm } from "@/components/catalog/ServiceForm";
import { PageHeader } from "@/components/layout/PageHeader";
import { DataTable, type DataTableColumn } from "@/components/tables/DataTable";
import { Card } from "@/components/ui/Card";
import { DialogButton } from "@/components/ui/DialogButton";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { formatPesos } from "@/lib/utils/format";
import { SECTION_ORDER_MAX, SERVICE_LEVEL_LABELS } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { getUserAccess, INACTIVE_USER_MESSAGE } from "@/services/permissions";
import { listCancellationReasons, type CancellationReason } from "@/services/motivos";
import { listSections, type ServiceSection } from "@/services/secciones";
import { listServices, type Service } from "@/services/servicios";
import {
  saveReasonAction,
  saveSectionAction,
  saveServiceAction,
  toggleReasonAction,
  toggleSectionAction,
  toggleServiceAction,
} from "./actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Catálogo · Chacho Barber Cloud",
};

/**
 * Secciones, servicios y motivos de cancelación: alta, edición y desactivación.
 * Solo administrador y encargado; a los demás, la base les rechaza cualquier cambio (0017).
 */
export default async function CatalogoPage() {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  const access = await getUserAccess(user.id);
  const canManage = access.ok && access.value.canManageCatalog;
  const [sections, services, reasons] = canManage
    ? await Promise.all([listSections(), listServices(), listCancellationReasons()])
    : [null, null, null];

  let content;
  if (!access.ok) {
    content = <Notice error={access.error.userMessage} />;
  } else if (!access.value.canManageCatalog) {
    content = (
      <Notice
        text={
          access.value.isActive
            ? "Solo el administrador y el encargado modifican el catálogo. Puedes consultarlo en Servicios."
            : INACTIVE_USER_MESSAGE
        }
      />
    );
  } else if (sections && !sections.ok) {
    content = <Notice error={sections.error.userMessage} />;
  } else if (services && !services.ok) {
    content = <Notice error={services.error.userMessage} />;
  } else if (reasons && !reasons.ok) {
    content = <Notice error={reasons.error.userMessage} />;
  } else if (sections?.ok && services?.ok && reasons?.ok) {
    content = (
      <>
        <SectionsCard sections={sections.value} services={services.value} />
        <ServicesCard sections={sections.value} services={services.value} />
        <ReasonsCard reasons={reasons.value} />
      </>
    );
  }

  return (
    <main className={styles.main}>
      <PageHeader
        title="Catálogo"
        description="Secciones, servicios, precios y motivos de cancelación. Lo que se desactiva deja de ofrecerse en la agenda."
        actions={
          <Link href="/inicio" className={styles.link}>
            Volver al inicio
          </Link>
        }
      />
      {content}
    </main>
  );
}

function Notice({ text, error }: { text?: string; error?: string }) {
  return (
    <Card>{error ? <ErrorMessage message={error} /> : <p className={styles.text}>{text}</p>}</Card>
  );
}

/** El orden que sigue al último, para proponerlo en un alta. */
function nextOrder(items: ReadonlyArray<{ sortOrder: number }>): number {
  return Math.min(SECTION_ORDER_MAX, Math.max(0, ...items.map((item) => item.sortOrder)) + 1);
}

function SectionsCard({
  sections,
  services,
}: {
  sections: ReadonlyArray<ServiceSection>;
  services: ReadonlyArray<Service>;
}) {
  const columns: DataTableColumn<ServiceSection>[] = [
    { key: "order", header: "Orden", render: (s) => s.sortOrder },
    { key: "name", header: "Sección", render: (s) => s.name },
    {
      key: "services",
      header: "Servicios activos",
      render: (s) => services.filter((v) => v.sectionId === s.id && v.isActive).length,
    },
    { key: "status", header: "Estado", render: (s) => (s.isActive ? "Activa" : "Inactiva") },
    {
      key: "actions",
      header: "Acciones",
      render: (s) => (
        <div className={styles.actions}>
          <DialogButton
            // Se cierra cuando llegan los datos guardados.
            key={s.updatedAt}
            label="Editar"
            ariaLabel={`Editar ${s.name}`}
            title="Editar sección"
            variant="secondary"
          >
            <SectionForm
              action={saveSectionAction}
              sectionId={s.id}
              initialValues={{ name: s.name, sortOrder: s.sortOrder }}
              submitLabel="Guardar cambios"
            />
          </DialogButton>
          <ActiveToggle
            id={s.id}
            name={s.name}
            isActive={s.isActive}
            action={toggleSectionAction}
          />
        </div>
      ),
    },
  ];

  return (
    <Card>
      <div className={styles.header}>
        <h2 className={styles.title}>Secciones</h2>
        <DialogButton key={sections.length} label="Nueva sección" title="Nueva sección">
          <SectionForm
            action={saveSectionAction}
            initialValues={{ name: "", sortOrder: nextOrder(sections) }}
            submitLabel="Crear sección"
          />
        </DialogButton>
      </div>
      <DataTable
        caption="Secciones del catálogo"
        columns={columns}
        rows={sections}
        getRowKey={(s) => s.id}
        emptyMessage="Todavía no hay secciones."
      />
      <p className={styles.hint}>
        Una sección con servicios activos no se puede desactivar. Una sección sin servicios activos
        no aparece en la agenda.
      </p>
    </Card>
  );
}

function ServicesCard({
  sections,
  services,
}: {
  sections: ReadonlyArray<ServiceSection>;
  services: ReadonlyArray<Service>;
}) {
  // Las secciones activas y, al editar, la del propio servicio aunque esté inactiva.
  const sectionOptions = (currentId?: string) =>
    sections
      .filter((s) => s.isActive || s.id === currentId)
      .map((s) => ({ value: s.id, label: s.isActive ? s.name : `${s.name} (inactiva)` }));

  const columns: DataTableColumn<Service>[] = [
    { key: "section", header: "Sección", render: (s) => s.sectionName },
    { key: "name", header: "Servicio", render: (s) => s.name },
    {
      key: "level",
      header: "Nivel",
      render: (s) => (s.level ? SERVICE_LEVEL_LABELS[s.level] : "—"),
    },
    { key: "price", header: "Precio", render: (s) => formatPesos(s.price) },
    { key: "duration", header: "Duración", render: (s) => `${s.durationMinutes} min` },
    { key: "status", header: "Estado", render: (s) => (s.isActive ? "Activo" : "Inactivo") },
    {
      key: "actions",
      header: "Acciones",
      render: (s) => (
        <div className={styles.actions}>
          <DialogButton
            key={s.updatedAt}
            label="Editar"
            ariaLabel={`Editar ${s.name}`}
            title="Editar servicio"
            variant="secondary"
          >
            <ServiceForm
              action={saveServiceAction}
              serviceId={s.id}
              sections={sectionOptions(s.sectionId)}
              initialValues={{
                name: s.name,
                sectionId: s.sectionId,
                level: s.level ?? "",
                price: String(s.price),
                durationMinutes: String(s.durationMinutes),
              }}
              submitLabel="Guardar cambios"
            />
          </DialogButton>
          <ActiveToggle
            id={s.id}
            name={s.name}
            isActive={s.isActive}
            action={toggleServiceAction}
          />
        </div>
      ),
    },
  ];

  return (
    <Card>
      <div className={styles.header}>
        <h2 className={styles.title}>Servicios</h2>
        <DialogButton key={services.length} label="Nuevo servicio" title="Nuevo servicio">
          <ServiceForm
            action={saveServiceAction}
            sections={sectionOptions()}
            initialValues={{ name: "", sectionId: "", level: "", price: "", durationMinutes: "" }}
            submitLabel="Crear servicio"
          />
        </DialogButton>
      </div>
      <DataTable
        caption="Servicios del catálogo"
        columns={columns}
        rows={services}
        getRowKey={(s) => s.id}
        emptyMessage="Todavía no hay servicios."
      />
      <p className={styles.hint}>
        Un precio nuevo aplica a las citas que se creen desde ahora; las ya hechas conservan el
        costo que se le informó al cliente.
      </p>
    </Card>
  );
}

function ReasonsCard({ reasons }: { reasons: ReadonlyArray<CancellationReason> }) {
  const columns: DataTableColumn<CancellationReason>[] = [
    { key: "order", header: "Orden", render: (r) => r.sortOrder },
    { key: "name", header: "Motivo", render: (r) => r.name },
    { key: "note", header: "Nota", render: (r) => (r.requiresNote ? "Obligatoria" : "Opcional") },
    { key: "status", header: "Estado", render: (r) => (r.isActive ? "Activo" : "Inactivo") },
    {
      key: "actions",
      header: "Acciones",
      render: (r) => (
        <div className={styles.actions}>
          <DialogButton
            key={r.updatedAt}
            label="Editar"
            ariaLabel={`Editar ${r.name}`}
            title="Editar motivo"
            variant="secondary"
          >
            <SectionForm
              action={saveReasonAction}
              sectionId={r.id}
              initialValues={{ name: r.name, sortOrder: r.sortOrder }}
              submitLabel="Guardar cambios"
            />
          </DialogButton>
          <ActiveToggle id={r.id} name={r.name} isActive={r.isActive} action={toggleReasonAction} />
        </div>
      ),
    },
  ];

  return (
    <Card>
      <div className={styles.header}>
        <h2 className={styles.title}>Motivos de cancelación</h2>
        <DialogButton key={reasons.length} label="Nuevo motivo" title="Nuevo motivo">
          <SectionForm
            action={saveReasonAction}
            initialValues={{ name: "", sortOrder: nextOrder(reasons) }}
            submitLabel="Crear motivo"
          />
        </DialogButton>
      </div>
      <DataTable
        caption="Motivos de cancelación"
        columns={columns}
        rows={reasons}
        getRowKey={(r) => r.id}
        emptyMessage="Todavía no hay motivos."
      />
      <p className={styles.hint}>
        Toda cancelación pide un motivo activo. Las citas ya canceladas conservan el suyo, con el
        nombre que tenga ahora.
      </p>
    </Card>
  );
}
