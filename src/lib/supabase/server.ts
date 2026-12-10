import { createServerClient } from "@supabase/ssr";
import { cookies } from "next/headers";
import { getSupabaseEnv } from "./env";
import "server-only";
/**
 * Cliente de Supabase para el servidor (Server Components, Route Handlers
 * y Server Actions). Lee y escribe la sesión en cookies.
 *
 * Crea un cliente nuevo en cada petición; no lo guardes en una variable global.
 */
export async function createClient() {
  const { url, publishableKey } = getSupabaseEnv();
  const cookieStore = await cookies();

  return createServerClient(url, publishableKey, {
    cookies: {
      getAll() {
        return cookieStore.getAll();
      },
      setAll(cookiesToSet) {
        try {
          for (const { name, value, options } of cookiesToSet) {
            cookieStore.set(name, value, options);
          }
        } catch {
          // Llamado desde un Server Component: ahí no se pueden escribir cookies.
          // El refresco de sesión se resolverá cuando se configure la autenticación.
        }
      },
    },
  });
}
