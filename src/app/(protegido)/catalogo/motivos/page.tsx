import type { Metadata } from "next";
import { ActiveToggle } from "@/components/catalog/ActiveToggle";
import { SectionForm } from "@/components/catalog/SectionForm";
import { DataTable, type DataTableColumn } from "@/components/tables/DataTable";
import { DialogButton } from "@/components/ui/DialogButton";
import { StatusBadge } from "@/components/ui/StatusBadge";
import { listCancellationReasons, type CancellationReason } from "@/services/motivos";
import { saveReasonAction, toggleReasonAction } from "../actions";
import { AdminView, catalogDenial, firstFailure, nextOrder } from "../shared";
import styles from "../page.module.css";

export const metadata: Metadata = {
  title: "Motivos de cancelación · Chacho Barber Cloud",
};

/** Motivos de cancelación: alta, edición y desactivación. Nada se borra. */
export default async function MotivosPage() {
  return (
    <AdminView
      title="Motivos de cancelación"
      description="Toda cancelación pide un motivo activo. Las citas ya canceladas conservan el suyo, con el nombre que tenga ahora."
    >
      {(await catalogDenial()) ?? <Reasons />}
    </AdminView>
  );
}

async function Reasons() {
  const reasons = await listCancellationReasons();
  if (!reasons.ok) return firstFailure(reasons);

  const columns: DataTableColumn<CancellationReason>[] = [
    { key: "order", header: "Orden", render: (r) => r.sortOrder },
    { key: "name", header: "Motivo", render: (r) => r.name },
    { key: "note", header: "Nota", render: (r) => (r.requiresNote ? "Obligatoria" : "Opcional") },
    { key: "status", header: "Estado", render: (r) => <StatusBadge isActive={r.isActive} /> },
    {
      key: "actions",
      header: "Acciones",
      render: (r) => (
        <div className={styles.actions}>
          <DialogButton
            // Se cierra cuando llegan los datos guardados.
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
    <>
      <div className={styles.header}>
        <DialogButton key={reasons.value.length} label="Nuevo motivo" title="Nuevo motivo">
          <SectionForm
            action={saveReasonAction}
            initialValues={{ name: "", sortOrder: nextOrder(reasons.value) }}
            submitLabel="Crear motivo"
          />
        </DialogButton>
      </div>
      <DataTable
        hairline
        caption="Motivos de cancelación"
        columns={columns}
        rows={reasons.value}
        getRowKey={(r) => r.id}
        emptyMessage="Todavía no hay motivos."
      />
    </>
  );
}
