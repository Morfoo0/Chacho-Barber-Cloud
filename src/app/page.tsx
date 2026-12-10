import styles from "./page.module.css";

export default function HomePage() {
  return (
    <main className={styles.main}>
      <section className={styles.card}>
        <h1 className={styles.title}>Chacho Barber Cloud</h1>
        <p className={styles.muted}>Sistema administrativo de El Chacho Barber Spa. Entorno en configuración.</p>
        <p>
          Verificación de Supabase: <a href="/api/health/supabase">/api/health/supabase</a>
        </p>
      </section>
    </main>
  );
}
