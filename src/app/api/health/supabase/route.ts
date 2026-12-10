/**
 * Verificación temporal de conexión con Supabase (Sprint 1).
 *
 * GET /api/health/supabase
 *
 * 1. Inicializa el cliente de servidor con las variables de entorno.
 * 2. Consulta el endpoint de salud de Supabase Auth usando la clave publishable,
 *    lo que confirma que la URL responde y que la clave es aceptada.
 *
 * No depende de ninguna tabla. Se puede borrar esta carpeta
 * (src/app/api/health) sin afectar el resto del proyecto.
 */
import { NextResponse } from "next/server";
import { getSupabaseEnv } from "@/lib/supabase/env";
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

export async function GET() {
  let url: string;
  let publishableKey: string;

  try {
    ({ url, publishableKey } = getSupabaseEnv());
    await createClient();
  } catch (error) {
    return NextResponse.json(
      {
        ok: false,
        step: "client_init",
        message: error instanceof Error ? error.message : "Error desconocido",
      },
      { status: 500 },
    );
  }

  try {
    const response = await fetch(`${url}/auth/v1/health`, {
      headers: { apikey: publishableKey },
      cache: "no-store",
      signal: AbortSignal.timeout(8000),
    });

    if (!response.ok) {
      return NextResponse.json(
        {
          ok: false,
          step: "connection",
          status: response.status,
          message:
            response.status === 401 || response.status === 403
              ? "Supabase respondió, pero rechazó la clave publishable."
              : "Supabase respondió con un error.",
        },
        { status: 502 },
      );
    }

    return NextResponse.json({
      ok: true,
      message: "Cliente de Supabase inicializado y conexión verificada.",
      supabaseUrl: url,
      authStatus: response.status,
    });
  } catch (error) {
    return NextResponse.json(
      {
        ok: false,
        step: "connection",
        message: error instanceof Error ? error.message : "No se pudo conectar con Supabase.",
      },
      { status: 502 },
    );
  }
}
