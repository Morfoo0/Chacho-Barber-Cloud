"use client";

import { startTransition, useActionState, useId, useState, type FormEvent } from "react";
import { FormField } from "@/components/forms/FormField";
import { SelectField } from "@/components/forms/SelectField";
import { Button } from "@/components/ui/Button";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { formatPesos } from "@/lib/utils/format";
import {
  cardFeeFor,
  DISCOUNT_REASON_MAX_LENGTH,
  isPaymentMethod,
  parseWholePesos,
  partTotal,
  PAYMENT_METHOD_LABELS,
  PAYMENT_METHODS,
  TERMINAL_VOUCHER_MAX_LENGTH,
  type ChargeFieldErrors,
} from "@/lib/validations";
import styles from "./ChargeForm.module.css";

export interface ChargeFormState {
  error: string | null;
  fieldErrors: ChargeFieldErrors;
}

export interface DiscountFormState {
  error: string | null;
  fieldErrors: { amount?: string; reason?: string };
}

export interface ChargeFormProps {
  appointmentId: string;
  serviceNames: string;
  barberName: string;
  /** Precio del servicio (suma de lo informado al cliente), en pesos. */
  price: number;
  /** Descuento autorizado por el administrador; nulo si no hay. */
  discount: { amount: number; reason: string } | null;
  /** Cargo por tarjeta vigente (cash_settings). */
  cardFee: number;
  /** Solo el administrador registra descuentos (0019). */
  canAuthorizeDiscount: boolean;
  action: (state: ChargeFormState, formData: FormData) => Promise<ChargeFormState>;
  discountAction: (state: DiscountFormState, formData: FormData) => Promise<DiscountFormState>;
}

const METHOD_OPTIONS = PAYMENT_METHODS.map((m) => ({ value: m, label: PAYMENT_METHOD_LABELS[m] }));

interface PartState {
  method: string;
  tip: string;
  cardFeeMethod: "card" | "cash";
  voucher: string;
}

function methodLabel(method: string): string {
  return isPaymentMethod(method) ? PAYMENT_METHOD_LABELS[method] : "sin elegir";
}

const EMPTY_PART: PartState = { method: "", tip: "", cardFeeMethod: "card", voucher: "" };

/**
 * Cobro de una cita terminada: servicio, precio, barbero, forma de pago,
 * propina, cargo por tarjeta y total. Un pago mixto se registra como dos cobros
 * separados (uno por forma de pago), en una sola operación. La base recalcula
 * todo (precio, descuento, cargo y comisión); aquí solo se muestra.
 */
