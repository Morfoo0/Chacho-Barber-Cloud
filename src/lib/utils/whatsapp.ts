import { formatLongDate, formatTime } from "./agenda-time";
import { formatPesos } from "./format";

export interface AppointmentMessageInput {
  customerName: string | null;
  barberName: string;
  /** Inicio reservado (ISO). */
  scheduledAt: string;
  services: ReadonlyArray<{ name: string; quotedPrice: number }>;
}

/**
 * Texto de confirmación para copiar y pegar en WhatsApp, con barbero, hora,
 * servicio y costo. El sistema NO envía mensajes ni guarda este texto.
 */
export function buildAppointmentMessage({
  customerName,
  barberName,
  scheduledAt,
  services,
}: AppointmentMessageInput): string {
  const total = services.reduce((sum, service) => sum + service.quotedPrice, 0);
  return [
    `${customerName ? `Hola, ${customerName}.` : "Hola."} Tu cita en El Chacho Barber Spa:`,
    "",
    `Barbero: ${barberName}`,
    `Fecha: ${formatLongDate(scheduledAt)}`,
    `Hora: ${formatTime(scheduledAt)}`,
    `Servicio: ${services.map((service) => service.name).join(" + ")}`,
    `Costo: ${formatPesos(total)}`,
  ].join("\n");
}
