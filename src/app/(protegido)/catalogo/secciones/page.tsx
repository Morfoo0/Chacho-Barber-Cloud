import type { Metadata } from "next";
import { ActiveToggle } from "@/components/catalog/ActiveToggle";
import { SectionForm } from "@/components/catalog/SectionForm";
import { DataTable, type DataTableColumn } from "@/components/tables/DataTable";
import { DialogButton } from "@/components/ui/DialogButton";
import { StatusBadge } from "@/components/ui/StatusBadge";
import { listSections, type ServiceSection } from "@/services/secciones";
import { listServices } from "@/services/servicios";
import { saveSectionAction, toggleSectionAction } from "../actions";
import { AdminView, catalogDenial, firstFailure, nextOrder } from "../shared";
import styles from "../page.module.css";

export const metadata: Metadata = {
  title: "Secciones · Chacho Barber Cloud",
};

/** Secciones del catálogo: alta, edición y desactivación. Nada se borra. */
export default async function SeccionesPage() {
  return (
    <AdminView
      title="Secciones"
      description="Una sección con servicios activos no se puede desactivar. Una sección sin servicios activos no aparece en la agenda."
    >
      {(await catalogDenial()) ?? <Sections />}
    </AdminView>
  );
}

async function Sections() {
  const [sections, services] = await Promise.all([listSections(), listServices()]);
  if (!sections.ok || !services.ok) return firstFailure(sections, services);

  const columns: DataTableColumn<ServiceSection>[] = [
    { key: "order", header: "Orden", render: (s) => s.sortOrder },
    { key: "name", header: "Sección", render: (s) => s.name },
    {
      key: "services",
      header: "Servicios activos",
      render: (s) => services.value.filter((v) => v.sectionId === s.id && v.isActive).length,
    },
    {
      key: "status",
      header: "Estado",
      render: (s) => <StatusBadge isActive={s.isActive} feminine />,
    },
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
    <>
      <div className={styles.header}>
        <DialogButton key={sections.value.length} label="Nueva sección" title="Nueva sección">
          <SectionForm
            action={saveSectionAction}
            initialValues={{ name: "", sortOrder: nextOrder(sections.value) }}
            submitLabel="Crear sección"
          />
        </DialogButton>
      </div>
      <DataTable
        hairline
        caption="Secciones del catálogo"
        columns={columns}
        rows={sections.value}
        getRowKey={(s) => s.id}
        emptyMessage="Todavía no hay secciones."
      />
    </>
  );
}