export function ChargeForm({
  appointmentId,
  serviceNames,
  barberName,
  price,
  discount,
  cardFee,
  canAuthorizeDiscount,
  action,
  discountAction,
}: ChargeFormProps) {
  const [state, formAction, pending] = useActionState(action, { error: null, fieldErrors: {} });
  const baseId = useId();
  const [mixed, setMixed] = useState(false);
  const [amount1, setAmount1] = useState("");
  const [part1, setPart1] = useState<PartState>({ ...EMPTY_PART, method: "cash" });
  const [part2, setPart2] = useState<PartState>({ ...EMPTY_PART, method: "card" });

  const due = price - (discount?.amount ?? 0);
  const first = mixed ? (parseWholePesos(amount1) ?? 0) : due;
  const second = mixed ? Math.max(due - first, 0) : 0;
  const tip1 = parseWholePesos(part1.tip, 0) ?? 0;
  const tip2 = parseWholePesos(part2.tip, 0) ?? 0;
  const total1 = partTotal(first, tip1, part1.method, cardFee);
  const total2 = mixed ? partTotal(second, tip2, part2.method, cardFee) : 0;
  const cashIn = [
    { part: part1, total: total1 },
    ...(mixed ? [{ part: part2, total: total2 }] : []),
  ].reduce((sum, { part, total }) => {
    if (part.method === "cash") return sum + total;
    if (part.method === "card" && part.cardFeeMethod === "cash") return sum + cardFee;
    return sum;
  }, 0);

  // Con onSubmit React no reinicia el formulario: si hay un error, lo capturado se conserva.
  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formData = new FormData(event.currentTarget);
    startTransition(() => formAction(formData));
  }

  const partFields = (
    n: 1 | 2,
    part: PartState,
    setPart: (next: PartState) => void,
    amount: number,
  ) => {
    const errors = state.fieldErrors;
    const fee = cardFeeFor(part.method, cardFee);
    return (
      <fieldset className={styles.part}>
        <legend className={styles.legend}>{mixed ? `Forma de pago ${n}` : "Forma de pago"}</legend>
        <SelectField
          id={`${baseId}-method${n}`}
          name={`method${n}`}
          label="Método"
          required
          options={METHOD_OPTIONS}
          value={part.method}
          onChange={(event) => setPart({ ...part, method: event.target.value })}
          error={errors[`method${n}`]}
        />
        {mixed && n === 1 ? (
          <FormField
            id={`${baseId}-amount1`}
            name="amount1"
            label="Del servicio, con este método"
            inputMode="numeric"
            autoComplete="off"
            required
            value={amount1}
            onChange={(event) => setAmount1(event.target.value)}
            error={errors.amount1}
          />
        ) : null}
        {mixed && n === 2 ? (
          <p className={styles.computed}>
            Del servicio, con este método: <strong>{formatPesos(amount)}</strong> (el resto)
          </p>
        ) : null}
        <FormField
          id={`${baseId}-tip${n}`}
          name={`tip${n}`}
          label="Propina (opcional)"
          inputMode="numeric"
          autoComplete="off"
          placeholder="0"
          value={part.tip}
          onChange={(event) => setPart({ ...part, tip: event.target.value })}
          error={errors[`tip${n}`]}
        />
        {part.method === "card" ? (
          <>
            <fieldset className={styles.radios}>
              <legend className={styles.radioLegend}>
                Cargo por tarjeta de {formatPesos(fee)}: ¿cómo lo paga?
              </legend>
              {(["card", "cash"] as const).map((value) => (
                <label key={value} className={styles.radio}>
                  <input
                    type="radio"
                    name={`cardFeeMethod${n}`}
                    value={value}
                    checked={part.cardFeeMethod === value}
                    onChange={() => setPart({ ...part, cardFeeMethod: value })}
                  />
                  {value === "card" ? "Con la tarjeta" : "En efectivo"}
                </label>
              ))}
            </fieldset>
            <FormField
              id={`${baseId}-voucher${n}`}
              name={`voucher${n}`}
              label="Número de recibo de la terminal"
              autoComplete="off"
              required
              maxLength={TERMINAL_VOUCHER_MAX_LENGTH}
              value={part.voucher}
              onChange={(event) => setPart({ ...part, voucher: event.target.value })}
              error={errors[`voucher${n}`]}
            />
          </>
        ) : null}
      </fieldset>
    );
  };

  return (
    <div className={styles.container}>
      <dl className={styles.details}>
        <div>
          <dt className={styles.term}>Servicio</dt>
          <dd className={styles.definition}>{serviceNames}</dd>
        </div>
        <div>
          <dt className={styles.term}>Barbero</dt>
          <dd className={styles.definition}>{barberName}</dd>
        </div>
        <div>
          <dt className={styles.term}>Precio</dt>
          <dd className={styles.definition}>{formatPesos(price)}</dd>
        </div>
        {discount ? (
          <div>
            <dt className={styles.term}>Descuento autorizado</dt>
            <dd className={styles.definition}>
              −{formatPesos(discount.amount)} · {discount.reason}
            </dd>
          </div>
        ) : null}
      </dl>

      {canAuthorizeDiscount && !discount ? (
        <DiscountForm appointmentId={appointmentId} price={price} action={discountAction} />
      ) : null}

      <form onSubmit={handleSubmit} noValidate className={styles.form}>
        <input type="hidden" name="id" value={appointmentId} />
        <input type="hidden" name="mode" value={mixed ? "mixed" : "single"} />

        <fieldset className={styles.radios}>
          <legend className={styles.radioLegend}>¿Cómo paga?</legend>
          <label className={styles.radio}>
            <input
              type="radio"
              name="paymentMode"
              checked={!mixed}
              onChange={() => setMixed(false)}
            />
            Una forma de pago
          </label>
          <label className={styles.radio}>
            <input
              type="radio"
              name="paymentMode"
              checked={mixed}
              onChange={() => setMixed(true)}
            />
            Pago mixto (dos cobros)
          </label>
        </fieldset>

        {partFields(1, part1, setPart1, first)}
        {mixed ? partFields(2, part2, setPart2, second) : null}

        <div className={styles.totals} aria-live="polite">
          {mixed ? (
            <>
              <p className={styles.line}>
                Cobro 1 ({methodLabel(part1.method)}): {formatPesos(total1)}
              </p>
              <p className={styles.line}>
                Cobro 2 ({methodLabel(part2.method)}): {formatPesos(total2)}
              </p>
            </>
          ) : null}
          <p className={styles.total}>Total: {formatPesos(total1 + total2)}</p>
          <p className={styles.line}>Entra en efectivo a la caja: {formatPesos(cashIn)}</p>
        </div>

        <ErrorMessage message={state.error} />
        <Button type="submit" disabled={pending}>
          {pending ? "Cobrando…" : `Cobrar ${formatPesos(total1 + total2)}`}
        </Button>
      </form>
    </div>
  );
}

function DiscountForm({
  appointmentId,
  price,
  action,
}: {
  appointmentId: string;
  price: number;
  action: ChargeFormProps["discountAction"];
}) {
  const [state, formAction, pending] = useActionState(action, { error: null, fieldErrors: {} });
  const baseId = useId();

  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formData = new FormData(event.currentTarget);
    startTransition(() => formAction(formData));
  }

  return (
    <details className={styles.discount}>
      <summary className={styles.summary}>Registrar descuento (administrador)</summary>
      <form onSubmit={handleSubmit} noValidate className={styles.discountForm}>
        <input type="hidden" name="id" value={appointmentId} />
        <input type="hidden" name="price" value={price} />
        <FormField
          id={`${baseId}-amount`}
          name="amount"
          label="Descuento en pesos"
          inputMode="numeric"
          autoComplete="off"
          required
          error={state.fieldErrors.amount}
          className={styles.field}
        />
        <FormField
          id={`${baseId}-reason`}
          name="reason"
          label="Motivo"
          autoComplete="off"
          required
          maxLength={DISCOUNT_REASON_MAX_LENGTH}
          error={state.fieldErrors.reason}
          className={styles.field}
        />
        <ErrorMessage message={state.error} />
        <Button type="submit" variant="secondary" disabled={pending}>
          {pending ? "Guardando…" : "Guardar descuento"}
        </Button>
      </form>
    </details>
  );
}
