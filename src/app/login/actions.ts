"use server";

import { redirect } from "next/navigation";
import type { LoginFormState } from "@/components/forms/LoginForm";
import { validateRequiredText } from "@/lib/validations";
import { signInWithEmail } from "@/services/auth";

/**
 * Server Action del formulario de inicio de sesión.
 * Valida en el servidor (aunque el navegador ya lo haya hecho) y, si las
 * credenciales son correctas, redirige a /inicio.
 */
export async function signIn(
  _prevState: LoginFormState,
  formData: FormData,
): Promise<LoginFormState> {
  const rawEmail = formData.get("email");
  const rawPassword = formData.get("password");
  const email = typeof rawEmail === "string" ? rawEmail.trim() : "";
  // La contraseña no se recorta: los espacios pueden ser parte de ella.
  const password = typeof rawPassword === "string" ? rawPassword : "";

  const emailCheck = validateRequiredText(email, { label: "El correo" });
  const fieldErrors: LoginFormState["fieldErrors"] = {
    email: emailCheck.ok ? undefined : emailCheck.message,
    password: password.length > 0 ? undefined : "La contraseña es obligatoria.",
  };
  if (fieldErrors.email || fieldErrors.password) {
    return { email, error: null, fieldErrors };
  }

  const error = await signInWithEmail(email, password);
  if (error) {
    return { email, error: error.userMessage, fieldErrors: {} };
  }

  // redirect() lanza una excepción controlada: va fuera de cualquier try/catch.
  redirect("/inicio");
}
