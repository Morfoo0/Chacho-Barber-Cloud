import type { Metadata } from "next";
import Form from "next/form";
import Link from "next/link";
import { redirect } from "next/navigation";
import { AgendaBoard } from "@/components/agenda/AgendaBoard";
import { AppointmentActions } from "@/components/agenda/AppointmentActions";
import {
  AppointmentForm,
  type AppointmentServiceOption,
} from "@/components/agenda/AppointmentForm";
import { CopyWhatsAppButton } from "@/components/agenda/CopyWhatsAppButton";
import { ChargeForm } from "@/components/cash/ChargeForm";
import { PageHeader } from "@/components/layout/PageHeader";
import { DataTable, type DataTableColumn } from "@/components/tables/DataTable";
import { Button } from "@/components/ui/Button";
import { Card } from "@/components/ui/Card";
import { DialogButton } from "@/components/ui/DialogButton";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { findConflicts } from "@/lib/utils/agenda-conflicts";
import {
  addDays,
  agendaHref,
  currentInstant,
  formatDateTime,
  formatLongDate,
  formatTime,
  isLocalDate,
  localToInstant,
  toLocalDate,
  toLocalTime,
} from "@/lib/utils/agenda-time";
import { formatPesos, formatPhone } from "@/lib/utils/format";
import { buildAppointmentMessage } from "@/lib/utils/whatsapp";
import { APPOINTMENT_STATUS_LABELS, type CancellationReasonOption } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import { listBarbers } from "@/services/barberos";
import { getAppointmentDiscount, getCardFee, type AppointmentDiscount } from "@/services/caja";
import { listAppointments, listCancellerNames } from "@/services/citas";
import { listCancellationReasons } from "@/services/motivos";
import {
  getUserAccess,
  INACTIVE_USER_MESSAGE,
  listAllowedModules,
  type UserAccess,
} from "@/services/permissions";
import { listServices, type Service } from "@/services/servicios";
import type { Appointment, Barber } from "@/types/agenda";
import { createCustomerAction } from "../clientes/actions";
import {
  authorizeDiscountAction,
  changeStatusAction,
  chargeAppointmentAction,
  createAppointmentAction,
  createWalkInAction,
  searchCustomersAction,
  updateAppointmentAction,
} from "./actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Agenda · Chacho Barber Cloud",
};

function toServiceOption(service: Service): AppointmentServiceOption {
  const { id, name, price, durationMinutes, sectionId, sectionName } = service;
  return { id, name, price, durationMinutes, sectionId, sectionName };
}

/**
 * Agenda del día, una columna por barbero. El barbero ve solo la suya; el
 * cajero en turno y el administrador, todas; el encargado también todas, pero
 * solo lectura. Lo que se oculta aquí también lo rechaza la base (0013, 0015 y
 * 0017).
 */
