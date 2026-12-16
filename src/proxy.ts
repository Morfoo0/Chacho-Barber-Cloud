import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { getSupabaseEnv } from "@/lib/supabase/env";

/**
 * Proxy de Next.js 16 (antes middleware.ts). En cada petición:
 *   1. Refresca la sesión de Supabase y reescribe las cookies si cambiaron.
 *   2. Redirige a /login cualquier ruta protegida sin sesión válida.
 *   3. Redirige a /agenda a quien ya tiene sesión y abre /login.
 *   4. Si el perfil está desactivado (0018), cierra su sesión y lo manda a
 *      /login: un usuario inactivo no puede seguir dentro. La base, además, ya
 *      le niega todo (has_role ignora los perfiles inactivos).
 *
 * Es la primera barrera, no la única: las páginas protegidas vuelven a
 * verificar la sesión en el servidor (src/app/(protegido)/layout.tsx).
 */

/** Rutas accesibles sin sesión. `/_next/*` y archivos estáticos se excluyen en `config.matcher`. */
const PUBLIC_PATHS = ["/login", "/api/health/supabase"];

function isPublicPath(pathname: string): boolean {
  return PUBLIC_PATHS.some((path) => pathname === path || pathname.startsWith(`${path}/`));
}

export async function proxy(request: NextRequest) {
  const { url, publishableKey } = getSupabaseEnv();
  let response = NextResponse.next({ request });

  const supabase = createServerClient(url, publishableKey, {
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet, headers) {
        // La petición ve las cookies nuevas (para lo que se renderice después)
        // y la respuesta las envía al navegador.
        for (const { name, value } of cookiesToSet) {
          request.cookies.set(name, value);
        }
        response = NextResponse.next({ request });
        for (const { name, value, options } of cookiesToSet) {
          response.cookies.set(name, value, options);
        }
        // Cabeceras anticaché: una respuesta con cookies de sesión no debe
        // quedarse en caché de un CDN y servirse a otro usuario.
        for (const [key, value] of Object.entries(headers)) {
          response.headers.set(key, value);
        }
      },
    },
  });

  // getClaims() valida el JWT y, si expiró, lo refresca (llama a setAll).
  // No poner código entre createServerClient y esta llamada.
  const { data } = await supabase.auth.getClaims();
  const hasSession = Boolean(data?.claims);
  const { pathname } = request.nextUrl;

  if (!hasSession && !isPublicPath(pathname)) {
    return redirectKeepingCookies(request, response, "/login");
  }
  if (data?.claims && (pathname === "/login" || !isPublicPath(pathname))) {
    const { data: profile, error } = await supabase
      .from("profiles")
      .select("is_active")
      .eq("id", data.claims.sub)
      .maybeSingle();
    if (error) {
      // Sin respuesta no se bloquea a nadie: la base sigue negando todo a un inactivo.
      console.error(`[proxy] No se pudo revisar el perfil: ${error.code} ${error.message}`);
    } else if (profile?.is_active === false) {
      // signOut borra las cookies con setAll (reasigna `response`).
      await supabase.auth.signOut({ scope: "local" });
      return redirectKeepingCookies(request, response, "/login", INACTIVE_LOGIN_SEARCH);
    }
  }
  if (hasSession && pathname === "/login") {
    return redirectKeepingCookies(request, response, "/agenda");
  }
  return response;
}

/** Aviso que muestra /login cuando el proxy cerró la sesión de un usuario inactivo. */
const INACTIVE_LOGIN_SEARCH = "?motivo=inactivo";

/** Redirige conservando las cookies (y cabeceras anticaché) que haya escrito Supabase. */
function redirectKeepingCookies(
  request: NextRequest,
  from: NextResponse,
  pathname: string,
  search = "",
) {
  const target = request.nextUrl.clone();
  target.pathname = pathname;
  target.search = search;
  const redirect = NextResponse.redirect(target);
  for (const cookie of from.cookies.getAll()) {
    redirect.cookies.set(cookie);
  }
  for (const key of ["cache-control", "expires", "pragma"]) {
    const value = from.headers.get(key);
    if (value) redirect.headers.set(key, value);
  }
  return redirect;
}

export const config = {
  matcher: [
    // Todo excepto /_next/* (archivos internos de Next.js) y archivos estáticos.
    "/((?!_next/|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp|ico|txt|xml|webmanifest)$).*)",
  ],
};
