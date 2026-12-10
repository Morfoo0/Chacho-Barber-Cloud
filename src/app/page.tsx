import { PageHeader } from "@/components/layout/PageHeader";
import { Card } from "@/components/ui/Card";
import styles from "./page.module.css";

export default function HomePage() {
  return (
    <main className={styles.main}>
      <PageHeader
        title="Chacho Barber Cloud"
        description="Sistema administrativo de El Chacho Barber Spa. Entorno en configuración."
      />
      <Card>
        <p className={styles.text}>
          Verificación de Supabase: <a href="/api/health/supabase">/api/health/supabase</a>
        </p>
      </Card>
    </main>
  );
}
