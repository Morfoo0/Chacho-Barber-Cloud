import type { Metadata } from "next";
import Form from "next/form";
import Link from "next/link";
import { redirect } from "next/navigation";
import { CustomerForm } from "@/components/forms/CustomerForm";
import { FormField } from "@/components/forms/FormField";
import { PageHeader } from "@/components/layout/PageHeader";
import { DataTable, type DataTableColumn } from "@/components/tables/DataTable";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { DialogButton } from "@/components/ui/DialogButton";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { StatusBadge } from "@/components/ui/StatusBadge";
import { formatShortDate } from "@/lib/utils/agenda-time";
import { formatPhone } from "@/lib/utils/format";
import { CUSTOMER_SEARCH_MAX_LENGTH, parseCustomerSearch, splitFullName } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import {
  CUSTOMER_LIST_LIMIT,
  listLastVisits,
  searchCustomers,
  type Customer,
} from "@/services/clientes";
import { customerDenialReason, getUserAccess } from "@/services/permissions";
import { createCustomerAction, updateCustomerAction } from "./actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Clientes · Chacho Barber Cloud",
};

/**
 * Clientes: búsqueda (nombre parcial o prefijo de teléfono), lista y alta. El
 * encargado solo consulta.
 * La edición aparece solo a quien puede editar (cajero en turno o
 * administrador); aunque apareciera por error, la base la rechazaría.
 */
export default async function ClientesPage({
  searchParams,
}: {
  searchParams: Promise<{ [key: string]: string | string[] | undefined }>;
}) {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  const { q } = await searchParams;
  const query = typeof q === "string" ? q.slice(0, CUSTOMER_SEARCH_MAX_LENGTH) : "";
  const access = await getUserAccess(user.id);

  if (!access.ok || !access.value.canViewCustomers) {
    return (
      <main className={styles.main}>
        <PageHeader title="Clientes" />
        <Card>
          {access.ok ? (
            <p className={styles.text}>{customerDenialReason(access.value, "view")}</p>
          ) : (
            <ErrorMessage message={access.error.userMessage} />
          )}
        </Card>
      </main>
    );
  }

  const { canCreateCustomers: canCreate, canEditCustomers: canEdit } = access.value;
  const search = parseCustomerSearch(query);
  const result = await searchCustomers(search);
  // Si falla, la lista se muestra igual, sin la fecha.
  const lastVisits = result.ok ? await listLastVisits(result.value.map((c) => c.id)) : null;

  // Sin visita a la vista: qué significa depende de qué citas deja ver la base.
  const noVisitLabel = access.value.canViewAllAppointments
    ? "Sin visitas"
    : access.value.isBarber
      ? "Sin visitas contigo"
      : "No disponible";
  const lastVisitLabel = (customer: Customer): string => {
    if (!lastVisits?.ok) return "No disponible";
    const lastVisit = lastVisits.value.get(customer.id);
    return lastVisit ? formatShortDate(lastVisit) : noVisitLabel;
  };

  const columns: DataTableColumn<Customer>[] = [
    {
      key: "name",
      header: "Nombre",
      render: (c) => (
        // Si no cabe se corta; completo al pasar el cursor.
        <span className={styles.name} title={c.fullName}>
          {c.fullName}
        </span>
      ),
    },
    {
      key: "phone",
      header: "Teléfono",
      render: (c) => <span className={styles.phone}>{formatPhone(c.phone)}</span>,
    },
    {
      key: "lastVisit",
      header: "Última visita",
      render: (c) => <span className={styles.nowrap}>{lastVisitLabel(c)}</span>,
    },
    {
      key: "status",
      header: "Estado",
      // `customers` todavía no tiene columna de estado: hoy todos cuentan como activos.
      render: () => <StatusBadge isActive />,
    },
  ];
  if (canEdit) {
    columns.push({
      key: "edit",
      header: "Acciones",
      render: (c) => (
        <DialogButton
          label="Editar"
          ariaLabel={`Editar a ${c.fullName}`}
          title="Editar cliente"
          variant="secondary"
        >
          <CustomerForm
            action={updateCustomerAction}
            customerId={c.id}
            initialValues={{ ...splitFullName(c.fullName), phone: c.phone, notes: c.notes ?? "" }}
            submitLabel="Guardar cambios"
            pendingLabel="Guardando…"
          />
        </DialogButton>
      ),
    });
  }

  return (
    <main className={styles.main}>
      <PageHeader
        title="Clientes"
        actions={
          canCreate ? (
            <DialogButton label="Agregar cliente" title="Agregar cliente">
              <CustomerForm
                action={createCustomerAction}
                submitLabel="Registrar cliente"
                pendingLabel="Registrando…"
              />
            </DialogButton>
          ) : null
        }
      />

      <div>
        <Form action="/clientes" role="search" className={styles.search}>
          <FormField
            id="q"
            name="q"
            type="search"
            label="Buscar por nombre o teléfono"
            autoComplete="off"
            maxLength={CUSTOMER_SEARCH_MAX_LENGTH}
            defaultValue={query}
            className={styles.searchField}
          />
          <Button type="submit" variant="secondary">
            Buscar
          </Button>
          {query ? (
            <Link href="/clientes" className={styles.link}>
              Limpiar
            </Link>
          ) : null}
        </Form>
        <p className={styles.hint}>
          Con solo números se busca por el inicio del teléfono; con letras, por parte del nombre.
        </p>
        {canEdit ? null : (
          <p className={styles.hint}>
            {customerDenialReason(access.value, canCreate ? "edit" : "create")}
          </p>
        )}
      </div>

      {result.ok ? (
        <>
          <DataTable
            hairline
            caption="Clientes"
            columns={columns}
            rows={result.value}
            getRowKey={(c) => c.id}
            emptyMessage={
              search.kind === "all"
                ? "Todavía no hay clientes registrados."
                : "No se encontraron clientes con esa búsqueda."
            }
          />
          {result.value.length === CUSTOMER_LIST_LIMIT ? (
            <p className={styles.hint}>
              Se muestran los primeros {CUSTOMER_LIST_LIMIT}. Escribe más para afinar la búsqueda.
            </p>
          ) : null}
        </>
      ) : (
        <ErrorMessage message={result.error.userMessage} />
      )}
    </main>
  );
}
