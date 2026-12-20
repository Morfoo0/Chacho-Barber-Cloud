import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { CloseShiftForm } from "@/components/cash/CloseShiftForm";
import { OpenShiftForm } from "@/components/cash/OpenShiftForm";
import { ShiftSummaryView } from "@/components/cash/ShiftSummaryView";
import { PageHeader } from "@/components/layout/PageHeader";
import { DataTable, type DataTableColumn } from "@/components/tables/DataTable";
import { Card } from "@/components/ui/Card";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { BUSINESS_TIME_ZONE, currentInstant, formatTime } from "@/lib/utils/agenda-time";
import { formatPesos } from "@/lib/utils/format";
import { PAYMENT_METHOD_LABELS, type ShiftType } from "@/lib/validations";
import { getCurrentUser } from "@/services/auth";
import {
  getShiftSummary,
  listRecentShiftIds,
  listShiftPayments,
  type ShiftPayment,
  type ShiftSummary,
} from "@/services/caja";
import { getUserAccess, INACTIVE_USER_MESSAGE } from "@/services/permissions";
import { closeShiftAction, openShiftAction } from "./actions";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Caja · Chacho Barber Cloud",
};

/** Turnos recientes que se muestran. */
const RECENT_SHIFTS = 6;

/** Domingo → turno de domingo; antes de las 14:00 → mañana; si no, tarde (hora de Mazatlán). */
function suggestedShiftType(now: Date): ShiftType {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: BUSINESS_TIME_ZONE,
    weekday: "short",
    hour: "numeric",
    hourCycle: "h23",
  }).formatToParts(now);
  const weekday = parts.find((p) => p.type === "weekday")?.value;
  const hour = Number(parts.find((p) => p.type === "hour")?.value ?? 0);
  if (weekday === "Sun") return "sunday";
  return hour < 14 ? "morning" : "afternoon";
}

/**
 * Turno de caja de la tienda: uno solo abierto, todo el día. Un cajero lo abre
 * con el fondo inicial; los cajeros y el administrador ven los cobros por forma
 * de pago (con el número de recibo de la terminal) y el efectivo esperado, y
 * cualquiera de ellos lo cierra con lo contado. Lo que se oculta aquí también lo rechaza la
 * base (0019). No hay forma de borrar cobros ni turnos.
 */
export default async function CajaPage() {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  const header = (
    <PageHeader
      title="Caja"
      description="Turno de caja: fondo inicial, cobros por forma de pago y cierre."
    />
  );
  const access = await getUserAccess(user.id);

  if (!access.ok || !access.value.canUseCashRegister) {
    return (
      <main className={styles.main}>
        {header}
        <Card>
          {!access.ok ? (
            <ErrorMessage message={access.error.userMessage} />
          ) : (
            <p className={styles.text}>
              {access.value.isActive
                ? "Solo el cajero y el administrador usan la caja."
                : INACTIVE_USER_MESSAGE}
            </p>
          )}
        </Card>
      </main>
    );
  }

  const { canOpenShift, canCloseShift, isAdmin, isCashierOnShift } = access.value;
  // resumen_turno solo responde al cajero en turno y al administrador (0020):
  // sin turno abierto, el cajero solo ve el formulario para abrirlo.
  const canViewSummaries = isAdmin || isCashierOnShift;
  const ids = canViewSummaries
    ? await listRecentShiftIds(RECENT_SHIFTS)
    : { ok: true as const, value: [] as string[] };
  if (!ids.ok) {
    return (
      <main className={styles.main}>
        {header}
        <Card>
          <ErrorMessage message={ids.error.userMessage} />
        </Card>
      </main>
    );
  }

  const results = await Promise.all(ids.value.map((id) => getShiftSummary(id)));
  const summaries = results.flatMap((r) => (r.ok ? [r.value] : []));
  const failed = results.find((r) => !r.ok);
  const open = summaries.filter((s) => s.status === "open");
  const closed = summaries.filter((s) => s.status === "closed");
  const payments = await Promise.all(open.map((s) => listShiftPayments(s.id)));

  return (
    <main className={styles.main}>
      {header}
      {failed && !failed.ok ? <ErrorMessage message={failed.error.userMessage} /> : null}

      {canOpenShift && open.length === 0 ? (
        <Card>
          <h2 className={styles.title}>Abrir turno</h2>
          <p className={styles.hint}>
            Cuenta el efectivo con el que empieza el día: es el fondo inicial. La tienda tiene un
            solo turno abierto, que usan todos los cajeros hasta que alguien lo cierra.
          </p>
          <OpenShiftForm
            defaultShiftType={suggestedShiftType(currentInstant())}
            action={openShiftAction}
          />
        </Card>
      ) : null}

      {open.length === 0 && !canOpenShift ? (
        <Card>
          <p className={styles.text}>No hay un turno de caja abierto.</p>
        </Card>
      ) : null}

      {open.map((summary, index) => {
        const list = payments[index];
        return (
          <Card key={summary.id}>
            <h2 className={styles.title}>Turno abierto de la tienda</h2>
            <ShiftSummaryView summary={summary} />
            <h3 className={styles.subtitle}>Cobros del turno</h3>
            {list && list.ok ? (
              <PaymentsTable payments={list.value} />
            ) : (
              <ErrorMessage message={list && !list.ok ? list.error.userMessage : null} />
            )}
            {canCloseShift ? (
              <details className={styles.close}>
                <summary className={styles.summary}>Cerrar turno</summary>
                <div className={styles.closeForm}>
                  <CloseShiftForm
                    // Se reinicia si cambia el esperado (entró otro cobro).
                    key={`${summary.id}-${summary.expectedCash}`}
                    shiftId={summary.id}
                    expectedCash={summary.expectedCash}
                    action={closeShiftAction}
                  />
                </div>
              </details>
            ) : null}
          </Card>
        );
      })}

      <Card>
        <h2 className={styles.title}>Turnos cerrados recientes</h2>
        {closed.length === 0 ? (
          <p className={styles.text}>Todavía no hay turnos cerrados.</p>
        ) : (
          <div className={styles.closedList}>
            {closed.map((summary: ShiftSummary) => (
              <ShiftSummaryView key={summary.id} summary={summary} />
            ))}
          </div>
        )}
      </Card>
    </main>
  );
}

function PaymentsTable({ payments }: { payments: ReadonlyArray<ShiftPayment> }) {
  const columns: DataTableColumn<ShiftPayment>[] = [
    { key: "time", header: "Hora", render: (p) => formatTime(p.chargedAt) },
    { key: "method", header: "Forma de pago", render: (p) => PAYMENT_METHOD_LABELS[p.method] },
    { key: "service", header: "Servicio", render: (p) => formatPesos(p.serviceAmount) },
    {
      key: "discount",
      header: "Descuento",
      render: (p) => (p.discountAmount > 0 ? `−${formatPesos(p.discountAmount)}` : "—"),
    },
    { key: "tip", header: "Propina", render: (p) => formatPesos(p.tipAmount) },
    {
      key: "fee",
      header: "Cargo tarjeta",
      render: (p) =>
        p.cardFee > 0 ? `${formatPesos(p.cardFee)}${p.cardFeeInCash ? " (efectivo)" : ""}` : "—",
    },
    { key: "voucher", header: "Recibo terminal", render: (p) => p.terminalVoucher ?? "—" },
    { key: "total", header: "Total", render: (p) => formatPesos(p.totalAmount) },
  ];
  return (
    <DataTable
      caption="Cobros del turno"
      columns={columns}
      rows={payments}
      getRowKey={(p) => p.id}
      emptyMessage="Todavía no hay cobros en este turno."
    />
  );
}
