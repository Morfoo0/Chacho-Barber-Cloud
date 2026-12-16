/**
 * Fechas y horas de la agenda. La base guarda instantes (timestamptz); aquí se
 * convierten a la hora de la barbería. Funciones puras, sin dependencias.
 */

/** Zona horaria de la barbería. La misma que usa la migración 0015. */
export const BUSINESS_TIME_ZONE = "America/Mazatlan";

/** Filas de la cuadrícula, en minutos. Las citas no se ajustan a ellas. */
export const GRID_SLOT_MINUTES = 15;

const MINUTE_MS = 60_000;
const DAY_MS = 24 * 60 * MINUTE_MS;

const PARTS = new Intl.DateTimeFormat("en-US", {
  timeZone: BUSINESS_TIME_ZONE,
  hourCycle: "h23",
  year: "numeric",
  month: "2-digit",
  day: "2-digit",
  hour: "2-digit",
  minute: "2-digit",
  second: "2-digit",
});

const TIME = new Intl.DateTimeFormat("es-MX", {
  timeZone: BUSINESS_TIME_ZONE,
  hour: "numeric",
  minute: "2-digit",
  hour12: true,
});

const LONG_DATE = new Intl.DateTimeFormat("es-MX", {
  timeZone: BUSINESS_TIME_ZONE,
  weekday: "long",
  day: "numeric",
  month: "long",
  year: "numeric",
});

function localParts(instant: Date): Record<string, string> {
  return Object.fromEntries(PARTS.formatToParts(instant).map((p) => [p.type, p.value]));
}

/** Instante actual. Aparte para no llamar al reloj dentro de un componente. */
export function currentInstant(): Date {
  return new Date();
}

/** Fecha local de la barbería, "AAAA-MM-DD". */
export function toLocalDate(instant: Date): string {
  const p = localParts(instant);
  return `${p.year}-${p.month}-${p.day}`;
}

/** Hora local de la barbería, "HH:MM" (formato de <input type="time">). */
export function toLocalTime(instant: Date): string {
  const p = localParts(instant);
  return `${p.hour}:${p.minute}`;
}

/** ¿Es una fecha real con formato "AAAA-MM-DD"? */
export function isLocalDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().slice(0, 10) === value;
}

/** ¿Es una hora "HH:MM" de 24 horas? */
export function isLocalTime(value: string): boolean {
  return /^([01]\d|2[0-3]):[0-5]\d$/.test(value);
}

/** Suma días a una fecha "AAAA-MM-DD". */
export function addDays(date: string, days: number): string {
  return new Date(Date.parse(`${date}T00:00:00Z`) + days * DAY_MS).toISOString().slice(0, 10);
}

/** Diferencia entre la hora local y UTC en ese instante, en milisegundos. */
function zoneOffsetMs(instantMs: number): number {
  const p = localParts(new Date(instantMs));
  const local = Date.UTC(
    Number(p.year),
    Number(p.month) - 1,
    Number(p.day),
    Number(p.hour),
    Number(p.minute),
    Number(p.second),
  );
  return local - Math.floor(instantMs / 1000) * 1000;
}

/**
 * Convierte fecha y hora de la barbería al instante correspondiente.
 *
 * @example
 * localToInstant("2026-12-14", "10:00").toISOString(); // "2026-12-14T17:00:00.000Z"
 */
export function localToInstant(date: string, time: string): Date {
  const asUtc = Date.parse(`${date}T${time}:00Z`);
  const firstGuess = asUtc - zoneOffsetMs(asUtc);
  // Segunda pasada: por si el desfase cambia justo entre ambos instantes.
  return new Date(asUtc - zoneOffsetMs(firstGuess));
}

/** Inicio (incluido) y fin (excluido) del día local, para filtrar citas. */
export function localDayRange(date: string): { start: Date; end: Date } {
  return { start: localToInstant(date, "00:00"), end: localToInstant(addDays(date, 1), "00:00") };
}

/** Horario normal que se muestra, en minutos desde medianoche. Solo visual. */
export function businessHours(date: string): { open: number; close: number } {
  const isSunday = new Date(`${date}T00:00:00Z`).getUTCDay() === 0;
  return isSunday ? { open: 10 * 60, close: 15 * 60 } : { open: 8 * 60, close: 20 * 60 };
}

/** Minutos entre la medianoche local de `date` y el instante. */
export function minutesIntoDay(date: string, iso: string): number {
  return (Date.parse(iso) - localToInstant(date, "00:00").getTime()) / MINUTE_MS;
}

/** Hora para mostrar, p. ej. "10:00 a.m.". */
export function formatTime(iso: string): string {
  return TIME.format(new Date(iso));
}

/** Fecha para mostrar, p. ej. "lunes, 14 de diciembre de 2026". */
export function formatLongDate(iso: string): string {
  return LONG_DATE.format(new Date(iso));
}

/** Fecha corta para mostrar, p. ej. "14/12/2026". */
export function formatShortDate(iso: string): string {
  const [year, month, day] = toLocalDate(new Date(iso)).split("-");
  return `${day}/${month}/${year}`;
}

/** Fecha corta y hora para mostrar, p. ej. "14/12/2026, 10:00 a.m.". */
export function formatDateTime(iso: string): string {
  return `${formatShortDate(iso)}, ${formatTime(iso)}`;
}

/** Etiqueta de una hora de la cuadrícula a partir de minutos, p. ej. 570 → "09:30". */
export function formatGridMinutes(minutes: number): string {
  const inDay = ((minutes % 1440) + 1440) % 1440;
  const hours = String(Math.floor(inDay / 60)).padStart(2, "0");
  return `${hours}:${String(inDay % 60).padStart(2, "0")}`;
}

/** Enlace a la agenda de un día y, si se indica, con el detalle de una cita abierto. */
export function agendaHref(date: string, appointmentId?: string): string {
  return `/agenda?fecha=${date}${appointmentId ? `&cita=${appointmentId}` : ""}`;
}
