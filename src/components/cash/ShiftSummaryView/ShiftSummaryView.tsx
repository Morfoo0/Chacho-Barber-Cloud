import { classNames } from "@/lib/utils/class-names";
import { formatDateTime } from "@/lib/utils/agenda-time";
import { formatCashDifference, formatPesos } from "@/lib/utils/format";
import { PAYMENT_METHOD_LABELS, PAYMENT_METHODS, SHIFT_TYPE_LABELS } from "@/lib/validations";
import type { ShiftSummary } from "@/services/caja";
import styles from "./ShiftSummaryView.module.css";

export interface ShiftSummaryViewProps {
  summary: ShiftSummary;
}

/**
 * Resumen de un turno: cobros por forma de pago, efectivo esperado y, si ya
 * cerró, contado y diferencia. Solo presentación (Server Component).
 */
export function ShiftSummaryView({ summary }: ShiftSummaryViewProps) {
  const closed = summary.status === "closed";
  const rows: Array<[string, string]> = [
    ["Fondo inicial", formatPesos(summary.openingFloat)],
    ...PAYMENT_METHODS.map((m): [string, string] => [
      `Cobros en ${PAYMENT_METHOD_LABELS[m].toLowerCase()}`,
      formatPesos(summary.totals[m]),
    ]),
    ["Propinas (incluidas arriba)", formatPesos(summary.tipsTotal)],
    [
      "Cargos por tarjeta",
      `${formatPesos(summary.cardFeesTotal)} (en efectivo: ${formatPesos(summary.cardFeesCash)})`,
    ],
    ["Descuentos", formatPesos(summary.discountsTotal)],
    [
      closed ? "Efectivo esperado al cerrar" : "Efectivo esperado ahora",
      formatPesos(summary.expectedCash),
    ],
  ];
  if (closed) {
    rows.push([
      "Efectivo contado",
      summary.countedCash === null ? "—" : formatPesos(summary.countedCash),
    ]);
  }

  return (
    <section className={styles.summary} aria-label={`Turno de ${summary.cashierName}`}>
      <p className={styles.meta}>
        {summary.shiftType
          ? `Turno de ${SHIFT_TYPE_LABELS[summary.shiftType].toLowerCase()}`
          : "Turno"}
        {" · "}
        {summary.cashierName}
        {" · abierto "}
        {formatDateTime(summary.openedAt)}
        {summary.closedAt ? ` · cerrado ${formatDateTime(summary.closedAt)}` : ""}
        {" · "}
        {summary.paymentsCount === 1 ? "1 cobro" : `${summary.paymentsCount} cobros`}
      </p>
      <dl className={styles.list}>
        {rows.map(([label, value]) => (
          <div key={label} className={styles.row}>
            <dt className={styles.term}>{label}</dt>
            <dd className={styles.value}>{value}</dd>
          </div>
        ))}
      </dl>
      {closed && summary.difference !== null ? (
        <p
          className={classNames(
            styles.difference,
            summary.difference === 0 ? styles.even : styles.off,
          )}
        >
          Diferencia: {formatCashDifference(summary.difference)}
          {summary.closingNotes ? ` · ${summary.closingNotes}` : ""}
        </p>
      ) : null}
    </section>
  );
}
