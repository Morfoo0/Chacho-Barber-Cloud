import type { Metadata } from "next";
import Link from "next/link";
import { Card } from "@/components/ui/Card";
import styles from "./not-found.module.css";

export const metadata: Metadata = {
  title: "Página no encontrada | Chacho Barber Cloud",
};

export default function NotFound() {
  return (
    <main className={styles.main}>
      <Card className={styles.card}>
        <h1 className={styles.title}>Página no encontrada</h1>
        <p className={styles.text}>La página que buscas no existe o fue movida.</p>
        <Link href="/">Ir a la página principal</Link>
      </Card>
    </main>
  );
}
