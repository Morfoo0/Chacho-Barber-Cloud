import "server-only";
import { createClient } from "@/lib/supabase/server";
import { createAppError, toAppError, type AppError, type Result } from "@/lib/utils/errors";
import type { CustomerInput, CustomerSearch } from "@/lib/validations";

/**
 * Clientes (tabla `customers`). Usa el cliente de servidor con la clave
 * publicable y la sesión del usuario: la base decide qué puede hacer
 * (migraciones 0014, 0016 y 0017):
 *   * consultar: barbero activo, cajero (con o sin turno), administrador y
 *     encargado;
 *   * dar de alta: los mismos, menos el encargado;
 *   * editar nombre, teléfono y notas: cajero en turno y administrador;
 *   * borrar: nadie (aquí no existe esa función).
 */

/** Máximo de clientes que se muestran por búsqueda. */
export const CUSTOMER_LIST_LIMIT = 50;

const CUSTOMER_COLUMNS = "id, full_name, phone, notes, created_at";

export interface Customer {
  id: string;
  fullName: string;
  /** 10 dígitos. */
  phone: string;
  notes: string | null;
  createdAt: string;
}

const DUPLICATE_PHONE_MESSAGE = "Ya existe un cliente con ese teléfono.";

function toCustomer(row: unknown): Customer | null {
  if (typeof row !== "object" || row === null) return null;
  const r = row as Record<string, unknown>;
  if (
    typeof r.id !== "string" ||
    typeof r.full_name !== "string" ||
    typeof r.phone !== "string" ||
    typeof r.created_at !== "string"
  ) {
    return null;
  }
  return {
    id: r.id,
    fullName: r.full_name,
    phone: r.phone.trim(),
    notes: typeof r.notes === "string" ? r.notes : null,
    createdAt: r.created_at,
  };
}

/** Escapa los comodines de LIKE para que el texto se busque literal. */
function escapeLike(text: string): string {
  return text.replace(/[\\%_]/g, (char) => `\\${char}`);
}

function failure<T>(
  context: string,
  error: unknown,
  messages: Partial<Record<string, string>> = {},
): Result<T> {
  const appError: AppError = toAppError(error);
  console.error(`[clientes] ${context}: ${appError.technicalMessage}`);
  const userMessage = messages[appError.code];
  return {
    ok: false,
    error: userMessage ? { ...appError, userMessage } : appError,
  };
}

/** Busca clientes por nombre parcial o por prefijo de teléfono (ver parseCustomerSearch). */
export async function searchCustomers(search: CustomerSearch): Promise<Result<Customer[]>> {
  try {
    const supabase = await createClient();
    let query = supabase
      .from("customers")
      .select(CUSTOMER_COLUMNS)
      .order("full_name", { ascending: true })
      .limit(CUSTOMER_LIST_LIMIT);

    if (search.kind === "name") {
      query = query.ilike("full_name", `%${escapeLike(search.term)}%`);
    } else if (search.kind === "phone") {
      // Solo dígitos: no hace falta escapar.
      query = query.like("phone", `${search.digits}%`);
    }

    const { data, error } = await query;
    if (error) return failure("No se pudo buscar clientes", error);

    const rows: unknown[] = Array.isArray(data) ? data : [];
    return { ok: true, value: rows.map(toCustomer).filter((c): c is Customer => c !== null) };
  } catch (error) {
    return failure("Error inesperado al buscar clientes", error);
  }
}

/** Da de alta un cliente a nombre del usuario de la sesión. */
export async function createCustomer(
  input: CustomerInput,
  createdBy: string,
): Promise<Result<Customer>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("customers")
      .insert({
        full_name: input.fullName,
        phone: input.phone,
        notes: input.notes,
        created_by: createdBy,
      })
      .select(CUSTOMER_COLUMNS)
      .single();

    if (error) {
      return failure("No se pudo registrar el cliente", error, {
        CONFLICT: DUPLICATE_PHONE_MESSAGE,
        FORBIDDEN: "No tienes permiso para registrar clientes.",
      });
    }
    const customer = toCustomer(data);
    if (!customer)
      return failure("Respuesta inesperada al registrar", "fila sin el formato esperado");
    return { ok: true, value: customer };
  } catch (error) {
    return failure("Error inesperado al registrar el cliente", error);
  }
}

/** Edita nombre, teléfono y notas. La base solo lo permite al cajero en turno y al administrador. */
export async function updateCustomer(id: string, input: CustomerInput): Promise<Result<Customer>> {
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("customers")
      .update({ full_name: input.fullName, phone: input.phone, notes: input.notes })
      .eq("id", id)
      .select(CUSTOMER_COLUMNS)
      .maybeSingle();

    if (error) {
      return failure("No se pudo editar el cliente", error, {
        CONFLICT: DUPLICATE_PHONE_MESSAGE,
        FORBIDDEN: "No tienes permiso para editar clientes.",
      });
    }
    // Sin fila: no existe o RLS no deja editarla (p. ej. un barbero).
    const customer = toCustomer(data);
    if (!customer) {
      const appError = createAppError(
        "FORBIDDEN",
        `[clientes] UPDATE sin filas para ${id}`,
        "No se pudo editar: el cliente no existe o no tienes permiso para editarlo.",
      );
      console.error(appError.technicalMessage);
      return { ok: false, error: appError };
    }
    return { ok: true, value: customer };
  } catch (error) {
    return failure("Error inesperado al editar el cliente", error);
  }
}

/** Tope de citas que se leen para calcular la última visita de una página de clientes. */
const LAST_VISIT_ROW_LIMIT = 1000;

/**
 * Última visita (cita terminada o cobrada) de cada cliente, en ISO, por id. Un
 * cliente sin visitas no aparece. La base decide qué citas ve cada quien (0015 y
 * 0017): un barbero solo recibe las suyas, así que para él es la última visita
 * CON ÉL, y no puede saber si hubo otra con otro barbero.
 *
 * Lee las citas más recientes primero, hasta LAST_VISIT_ROW_LIMIT: con muchísimo
 * historial, a un cliente que no viene hace tiempo podría faltarle la fecha.
 */
export async function listLastVisits(
  customerIds: ReadonlyArray<string>,
): Promise<Result<Map<string, string>>> {
  if (customerIds.length === 0) return { ok: true, value: new Map() };
  try {
    const supabase = await createClient();
    const { data, error } = await supabase
      .from("appointments")
      .select("customer_id, scheduled_at")
      .in("customer_id", [...customerIds])
      .in("status", ["completed", "paid"])
      .order("scheduled_at", { ascending: false })
      .limit(LAST_VISIT_ROW_LIMIT);
    if (error) return failure("No se pudieron leer las últimas visitas", error);

    const lastVisits = new Map<string, string>();
    for (const row of Array.isArray(data) ? (data as unknown[]) : []) {
      if (typeof row !== "object" || row === null) continue;
      const { customer_id: customerId, scheduled_at: scheduledAt } = row as Record<string, unknown>;
      // Vienen de la más reciente a la más antigua: la primera de cada cliente es la última visita.
      if (
        typeof customerId === "string" &&
        typeof scheduledAt === "string" &&
        !lastVisits.has(customerId)
      ) {
        lastVisits.set(customerId, scheduledAt);
      }
    }
    return { ok: true, value: lastVisits };
  } catch (error) {
    return failure("Error inesperado al leer las últimas visitas", error);
  }
}
