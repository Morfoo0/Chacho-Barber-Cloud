/**
 * Variables públicas de Supabase.
 *
 * Se leen con `process.env.NEXT_PUBLIC_*` de forma literal para que Next.js
 * pueda incrustarlas en el bundle del navegador.
 *
 * IMPORTANTE: aquí solo van la URL y la clave publishable. La clave
 * service_role / secret NUNCA debe leerse en código que llegue al navegador.
 */
export function getSupabaseEnv(): { url: string; publishableKey: string } {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;

  if (!url || !publishableKey) {
    throw new Error(
      "Faltan variables de entorno de Supabase. Crea .env.local a partir de .env.example " +
        "y define NEXT_PUBLIC_SUPABASE_URL y NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY.",
    );
  }

  return { url, publishableKey };
}