export default async function AgendaPage({
  searchParams,
}: {
  searchParams: Promise<{ [key: string]: string | string[] | undefined }>;
}) {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  const { fecha, cita } = await searchParams;
  const now = currentInstant();
  const today = toLocalDate(now);
  const date = typeof fecha === "string" && isLocalDate(fecha) ? fecha : today;
  const access = await getUserAccess(user.id);

  const longDate = formatLongDate(localToInstant(date, "12:00").toISOString());

  const header = <PageHeader title="Agenda" />;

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

  // Sin agenda, la página principal solo dice a dónde sí puede entrar.
  if (!access.value.canViewAgenda) {
    const modules = listAllowedModules(access.value);
    return (
      <main className={styles.main}>
        <Card>
          {!access.value.isActive ? (
            <p className={styles.text}>{INACTIVE_USER_MESSAGE}</p>
          ) : modules.length > 0 ? (
            <>
              <p className={styles.text}>
                {access.value.isCashier
                  ? "La agenda se abre cuando hay un turno de caja abierto en la tienda. Puedes entrar a:"
                  : "No tienes acceso a la agenda. Puedes entrar a:"}
              </p>
              <ul className={styles.modules}>
                {modules.map((module) => (
                  <li key={module.href}>
                    <Link href={module.href} className={styles.link}>
                      {module.label}
                    </Link>
                  </li>
                ))}
              </ul>
            </>
          ) : (
            <p className={styles.text}>
              No tienes acceso a ningún módulo. Pide al administrador que te asigne un rol.
            </p>
          )}
        </Card>
      </main>
    );
  }

  const [services, appointments, reasons] = await Promise.all([
    listServices(),
    listAppointments(date),
    listCancellationReasons(),
  ]);
  const barbers = await listBarbers(
    appointments.ok ? appointments.value.map((a) => a.barberId) : [],
  );

  if (!barbers.ok || !services.ok || !appointments.ok || !reasons.ok) {
    const failed = [barbers, services, appointments, reasons].find((result) => !result.ok);
    return (
      <main className={styles.main}>
        {header}
        <Card>
          <ErrorMessage message={failed && !failed.ok ? failed.error.userMessage : null} />
        </Card>
      </main>
    );
  }

  const { canViewAllAppointments, canCreateAppointments, canModifyAppointments, barberId } =
    access.value;
  const active = appointments.value.filter((a) => a.status !== "cancelled");
  const cancelled = appointments.value.filter((a) => a.status === "cancelled");
  const conflicts = findConflicts(active, now);

  // La base decide qué nombre devuelve: el barbero solo recibe el suyo. Si la
  // consulta falla, la agenda se muestra igual.
  const cancellers = await listCancellerNames(cancelled.map((a) => a.id));
  const cancelledByLabel = (appointment: Appointment): string =>
    (cancellers.ok && cancellers.value.get(appointment.id)) || "No disponible";
  const selected = appointments.value.find((a) => a.id === cita) ?? null;
  const charge =
    selected?.status === "completed" && access.value.canChargeAppointments
      ? await loadChargeData(selected.id)
      : null;

  // Un barbero inactivo solo aparece si tiene citas ese día.
  const columns = barbers.value.filter((barber) =>
    canViewAllAppointments
      ? barber.isActive || appointments.value.some((a) => a.barberId === barber.id)
      : barber.id === barberId,
  );
  // Quien no administra la agenda (el barbero) solo agenda para sí mismo.
  const bookable = columns.filter(
    (barber) => barber.isActive && (canModifyAppointments || barber.id === barberId),
  );
  const barberOptions = bookable.map((b) => ({ value: b.id, label: b.displayName }));
  const serviceOptions = services.value.filter((s) => s.isActive).map(toServiceOption);
  const emptyValues = {
    // Con un solo barbero no hay nada que elegir.
    barberId: bookable.length === 1 ? (bookable[0]?.id ?? "") : "",
    customer: null,
    serviceIds: [],
    date,
    time: "",
    notes: "",
  };

  return (
    <main className={styles.main}>
      {header}

      {canCreateAppointments ? null : (
        <p className={styles.text}>Puedes consultar la agenda, pero no crear ni modificar citas.</p>
      )}

      <AgendaBoard
        // Otro día: sin filtro y con el panel cerrado.
        key={date}
        date={date}
        loadedAt={now.toISOString()}
        barbers={columns}
        appointments={appointments.value}
        conflicts={conflicts}
        selectedId={selected?.id ?? null}
        dateNavigation={
          <nav className={styles.dateNav} aria-label="Cambiar de día">
            <div className={styles.day}>
              <Link
                href={agendaHref(addDays(date, -1))}
                className={styles.arrow}
                aria-label="Día anterior"
              >
                <span aria-hidden="true">‹</span>
              </Link>
              <h2 className={styles.date}>{longDate}</h2>
              <Link
                href={agendaHref(addDays(date, 1))}
                className={styles.arrow}
                aria-label="Día siguiente"
              >
                <span aria-hidden="true">›</span>
              </Link>
            </div>
            {date === today ? null : (
              <Link href={agendaHref(today)} className={styles.link}>
                Hoy
              </Link>
            )}
            <Form action="/agenda" className={styles.dateForm}>
              <input
                type="date"
                name="fecha"
                aria-label="Ir a la fecha"
                defaultValue={date}
                className={styles.dateInput}
              />
              <Button type="submit" variant="secondary">
                Ver
              </Button>
            </Form>
          </nav>
        }
        walkInButton={
          canCreateAppointments && canModifyAppointments ? (
            <DialogButton
              // Se cierra después de guardar.
              key={selected?.id ?? ""}
              label="Sin cita"
              title="Cliente sin cita"
              variant="secondary"
            >
              <p className={styles.hint}>
                Se registra en este momento, con la hora real, y ocupa el lugar del barbero.
              </p>
              <AppointmentForm
                action={createWalkInAction}
                searchCustomersAction={searchCustomersAction}
                createCustomerAction={createCustomerAction}
                barbers={barberOptions}
                services={serviceOptions}
                initialValues={emptyValues}
                requireCustomer={false}
                showTime={false}
                showNotes={false}
                submitLabel="Registrar e iniciar"
                pendingLabel="Registrando…"
              />
            </DialogButton>
          ) : null
        }
        appointmentForm={
          canCreateAppointments ? (
            <>
              <p className={styles.panelDate}>{longDate}</p>
              <AppointmentForm
                action={createAppointmentAction}
                searchCustomersAction={searchCustomersAction}
                createCustomerAction={createCustomerAction}
                barbers={barberOptions}
                services={serviceOptions}
                initialValues={emptyValues}
                requireCustomer
                showTime
                showDate={false}
                showNotes={false}
                submitLabel="Guardar cita"
                pendingLabel="Guardando…"
              />
            </>
          ) : null
        }
        notice={
          conflicts.size > 0 ? (
            <ErrorMessage
              message="Hay citas en conflicto: una empezó tarde o se alargó y se encima con otra. Las reservas no se mueven solas; ajústalas si hace falta."
              className={styles.notice}
            />
          ) : null
        }
      />

      {selected ? (
        <AppointmentDetail
          date={date}
          appointment={selected}
          conflicts={conflicts.get(selected.id) ?? []}
          barbers={barbers.value}
          services={services.value}
          reasons={reasons.value
            .filter((r) => r.isActive)
            .map(({ id, name, requiresNote }) => ({ id, name, requiresNote }))}
          access={access.value}
          userId={user.id}
          cancelledByLabel={cancelledByLabel}
          charge={charge}
        />
      ) : cita ? (
        <Card>
          <p className={styles.text}>Esa cita no está en este día o no tienes acceso a ella.</p>
        </Card>
      ) : null}

      <Card>
        <h2 className={styles.title}>Canceladas del día</h2>
        <CancelledTable
          date={date}
          appointments={cancelled}
          barbers={barbers.value}
          cancelledByLabel={cancelledByLabel}
        />
      </Card>
    </main>
  );
}

