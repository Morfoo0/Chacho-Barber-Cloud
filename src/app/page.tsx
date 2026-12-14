import { redirect } from "next/navigation";

/** La página principal es la agenda; sin sesión, src/proxy.ts redirige antes a /login. */
export default function HomePage() {
  redirect("/agenda");
}
