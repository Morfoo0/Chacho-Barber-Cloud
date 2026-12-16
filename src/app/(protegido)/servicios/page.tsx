import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { ServicesBrowser } from "@/components/catalog/ServicesBrowser";
import { PageHeader } from "@/components/layout/PageHeader";
import { ButtonLink } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { SECTION_ORDER_MAX } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { getUserAccess, INACTIVE_USER_MESSAGE } from "@/services/permissions";
import { listSections } from "@/services/secciones";
import { listServices } from "@/services/servicios";
import { saveSectionAction, saveServiceAction } from "../catalogo/actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Servicios · Chacho Barber Cloud",
};

/**
 * Catálogo por secciones para todo el personal. Administrador y encargado pueden
 * dar de alta desde aquí; editar y desactivar se hace en /catalogo.
 */
export default async function ServiciosPage() {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  const access = await getUserAccess(user.id);
  const canView = access.ok && access.value.canViewServices;
  const canManage = access.ok && access.value.canManageCatalog;
  const [sections, services] = canView
    ? await Promise.all([listSections(), listServices()])
    : [null, null];

  let content;
  if (!access.ok) {
    content = <Notice error={access.error.userMessage} />;
  } else if (!access.value.canViewServices) {
    content = (
      <Notice
        text={
          access.value.isActive
            ? "No tienes acceso al catálogo: tu usuario no tiene ningún rol asignado."
            : INACTIVE_USER_MESSAGE
        }
      />
    );
  } else if (sections && !sections.ok) {
    content = <Notice error={sections.error.userMessage} />;
  } else if (services && !services.ok) {
    content = <Notice error={services.error.userMessage} />;
  } else if (sections?.ok && services?.ok) {
    content = (
      <>
        <ServicesBrowser
          sections={sections.value.map(({ id, name, isActive }) => ({ id, name, isActive }))}
          services={services.value.map(
            ({ id, name, level, price, durationMinutes, isActive, sectionId }) => ({
              id,
              name,
              level,
              price,
              durationMinutes,
              isActive,
              sectionId,
            }),
          )}
          manage={
            canManage
              ? {
                  saveSectionAction,
                  saveServiceAction,
                  nextSectionOrder: Math.min(
                    SECTION_ORDER_MAX,
                    Math.max(0, ...sections.value.map((section) => section.sortOrder)) + 1,
                  ),
                }
              : undefined
          }
        />
        {canManage ? null : (
          <p className={styles.hint}>
            Los precios y servicios los cambian el administrador y el encargado.
          </p>
        )}
      </>
    );
  }

  return (
    <main className={styles.main}>
      <PageHeader
        title="Servicios"
        description="Catálogo de servicios y precios vigentes."
        actions={
          canManage ? (
            <ButtonLink href="/catalogo" variant="secondary">
              Administrar catálogo
            </ButtonLink>
          ) : null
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
