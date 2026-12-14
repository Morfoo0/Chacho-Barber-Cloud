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
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { formatPhone } from "@/lib/utils/format";
import { CUSTOMER_SEARCH_MAX_LENGTH, parseCustomerSearch, splitFullName } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { CUSTOMER_LIST_LIMIT, searchCustomers, type Customer } from "@/services/clientes";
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

  const header = (
    <PageHeader
      title="Clientes"
      description="Busca por nombre o por teléfono y registra clientes nuevos."
      actions={
        <Link href="/inicio" className={styles.link}>
          Volver al inicio
        </Link>
      }
    />
  );

  if (!access.ok) {
    return (
      <main className={styles.main}>
        {header}
        <Card>
          <ErrorMessage message={access.error.userMessage} />
        </Card>
      </main>
    );
  }

  if (!access.value.canViewCustomers) {
    return (
      <main className={styles.main}>
        {header}
        <Card>
          <p className={styles.text}>{customerDenialReason(access.value, "view")}</p>
        </Card>
      </main>
    );
  }

  const canCreate = access.value.canCreateCustomers;
  const canEdit = access.value.canEditCustomers;
  const search = parseCustomerSearch(query);
  const result = await searchCustomers(search);

  const columns: DataTableColumn<Customer>[] = [
    { key: "name", header: "Nombre", render: (c) => c.fullName },
    {
      key: "phone",
      header: "Teléfono",
      render: (c) => <span className={styles.phone}>{formatPhone(c.phone)}</span>,
    },
    { key: "notes", header: "Notas", render: (c) => c.notes ?? "—" },
  ];
  if (canEdit) {
    columns.push({
      key: "edit",
      header: "Editar",
      render: (c) => (
        <details className={styles.details}>
          <summary className={styles.summary}>Editar</summary>
          <div className={styles.editForm}>
            <CustomerForm
              action={updateCustomerAction}
              customerId={c.id}
              initialValues={{ ...splitFullName(c.fullName), phone: c.phone, notes: c.notes ?? "" }}
              submitLabel="Guardar cambios"
              pendingLabel="Guardando…"
            />
          </div>
        </details>
      ),
    });
  }

  return (
    <main className={styles.main}>
      {header}

      {canCreate ? (
        <Card>
          <h2 className={styles.title}>Nuevo cliente</h2>
          <CustomerForm
            action={createCustomerAction}
            submitLabel="Registrar cliente"
            pendingLabel="Registrando…"
          />
        </Card>
      ) : null}

      <Card>
        <h2 className={styles.title}>Buscar</h2>
        <Form action="/clientes" className={styles.search}>
          <FormField
            id="q"
            name="q"
            type="search"
            label="Nombre o teléfono"
            autoComplete="off"
            maxLength={CUSTOMER_SEARCH_MAX_LENGTH}
            defaultValue={query}
            className={styles.searchField}
          />
          <Button type="submit">Buscar</Button>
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

        {result.ok ? (
          <>
            <DataTable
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
      </Card>
    </main>
  );
}
