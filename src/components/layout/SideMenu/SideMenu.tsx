"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { Button } from "@/components/ui/Button";
import { classNames } from "@/lib/utils/class-names";
import styles from "./SideMenu.module.css";

export interface SideMenuItem {
  href: string;
  label: string;
}

export interface SideMenuProps {
  /** Solo los módulos que la persona puede abrir. */
  items: ReadonlyArray<SideMenuItem>;
  userEmail: string | null;
  signOutAction: () => Promise<void>;
}

/** Menú lateral fijo: módulos permitidos y cierre de sesión. */
export function SideMenu({ items, userEmail, signOutAction }: SideMenuProps) {
  const pathname = usePathname();

  return (
    <aside className={styles.menu}>
      <p className={styles.brand}>Chacho Barber Cloud</p>
      <nav aria-label="Módulos" className={styles.nav}>
        {items.map((item) => {
          const isCurrent = pathname === item.href || pathname.startsWith(`${item.href}/`);
          return (
            <Link
              key={item.href}
              href={item.href}
              aria-current={isCurrent ? "page" : undefined}
              className={classNames(styles.link, isCurrent && styles.current)}
            >
              {item.label}
            </Link>
          );
        })}
      </nav>
      <div className={styles.session}>
        {userEmail ? <p className={styles.user}>{userEmail}</p> : null}
        <form action={signOutAction}>
          <Button type="submit" variant="secondary" className={styles.signOut}>
            Cerrar sesión
          </Button>
        </form>
      </div>
    </aside>
  );
}
