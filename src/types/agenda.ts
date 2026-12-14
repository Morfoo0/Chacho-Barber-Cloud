import type { AppointmentStatus } from "@/lib/validations";

/** Barbero, tal como se muestra en una columna de la agenda. */
export interface Barber {
  id: string;
  displayName: string;
  isActive: boolean;
}

export interface AppointmentServiceItem {
  serviceId: string;
  name: string;
  /** Costo informado al cliente, en pesos. */
  quotedPrice: number;
}

/** Cita o walk-in. Los instantes son textos ISO, como los devuelve la base. */
export interface Appointment {
  id: string;
  barberId: string;
  /** Nulo solo en walk-ins. */
  customerId: string | null;
  customerName: string | null;
  customerPhone: string | null;
  /** Horario reservado. */
  scheduledAt: string;
  endsAt: string;
  /** Hora real, puesta por la base. */
  startedAt: string | null;
  finishedAt: string | null;
  status: AppointmentStatus;
  isWalkIn: boolean;
  isOutsideHours: boolean;
  notes: string | null;
  createdBy: string;
  updatedAt: string;
  /** Cuándo y quién (perfil) la canceló; los pone la base. */
  cancelledAt: string | null;
  cancelledBy: string | null;
  cancellationReason: string | null;
  services: AppointmentServiceItem[];
}
