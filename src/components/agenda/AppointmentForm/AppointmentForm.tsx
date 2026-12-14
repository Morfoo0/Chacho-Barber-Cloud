"use client";

import { startTransition, useActionState, useId, useState, type FormEvent } from "react";
import {
  CustomerPicker,
  type CustomerOption,
  type CustomerSearchResult,
} from "@/components/agenda/CustomerPicker";
import { CustomerForm, type CustomerFormState } from "@/components/forms/CustomerForm";
import { FormField } from "@/components/forms/FormField";
import { SelectField, type SelectOption } from "@/components/forms/SelectField";
import { Button } from "@/components/ui/Button";
import { Dialog } from "@/components/ui/Dialog";
import { ErrorMessage } from "@/components/ui/ErrorMessage";
import { formatPesos } from "@/lib/utils/format";
import { APPOINTMENT_NOTES_MAX_LENGTH, type AppointmentFieldErrors } from "@/lib/validations";
import styles from "./AppointmentForm.module.css";

export interface AppointmentServiceOption {
  id: string;
  name: string;
  price: number;
  durationMinutes: number;
  sectionId: string;
  sectionName: string;
}

export interface AppointmentFormValues {
  barberId: string;
  customer: CustomerOption | null;
  serviceIds: string[];
  /** "AAAA-MM-DD" y "HH:MM", en la hora de la barbería. */
  date: string;
  time: string;
  notes: string;
}

export interface AppointmentFormState {
  /** Mensaje general (traslape, permiso, red), seguro para el usuario. */
  error: string | null;
  fieldErrors: AppointmentFieldErrors;
}

export interface AppointmentFormProps {
  /** Server Action que valida y guarda; si sale bien, redirige a la cita. */
  action: (state: AppointmentFormState, formData: FormData) => Promise<AppointmentFormState>;
  searchCustomersAction: (query: string) => Promise<CustomerSearchResult>;
  /** Server Action que da de alta un cliente desde "Agregar cliente". */
  createCustomerAction: (
    state: CustomerFormState,
    formData: FormData,
  ) => Promise<CustomerFormState>;
  /** Para editar: id de la cita (se envía como campo oculto "id"). */
  appointmentId?: string;
  /** Día que se está viendo: a dónde volver si el formulario no incluye la fecha. */
  day?: string;
  barbers: ReadonlyArray<SelectOption>;
  /** Ordenados por sección: se agrupan en el orden en que llegan. */
  services: ReadonlyArray<AppointmentServiceOption>;
  initialValues: AppointmentFormValues;
  /** Falso solo en walk-ins. */
  requireCustomer: boolean;
  /** Falso en un walk-in (hora de la base) o si la cita ya empezó. */
  showTime: boolean;
  /** Falso para usar la fecha de `initialValues` sin pedirla (panel de la agenda). */
  showDate?: boolean;
  /** Falso en las capturas rápidas. */
  showNotes?: boolean;
  submitLabel: string;
  pendingLabel: string;
}

const INITIAL_STATE: AppointmentFormState = { error: null, fieldErrors: {} };

function groupBySection(services: ReadonlyArray<AppointmentServiceOption>) {
  const groups = new Map<string, { name: string; services: AppointmentServiceOption[] }>();
  for (const service of services) {
    const group = groups.get(service.sectionId) ?? { name: service.sectionName, services: [] };
    group.services.push(service);
    groups.set(service.sectionId, group);
  }
  return [...groups];
}

/**
 * Crear una cita, registrar un walk-in o editar. La validación real ocurre en
 * el servidor; los permisos y los traslapes, en la base.
 */
