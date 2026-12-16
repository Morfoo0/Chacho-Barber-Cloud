import type { Metadata } from "next";
import { ActiveToggle } from "@/components/catalog/ActiveToggle";
import { ServiceForm } from "@/components/catalog/ServiceForm";
import { DataTable, type DataTableColumn } from "@/components/tables/DataTable";
import { DialogButton } from "@/components/ui/DialogButton";
import { StatusBadge } from "@/components/ui/StatusBadge";
import { formatPesos } from "@/lib/utils/format";
import { SERVICE_LEVEL_LABELS } from "@/lib/validations";
import { listSections } from "@/services/secciones";
import { listServices, type Service } from "@/services/servicios";
import { saveServiceAction, toggleServiceAction } from "../actions";
import { AdminView, catalogDenial, firstFailure } from "../shared";
import styles from "../page.module.css";

export const metadata: Metadata = {
  title: "Servicios del catálogo · Chacho Barber Cloud",
};

/** Servicios del catálogo: alta, edición (también del precio) y desactivación. Nada se borra. */
export default async function ServiciosCatalogoPage() {
  return (
    <AdminView
      title="Servicios"
      description="Un precio nuevo aplica a las citas que se creen desde ahora; las ya hechas conservan el costo que se le informó al cliente."
    >
      {(await catalogDenial()) ?? <Services />}
    </AdminView>
  );
}

async function Services() {
  const [sections, services] = await Promise.all([listSections(), listServices()]);
  if (!sections.ok || !services.ok) return firstFailure(sections, services);

  // Las secciones activas y, al editar, la del propio servicio aunque esté inactiva.
  const sectionOptions = (currentId?: string) =>
    sections.value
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
    { key: "status", header: "Estado", render: (s) => <StatusBadge isActive={s.isActive} /> },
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
    <>
      <div className={styles.header}>
        <DialogButton key={services.value.length} label="Nuevo servicio" title="Nuevo servicio">
          <ServiceForm
            action={saveServiceAction}
            sections={sectionOptions()}
            initialValues={{ name: "", sectionId: "", level: "", price: "", durationMinutes: "" }}
            submitLabel="Crear servicio"
          />
        </DialogButton>
      </div>
      <DataTable
        hairline
        caption="Servicios del catálogo"
        columns={columns}
        rows={services.value}
        getRowKey={(s) => s.id}
        emptyMessage="Todavía no hay servicios."
      />
    </>
  );
}
