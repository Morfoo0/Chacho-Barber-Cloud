import type { ReactNode } from "react";
import { redirect } from "next/navigation";
import { SideMenu } from "@/components/layout/SideMenu";
import { getCurrentUser } from "@/services/auth";
import { getUserAccess, listAllowedModules } from "@/services/permissions";
import { signOut } from "./actions";
import styles from "./layout.module.css";

/**
 * Rutas que requieren sesión, con el menú lateral. src/proxy.ts ya redirige a
 * /login sin sesión; esta verificación es la segunda barrera (Next.js
 * recomienda no depender solo del proxy).
 */
export default async function ProtectedLayout({ children }: Readonly<{ children: ReactNode }>) {
  const user = await getCurrentUser();
  if (!user) {
    redirect("/login");
  }

  // Si los permisos no se pueden leer, el menú queda sin módulos; cada página muestra el error.
  const access = await getUserAccess(user.id);

  return (
    <div className={styles.shell}>
      <SideMenu
        items={access.ok ? listAllowedModules(access.value) : []}
        userEmail={user.email}
        signOutAction={signOut}
      />
      <div className={styles.content}>{children}</div>
    </div>
  );
}