export function AppointmentForm({
  action,
  searchCustomersAction,
  createCustomerAction,
  appointmentId,
  day,
  barbers,
  services,
  initialValues,
  requireCustomer,
  showTime,
  showDate = true,
  showNotes = true,
  submitLabel,
  pendingLabel,
}: AppointmentFormProps) {
  const [state, formAction, pending] = useActionState(action, INITIAL_STATE);
  const [values, setValues] = useState(initialValues);
  const [addingCustomer, setAddingCustomer] = useState(false);
  const baseId = useId();

  function update(changes: Partial<AppointmentFormValues>) {
    setValues((current) => ({ ...current, ...changes }));
  }

  // Con onSubmit (en vez de action) React no reinicia el formulario al terminar:
  // si hay un traslape, lo capturado se conserva.
  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formData = new FormData(event.currentTarget);
    startTransition(() => formAction(formData));
  }

  const selected = services.filter((service) => values.serviceIds.includes(service.id));
  const minutes = selected.reduce((sum, service) => sum + service.durationMinutes, 0);
  const servicesErrorId = `${baseId}-services-error`;

  return (
    <>
      <form onSubmit={handleSubmit} noValidate className={styles.form}>
        {appointmentId ? <input type="hidden" name="id" value={appointmentId} /> : null}
        {day ? <input type="hidden" name="day" value={day} /> : null}
        <ErrorMessage message={state.error} />
        <div className={styles.fields}>
          <SelectField
            id={`${baseId}-barber`}
            name="barberId"
            label="Barbero"
            required
            placeholder="Elige un barbero"
            options={barbers}
            value={values.barberId}
            onChange={(event) => update({ barberId: event.target.value })}
            error={state.fieldErrors.barberId}
          />
          {showTime ? (
            <>
              {showDate ? (
                <FormField
                  id={`${baseId}-date`}
                  name="date"
                  type="date"
                  label="Fecha"
                  required
                  value={values.date}
                  onChange={(event) => update({ date: event.target.value })}
                  error={state.fieldErrors.date}
                />
              ) : (
                <input type="hidden" name="date" value={values.date} />
              )}
              <FormField
                id={`${baseId}-time`}
                name="time"
                type="time"
                label="Hora de inicio"
                required
                value={values.time}
                onChange={(event) => update({ time: event.target.value })}
                error={state.fieldErrors.time}
              />
            </>
          ) : null}
        </div>
        <CustomerPicker
          id={`${baseId}-customer`}
          value={values.customer}
          onChange={(customer) => update({ customer })}
          searchAction={searchCustomersAction}
          onAddCustomer={() => setAddingCustomer(true)}
          required={requireCustomer}
          error={state.fieldErrors.customerId}
        />
        <fieldset
          className={styles.services}
          aria-describedby={state.fieldErrors.serviceIds ? servicesErrorId : undefined}
        >
          <legend className={styles.legend}>Servicios</legend>
          {services.length === 0 ? (
            <p className={styles.hint}>No hay servicios activos en el catálogo.</p>
          ) : null}
          {groupBySection(services).map(([sectionId, section]) => (
            <div
              key={sectionId}
              role="group"
              aria-labelledby={`${baseId}-section-${sectionId}`}
              className={styles.section}
            >
              <p id={`${baseId}-section-${sectionId}`} className={styles.sectionName}>
                {section.name}
              </p>
              {section.services.map((service) => (
                <label key={service.id} className={styles.service}>
                  <input
                    type="checkbox"
                    name="serviceIds"
                    value={service.id}
                    checked={values.serviceIds.includes(service.id)}
                    onChange={(event) =>
                      update({
                        serviceIds: event.target.checked
                          ? [...values.serviceIds, service.id]
                          : values.serviceIds.filter((id) => id !== service.id),
                      })
                    }
                  />
                  {service.name} · {formatPesos(service.price)} · {service.durationMinutes} min
                </label>
              ))}
            </div>
          ))}
          {minutes > 0 ? <p className={styles.hint}>Duración total: {minutes} minutos.</p> : null}
          {state.fieldErrors.serviceIds ? (
            <p id={servicesErrorId} className={styles.error}>
              {state.fieldErrors.serviceIds}
            </p>
          ) : null}
        </fieldset>
        {showNotes ? (
          <FormField
            id={`${baseId}-notes`}
            name="notes"
            label="Notas"
            autoComplete="off"
            maxLength={APPOINTMENT_NOTES_MAX_LENGTH}
            value={values.notes}
            onChange={(event) => update({ notes: event.target.value })}
            error={state.fieldErrors.notes}
          />
        ) : null}
        <div>
          <Button type="submit" disabled={pending}>
            {pending ? pendingLabel : submitLabel}
          </Button>
        </div>
      </form>
      {/* Fuera del formulario de la cita: HTML no permite formularios anidados. */}
      {addingCustomer ? (
        <Dialog title="Agregar cliente" onClose={() => setAddingCustomer(false)}>
          <CustomerForm
            action={createCustomerAction}
            showNotes={false}
            onSaved={(customer) => {
              update({ customer });
              setAddingCustomer(false);
            }}
            submitLabel="Guardar cliente"
            pendingLabel="Guardando…"
          />
        </Dialog>
      ) : null}
    </>
  );
}