/** Datos para cobrar: cargo por tarjeta vigente y descuento autorizado (0019). */
type ChargeData =
  | { ok: true; cardFee: number; discount: AppointmentDiscount | null }
  | { ok: false; error: string };

async function loadChargeData(appointmentId: string): Promise<ChargeData> {
  const [cardFee, discount] = await Promise.all([
    getCardFee(),
    getAppointmentDiscount(appointmentId),
  ]);
  if (!cardFee.ok) return { ok: false, error: cardFee.error.userMessage };
  if (!discount.ok) return { ok: false, error: discount.error.userMessage };
  return { ok: true, cardFee: cardFee.value, discount: discount.value };
}

function barberName(barbers: ReadonlyArray<Barber>, id: string): string {
  return barbers.find((barber) => barber.id === id)?.displayName ?? "Barbero";
}

/** "Motivo" o "Motivo: nota". */
function cancellationText({ cancellationReason, cancellationNote }: Appointment): string {
  return [cancellationReason, cancellationNote].filter(Boolean).join(": ") || "—";
}

function CancelledTable({
  date,
  appointments,
  barbers,
  cancelledByLabel,
}: {
  date: string;
  appointments: ReadonlyArray<Appointment>;
  barbers: ReadonlyArray<Barber>;
  cancelledByLabel: (appointment: Appointment) => string;
}) {
  const columns: DataTableColumn<Appointment>[] = [
    {
      key: "time",
      header: "Hora",
      render: (a) => (
        <Link href={agendaHref(date, a.id)} scroll={false} className={styles.link}>
          {formatTime(a.scheduledAt)}
        </Link>
      ),
    },
    { key: "barber", header: "Barbero", render: (a) => barberName(barbers, a.barberId) },
    { key: "customer", header: "Cliente", render: (a) => a.customerName ?? "Sin cliente" },
    {
      key: "cancelledAt",
      header: "Se canceló",
      render: (a) => (a.cancelledAt ? formatDateTime(a.cancelledAt) : "—"),
    },
    { key: "cancelledBy", header: "Canceló", render: cancelledByLabel },
    { key: "reason", header: "Motivo", render: cancellationText },
  ];
  return (
    <DataTable
      caption="Citas canceladas del día"
      columns={columns}
      rows={appointments}
      getRowKey={(a) => a.id}
      emptyMessage="No hay citas canceladas este día."
    />
  );
}

