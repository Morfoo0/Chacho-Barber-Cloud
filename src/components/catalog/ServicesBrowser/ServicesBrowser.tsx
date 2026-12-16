"use client";

import { useState } from "react";
import { SectionForm, type SectionFormProps } from "@/components/catalog/SectionForm";
import { ServiceForm, type ServiceFormProps } from "@/components/catalog/ServiceForm";
import { DialogButton } from "@/components/ui/DialogButton";
import { StatusBadge } from "@/components/ui/StatusBadge";
import { classNames } from "@/lib/utils/class-names";
import { formatPesos } from "@/lib/utils/format";
import { SERVICE_LEVEL_LABELS, type ServiceLevel } from "@/lib/validations";
import styles from "./ServicesBrowser.module.css";

export interface ServicesBrowserSection {
  id: string;
  name: string;
  isActive: boolean;
}

export interface ServicesBrowserService {
  id: string;
  name: string;
  level: ServiceLevel | null;
  /** Pesos enteros. */
  price: number;
  durationMinutes: number;
  isActive: boolean;
  sectionId: string;
}

export interface ServicesBrowserProps {
  sections: ReadonlyArray<ServicesBrowserSection>;
  services: ReadonlyArray<ServicesBrowserService>;
  /** Acciones para dar de alta; sin ellas la vista es de solo lectura. */
  manage?: {
    saveSectionAction: SectionFormProps["action"];
    saveServiceAction: ServiceFormProps["action"];
    /** Orden que se propone para una sección nueva. */
    nextSectionOrder: number;
  };
}

/**
 * Catálogo en dos columnas: secciones a la izquierda y los servicios de la
 * elegida a la derecha. Elegir otra sección no vuelve a consultar al servidor.
 */
export function ServicesBrowser({ sections, services, manage }: ServicesBrowserProps) {
  const [selectedId, setSelectedId] = useState<string | null>(null);
  // Si la elegida ya no está (o todavía no se elige), la primera.
  const selected = sections.find((section) => section.id === selectedId) ?? sections[0] ?? null;
  const visible = selected ? services.filter((service) => service.sectionId === selected.id) : [];

  const newSectionButton = manage ? (
    <DialogButton
      // Se cierra cuando llega la sección nueva.
      key={sections.length}
      label="Nueva sección"
      title="Nueva sección"
      variant="secondary"
    >
      <SectionForm
        action={manage.saveSectionAction}
        initialValues={{ name: "", sortOrder: manage.nextSectionOrder }}
        submitLabel="Crear sección"
      />
    </DialogButton>
  ) : null;

  const newServiceButton =
    manage && selected ? (
      <DialogButton
        // Se cierra cuando llega el servicio nuevo; al cambiar de sección, propone la elegida.
        key={`${selected.id}-${services.length}`}
        label="Nuevo servicio"
        title="Nuevo servicio"
      >
        <ServiceForm
          action={manage.saveServiceAction}
          sections={sections
            .filter((section) => section.isActive)
            .map((section) => ({ value: section.id, label: section.name }))}
          initialValues={{
            name: "",
            sectionId: selected.isActive ? selected.id : "",
            level: "",
            price: "",
            durationMinutes: "",
          }}
          submitLabel="Crear servicio"
        />
      </DialogButton>
    ) : null;

  return (
    <div className={styles.browser}>
      <nav aria-label="Secciones" className={styles.sections}>
        {sections.length === 0 ? (
          <p className={styles.empty}>No hay secciones en el catálogo.</p>
        ) : (
          <ul className={styles.list}>
            {sections.map((section) => {
              const isSelected = section.id === selected?.id;
              return (
                <li key={section.id}>
                  <button
                    type="button"
                    aria-current={isSelected ? "true" : undefined}
                    className={classNames(styles.section, isSelected && styles.selected)}
                    onClick={() => setSelectedId(section.id)}
                  >
                    <span className={styles.sectionName}>
                      {section.name}
                      {section.isActive ? null : " (inactiva)"}
                    </span>
                    <span className={styles.count}>
                      {services.filter((service) => service.sectionId === section.id).length}
                      <span className={styles.srOnly}> servicios</span>
                    </span>
                  </button>
                </li>
              );
            })}
          </ul>
        )}
        {newSectionButton ? <div className={styles.newSection}>{newSectionButton}</div> : null}
      </nav>

      <section aria-live="polite" className={styles.services}>
        {selected ? (
          <>
            <div className={styles.header}>
              <h2 className={styles.title}>
                {selected.name}
                {selected.isActive ? null : " (inactiva)"}
              </h2>
              {visible.length > 0 ? newServiceButton : null}
            </div>
            {visible.length === 0 ? (
              <div className={styles.emptyServices}>
                <p className={styles.empty}>Esta sección no tiene servicios todavía.</p>
                {newServiceButton}
              </div>
            ) : (
              <ul className={styles.cards}>
                {visible.map((service) => (
                  <li key={service.id} className={styles.card}>
                    <div className={styles.cardHeader}>
                      <h3 className={styles.serviceName}>{service.name}</h3>
                      {service.isActive ? null : <StatusBadge isActive={false} />}
                    </div>
                    <dl className={styles.facts}>
                      <div>
                        <dt className={styles.term}>Duración</dt>
                        <dd className={styles.value}>{service.durationMinutes} min</dd>
                      </div>
                      <div>
                        <dt className={styles.term}>Precio</dt>
                        <dd className={styles.value}>{formatPesos(service.price)}</dd>
                      </div>
                      <div>
                        <dt className={styles.term}>Nivel</dt>
                        <dd className={styles.value}>
                          {service.level ? SERVICE_LEVEL_LABELS[service.level] : "—"}
                        </dd>
                      </div>
                    </dl>
                  </li>
                ))}
              </ul>
            )}
          </>
        ) : (
          <p className={styles.empty}>Crea una sección para empezar a agregar servicios.</p>
        )}
      </section>
    </div>
  );
}
