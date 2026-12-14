"use client";

import { useState, useTransition } from "react";
import { FormField } from "@/components/forms/FormField";
import { SelectField } from "@/components/forms/SelectField";
import { Button } from "@/components/ui/Button";
import { formatPhone } from "@/lib/utils/format";
import styles from "./CustomerPicker.module.css";

export interface CustomerOption {
  id: string;
  fullName: string;
  phone: string;
}

export interface CustomerSearchResult {
  customers: CustomerOption[];
  error: string | null;
}

export interface CustomerPickerProps {
  id: string;
  value: CustomerOption | null;
  onChange: (customer: CustomerOption | null) => void;
  /** Server Action que busca por nombre o teléfono. */
  searchAction: (query: string) => Promise<CustomerSearchResult>;
  /** Abre la captura de un cliente nuevo. */
  onAddCustomer: () => void;
  required: boolean;
  error?: string | null;
}

/**
 * Busca y elige un cliente registrado. Si no aparece, "Agregar cliente" avisa a
 * quien usa este componente para que abra la captura (fuera del formulario).
 */
export function CustomerPicker({
  id,
  value,
  onChange,
  searchAction,
  onAddCustomer,
  required,
  error,
}: CustomerPickerProps) {
  const [query, setQuery] = useState("");
  const [result, setResult] = useState<CustomerSearchResult | null>(null);
  const [pending, startTransition] = useTransition();

  function search() {
    if (query.trim().length === 0) return;
    startTransition(async () => {
      const found = await searchAction(query);
      setResult(found);
    });
  }

  const found = result?.customers ?? [];
  const options = value && !found.some((c) => c.id === value.id) ? [value, ...found] : found;

  return (
    <div className={styles.picker}>
      <div className={styles.search}>
        <FormField
          id={`${id}-search`}
          type="search"
          label="Buscar cliente (nombre o teléfono)"
          autoComplete="off"
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          onKeyDown={(event) => {
            // Enter busca; no envía el formulario de la cita.
            if (event.key === "Enter") {
              event.preventDefault();
              search();
            }
          }}
          className={styles.searchField}
        />
        <Button variant="secondary" onClick={search} disabled={pending}>
          {pending ? "Buscando…" : "Buscar"}
        </Button>
        <Button variant="secondary" onClick={onAddCustomer}>
          Agregar cliente
        </Button>
      </div>
      <SelectField
        id={id}
        name="customerId"
        label={required ? "Cliente" : "Cliente (opcional)"}
        required={required}
        placeholder={required ? "Busca y elige un cliente" : "Sin cliente"}
        options={options.map((c) => ({
          value: c.id,
          label: `${c.fullName} · ${formatPhone(c.phone)}`,
        }))}
        value={value?.id ?? ""}
        onChange={(event) => onChange(options.find((c) => c.id === event.target.value) ?? null)}
        error={error ?? result?.error}
      />
      <p role="status" className={styles.hint}>
        {result && !result.error
          ? found.length === 0
            ? "Sin resultados. Si es nuevo, usa Agregar cliente."
            : `${found.length} ${found.length === 1 ? "cliente encontrado" : "clientes encontrados"}. Elígelo en la lista.`
          : ""}
      </p>
    </div>
  );
}