function AppointmentDetail({
  date,
  appointment,
  conflicts,
  barbers,
  services,
  reasons,
  access,
  userId,
  cancelledByLabel,
  charge,
}: {
  date: string;
  appointment: Appointment;
  conflicts: ReadonlyArray<Appointment>;
  barbers: ReadonlyArray<Barber>;
  services: ReadonlyArray<Service>;
  reasons: ReadonlyArray<CancellationReasonOption>;
  access: UserAccess;
  userId: string;
  cancelledByLabel: (appointment: Appointment) => string;
  /** Solo si la cita está terminada y quien la ve puede cobrar. */
  charge: ChargeData | null;
}) {
  const { status } = appointment;
  const canModify = access.canModifyAppointments;
  const isOpen = status === "scheduled" || status === "in_progress";
  // El barbero solo cancela las citas que él creó para sí mismo (P3).
  const isOwn = appointment.barberId === access.barberId && appointment.createdBy === userId;
  const canCancel = canModify ? isOpen : status === "scheduled" && isOwn;
  const canEdit = canModify && (isOpen || status === "completed");
  const total = appointment.services.reduce((sum, s) => sum + s.quotedPrice, 0);
  const serviceIds = appointment.services.map((s) => s.serviceId);

  const details: Array<[string, string]> = [
    ["Estado", APPOINTMENT_STATUS_LABELS[status] + (appointment.isWalkIn ? " · Sin cita" : "")],
    ["Barbero", barberName(barbers, appointment.barberId)],
    [
      "Cliente",
      appointment.customerName
        ? `${appointment.customerName}${appointment.customerPhone ? ` · ${formatPhone(appointment.customerPhone)}` : ""}`
        : "Sin cliente",
    ],
    ["Reservado", `${formatTime(appointment.scheduledAt)} – ${formatTime(appointment.endsAt)}`],
    [
      "Hora real",
      appointment.startedAt
        ? `${formatTime(appointment.startedAt)} – ${appointment.finishedAt ? formatTime(appointment.finishedAt) : "en curso"}`
        : "Aún no empieza",
    ],
    ["Fuera de horario", appointment.isOutsideHours ? "Sí" : "No"],
    ["Servicios", appointment.services.map((s) => s.name).join(" + ") || "—"],
    ["Costo", formatPesos(total)],
    ["Notas", appointment.notes ?? "—"],
  ];
  if (status === "cancelled") {
    details.push(
      ["Se canceló", appointment.cancelledAt ? formatDateTime(appointment.cancelledAt) : "—"],
      ["Canceló", cancelledByLabel(appointment)],
      ["Motivo", cancellationText(appointment)],
    );
  }

  return (
    <Card>
      <div className={styles.detailHeader}>
        <h2 className={styles.title}>Detalle de la cita</h2>
        <Link href={agendaHref(date)} scroll={false} className={styles.link}>
          Cerrar
        </Link>
      </div>

      {conflicts.length > 0 ? (
        <ErrorMessage
          message={`Conflicto con: ${conflicts
            .map((c) => `${formatTime(c.scheduledAt)} ${c.customerName ?? "sin cliente"}`)
            .join(", ")}.`}
          className={styles.notice}
        />
      ) : null}

      <dl className={styles.details}>
        {details.map(([label, value]) => (
          <div key={label}>
            <dt className={styles.term}>{label}</dt>
            <dd className={styles.definition}>{value}</dd>
          </div>
        ))}
      </dl>

      <div className={styles.sections}>
        <AppointmentActions
          key={`${appointment.id}-${status}`}
          appointmentId={appointment.id}
          action={changeStatusAction}
          canStart={canModify && status === "scheduled"}
          canFinish={canModify && status === "in_progress"}
          canCancel={canCancel}
          reasons={reasons}
        />

        {charge && !charge.ok ? <ErrorMessage message={charge.error} /> : null}
        {charge?.ok ? (
          <div>
            <DialogButton
              // Se cierra al quedar cobrada (cambia el estado).
              key={`${appointment.id}-${status}`}
              label="Cobrar"
              ariaLabel={`Cobrar la cita de ${appointment.customerName ?? "cliente sin nombre"} (${formatPesos(total)})`}
              title="Cobrar cita"
            >
              <ChargeForm
                appointmentId={appointment.id}
                serviceNames={appointment.services.map((s) => s.name).join(" + ") || "—"}
                barberName={barberName(barbers, appointment.barberId)}
                price={total}
                discount={charge.discount}
                cardFee={charge.cardFee}
                canAuthorizeDiscount={access.canAuthorizeDiscounts}
                action={chargeAppointmentAction}
                discountAction={authorizeDiscountAction}
              />
            </DialogButton>
          </div>
        ) : null}

        {status === "scheduled" ? (
          <CopyWhatsAppButton
            message={buildAppointmentMessage({
              customerName: appointment.customerName,
              barberName: barberName(barbers, appointment.barberId),
              scheduledAt: appointment.scheduledAt,
              services: appointment.services,
            })}
          />
        ) : null}

        {canEdit ? (
          <details>
            <summary className={styles.summary}>Modificar o reasignar</summary>
            <div className={styles.editForm}>
              <AppointmentForm
                // Se recarga con los datos guardados después de cada cambio.
                key={`${appointment.id}-${appointment.updatedAt}`}
                action={updateAppointmentAction}
                searchCustomersAction={searchCustomersAction}
                createCustomerAction={createCustomerAction}
                appointmentId={appointment.id}
                day={date}
                barbers={barbers
                  .filter((b) => b.isActive || b.id === appointment.barberId)
                  .map((b) => ({ value: b.id, label: b.displayName }))}
                // Un servicio desactivado se conserva si la cita ya lo tenía.
                services={services
                  .filter((s) => s.isActive || serviceIds.includes(s.id))
                  .map(toServiceOption)}
                initialValues={{
                  barberId: appointment.barberId,
                  customer:
                    appointment.customerId && appointment.customerName
                      ? {
                          id: appointment.customerId,
                          fullName: appointment.customerName,
                          phone: appointment.customerPhone ?? "",
                        }
                      : null,
                  serviceIds,
                  date,
                  time: toLocalTime(new Date(appointment.scheduledAt)),
                  notes: appointment.notes ?? "",
                }}
                requireCustomer={!appointment.isWalkIn}
                showTime={status === "scheduled"}
                submitLabel="Guardar cambios"
                pendingLabel="Guardando…"
              />
            </div>
          </details>
        ) : null}
      </div>
    </Card>
  );
}
