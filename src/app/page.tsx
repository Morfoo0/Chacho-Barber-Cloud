import { redirect } from "next/navigation";

/** La raíz lleva al inicio; sin sesión, src/proxy.ts redirige antes a /login. */
export default function HomePage() {
  redirect("/inicio");
}
