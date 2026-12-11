import type { ReactNode } from "react";
import { redirect } from "next/navigation";
import { getCurrentUser } from "@/services/auth";

/**
 * Rutas que requieren sesión. src/proxy.ts ya redirige a /login sin sesión;
 * esta verificación es la segunda barrera (Next.js recomienda no depender
 * solo del proxy).
 */
export default async function ProtectedLayout({ children }: Readonly<{ children: ReactNode }>) {
  if (!(await getCurrentUser())) {
    redirect("/login");
  }
  return children;
}
