import type { Metadata } from "next";
import type { ReactNode } from "react";
import { PageHeader } from "@/components/layout/PageHeader";
import { ButtonLink } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { Icon, type IconName } from "@/components/ui/Icon";
import { listCancellationReasons } from "@/services/motivos";
import { listSections } from "@/services/secciones";
import { listServices } from "@/services/servicios";
import { catalogDenial, firstFailure } from "./shared";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Catálogo · Chacho Barber Cloud",
};

/**
 * Resumen del catálogo: secciones, servicios y motivos de cancelación, cada uno
 * con su vista de administración. Solo administrador y encargado (0017).
 */
export default async function CatalogoPage() {
  const header = (
    <PageHeader
      title="Catálogo"
      description="Secciones, servicios, precios y motivos de cancelación. Lo que se desactiva deja de ofrecerse en la agenda."
    />
  );

  const denial = await catalogDenial();
  if (denial) {
    return (
      <main className={styles.main}>
        {header}
        {denial}
      </main>
    );
  }

  const [sections, services, reasons] = await Promise.all([
    listSections(),
    listServices(),
    listCancellationReasons(),
  ]);
  if (!sections.ok || !services.ok || !reasons.ok) {
    return (
      <main className={styles.main}>
        {header}
        {firstFailure(sections, services, reasons)}
      </main>
    );
  }

  const activeSections = sections.value.filter((section) => section.isActive);
  const activeServices = services.value.filter((service) => service.isActive).length;
  const inactiveServices = services.value.length - activeServices;
  const activeReasons = reasons.value.filter((reason) => reason.isActive).length;

  return (
    <main className={styles.main}>
      {header}
      <div className={styles.blocks}>
        <Block
          icon="category"
          title="Secciones"
          href="/catalogo/secciones"
          summary={plural(activeSections.length, "activa", "activas")}
        >
          {activeSections.length > 0 ? (
            <p className={styles.names}>
              {activeSections.map((section) => section.name).join(", ")}
            </p>
          ) : null}
        </Block>
        <Block
          icon="scissors"
          title="Servicios"
          href="/catalogo/servicios"
          summary={`${plural(activeServices, "activo", "activos")} · ${plural(inactiveServices, "inactivo", "inactivos")}`}
        />
        <Block
          icon="ban"
          title="Motivos de cancelación"
          href="/catalogo/motivos"
          summary={plural(activeReasons, "activo", "activos")}
        />
      </div>
    </main>
  );
}

function plural(count: number, one: string, many: string): string {
  return `${count} ${count === 1 ? one : many}`;
}

function Block({
  icon,
  title,
  href,
  summary,
  children,
}: {
  icon: IconName;
  title: string;
  href: string;
  summary: string;
  children?: ReactNode;
}) {
  return (
    <Card className={styles.block}>
      <span className={styles.blockIcon}>
        <Icon name={icon} />
      </span>
      <h2 className={styles.title}>{title}</h2>
      <p className={styles.summary}>{summary}</p>
      {children}
      <ButtonLink
        href={href}
        variant="secondary"
        aria-label={`Administrar ${title.toLowerCase()}`}
        className={styles.manage}
      >
        Administrar
      </ButtonLink>
    </Card>
  );
}
