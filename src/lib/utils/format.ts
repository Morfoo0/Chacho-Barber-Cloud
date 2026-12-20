const PESOS = new Intl.NumberFormat("es-MX", {
  style: "currency",
  currency: "MXN",
  minimumFractionDigits: 0,
  maximumFractionDigits: 0,
});

/** Pesos enteros, p. ej. 170 → "$170". */
export function formatPesos(amount: number): string {
  return PESOS.format(amount);
}

/** Teléfono de 10 dígitos para mostrar, p. ej. "5550100001" → "555 010 0001". */
export function formatPhone(phone: string): string {
  const digits = phone.trim();
  if (!/^\d{10}$/.test(digits)) return digits;
  return `${digits.slice(0, 3)} ${digits.slice(3, 6)} ${digits.slice(6)}`;
}

/** Diferencia de un cierre de caja (contado − esperado): "Cuadra…", "Faltan $3" o "Sobran $5". */
export function formatCashDifference(difference: number): string {
  if (difference === 0) return "Cuadra: sin diferencia";
  return difference < 0
    ? `Faltan ${formatPesos(-difference)}`
    : `Sobran ${formatPesos(difference)}`;
}
