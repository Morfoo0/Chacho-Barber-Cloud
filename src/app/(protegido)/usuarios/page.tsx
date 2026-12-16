import type { Metadata } from "next";
import Form from "next/form";
import Link from "next/link";
import { redirect } from "next/navigation";
import { FormField } from "@/components/forms/FormField";
import { PageHeader } from "@/components/layout/PageHeader";
import { DataTable, type DataTableColumn } from "@/components/tables/DataTable";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { DialogButton } from "@/components/ui/DialogButton";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { StatusBadge } from "@/components/ui/StatusBadge";
import { UserRolesForm } from "@/components/users/UserRolesForm";
import { UserStatusToggle } from "@/components/users/UserStatusToggle";
import { USER_ROLE_LABELS, USER_SEARCH_MAX_LENGTH } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { getUserAccess, INACTIVE_USER_MESSAGE } from "@/services/permissions";
import { filterUsers, listUsers, type AppUser } from "@/services/usuarios";
import { saveUserRolesAction, toggleUserActiveAction } from "./actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Usuarios · Chacho Barber Cloud",
};

const NO_ACCESS_MESSAGE =
  "No tienes acceso a esta sección. Solo el administrador administra usuarios y roles.";

/**
 * Usuarios: lista con roles y estado, búsqueda por nombre o correo, asignación
 * de roles y desactivación. Solo administrador; la base lo exige de nuevo en
 * cada operación (0018). Nada se borra.
 */
export default async function UsuariosPage({
  searchParams,
}: {
  searchParams: Promise<{ [key: string]: string | string[] | undefined }>;
}) {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  const header = (
    <PageHeader
      title="Usuarios"
      description="Roles y estado de cada persona del equipo. Las cuentas nuevas se crean en el panel de Supabase (Authentication); aquí se les asignan roles."
    />
  );

  const access = await getUserAccess(user.id);
  if (!access.ok || !access.value.canManageUsers) {
    return (
      <main className={styles.main}>
        {header}
        <Card>
          {access.ok ? (
            <p className={styles.text}>
              {access.value.isActive ? NO_ACCESS_MESSAGE : INACTIVE_USER_MESSAGE}
            </p>
          ) : (
            <ErrorMessage message={access.error.userMessage} />
          )}
        </Card>
      </main>
    );
  }

  const { q } = await searchParams;
  const query = typeof q === "string" ? q.slice(0, USER_SEARCH_MAX_LENGTH) : "";
  const result = await listUsers();

  if (!result.ok) {
    return (
      <main className={styles.main}>
        {header}
        <ErrorMessage message={result.error.userMessage} />
      </main>
    );
  }

  const activeAdmins = result.value.filter((u) => u.isActive && u.roles.includes("admin")).length;
  /** Por qué no se le puede quitar el rol de administrador ni desactivar; nulo si se puede. */
  const adminLock = (u: AppUser): string | null => {
    if (u.id === user.id) return "Eres tú: no puedes quitarte este rol ni desactivarte.";
    if (u.isActive && u.roles.includes("admin") && activeAdmins <= 1) {
      return "Es el único administrador activo.";
    }
    return null;
  };

  const columns: DataTableColumn<AppUser>[] = [
    {
      key: "name",
      header: "Nombre",
      render: (u) => (
        <span className={styles.name} title={u.fullName}>
          {u.fullName}
          {u.id === user.id ? <span className={styles.you}> (tú)</span> : null}
        </span>
      ),
    },
    {
      key: "email",
      header: "Correo",
      render: (u) => (
        <span className={styles.email} title={u.email ?? undefined}>
          {u.email ?? "Sin correo"}
        </span>
      ),
    },
    {
      key: "roles",
      header: "Roles",
      render: (u) =>
        u.roles.length > 0 ? (
          <ul className={styles.roles}>
            {u.roles.map((code) => (
              <li key={code} className={styles.role}>
                {USER_ROLE_LABELS[code]}
              </li>
            ))}
          </ul>
        ) : (
          <span className={styles.muted}>Sin roles</span>
        ),
    },
    {
      key: "status",
      header: "Estado",
      render: (u) => <StatusBadge isActive={u.isActive} />,
    },
    {
      key: "actions",
      header: "Acciones",
      render: (u) => (
        <div className={styles.actions}>
          <DialogButton
            // Se cierra cuando llegan los roles guardados.
            key={`${u.roles.join(",")}|${u.barber?.displayName ?? ""}|${String(u.barber?.isActive)}`}
            label="Roles"
            ariaLabel={`Editar los roles de ${u.fullName}`}
            title={`Roles de ${u.fullName}`}
            variant="secondary"
          >
            <UserRolesForm
              action={saveUserRolesAction}
              userId={u.id}
              roles={u.roles}
              barberDisplayName={u.barber?.displayName ?? u.fullName}
              lockedAdminReason={adminLock(u)}
            />
          </DialogButton>
          <UserStatusToggle
            // Al cambiar de estado se reinicia (cierra la confirmación).
            key={`${u.id}-${String(u.isActive)}`}
            userId={u.id}
            name={u.fullName}
            isActive={u.isActive}
            lockedReason={adminLock(u)}
            action={toggleUserActiveAction}
          />
        </div>
      ),
    },
  ];

  const rows = filterUsers(result.value, query);

  return (
    <main className={styles.main}>
      {header}

      <Form action="/usuarios" role="search" className={styles.search}>
        <FormField
          id="q"
          name="q"
          type="search"
          label="Buscar por nombre o correo"
          autoComplete="off"
          maxLength={USER_SEARCH_MAX_LENGTH}
          defaultValue={query}
          className={styles.searchField}
        />
        <Button type="submit" variant="secondary">
          Buscar
        </Button>
        {query ? (
          <Link href="/usuarios" className={styles.link}>
            Limpiar
          </Link>
        ) : null}
      </Form>

      <DataTable
        hairline
        caption="Usuarios del sistema"
        columns={columns}
        rows={rows}
        getRowKey={(u) => u.id}
        emptyMessage={
          query ? "No se encontraron usuarios con esa búsqueda." : "Todavía no hay usuarios."
        }
      />
    </main>
  );
}
