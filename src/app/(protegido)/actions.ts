"use server";

import { redirect } from "next/navigation";
import { signOutCurrentSession } from "@/services/auth";

/** Server Action: cierra la sesión de este navegador y vuelve a /login. */
export async function signOut(): Promise<void> {
  await signOutCurrentSession();
  redirect("/login");
}
