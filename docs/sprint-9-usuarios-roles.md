# Sprint 9 · Usuarios y roles

Rama `feat/usuarios-roles-sprint-9`. Migración `0018_usuarios_y_roles.sql` (sin aplicar) y pruebas `supabase/tests/database/07_usuarios.test.sql`. Reglas completas en [seguridad.md](seguridad.md#usuarios-y-roles-0018).

## Qué incluye

- Entrada **Usuarios** en el menú lateral, visible solo para el administrador.
- Página `/usuarios` (solo administrador; cualquier otro rol ve el aviso de sin acceso): nombre, correo, roles y estado, con búsqueda por nombre o correo.
- Roles: Administrador, Encargado, Cajero y Barbero; un usuario puede tener varios.
  - Marcar Barbero crea o reactiva su ficha en `barbers` con el nombre para la agenda; quitarlo la desactiva.
- Desactivar y reactivar usuarios. Nada se borra: un usuario inactivo no entra, y sus datos y citas se conservan.

## Reglas de permisos (en la base, no solo en la pantalla)

| Regla                                                                                      | Dónde se cumple                                                                      |
| ------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------ |
| Solo el administrador asigna o quita administrador y encargado                             | `set_user_roles` y trigger `guard_profile_role_change`                               |
| Cajero y barbero también los asigna solo el administrador                                  | Lo mismo: la regla vale para los cuatro roles                                        |
| El encargado no asigna ni quita ningún rol, ni ve la lista de usuarios                     | `set_user_roles`, `list_users` y el trigger (aun si la tabla tuviera permiso)        |
| Siempre queda al menos un administrador activo                                             | Trigger `check_admin_continuity`, con candado; por cualquier vía, también sin sesión |
| Nadie se desactiva a sí mismo ni se quita su propio rol de administrador                   | `set_user_roles`, `set_user_active` y `check_admin_continuity`                       |
| Los roles no se borran: se desactivan (`profile_roles.is_active`)                          | Trigger `profile_roles_prevent_delete`; `has_role` ignora los roles inactivos        |
| `profiles`, `profile_roles`, `roles` y `barbers` siguen sin escritura directa desde la API | Sin `GRANT`; todo pasa por las tres RPC                                              |

Si más adelante se decide que el encargado asigne cajero y barbero, se abre en una migración nueva (y se ajustan las pruebas 07).

## Primer acceso

`supabase/scripts/asignar_roles_carlos.sql` da a Carlos los roles administrador y barbero una sola vez, desde el SQL Editor del proyecto definitivo (correo al inicio del script; idempotente; consulta de verificación al final). Orden sugerido: aplicar 0018, correr el script y después desplegar la app.

## Pendiente: creación de cuentas y clave `service_role`

**Pendiente de aprobación de Carlos. No está implementado.**

- Crear cuentas (y cambiar correos o contraseñas) desde la app exige la API de administración de Supabase Auth, que solo funciona con la clave `service_role`.
- En este sprint **no** se crean cuentas desde la app y **no** se usa ni se escribe `service_role` en ningún archivo, ni en código ni en pruebas.
- Mientras tanto: las cuentas se crean en el panel de Supabase (Authentication → Users), con el registro público desactivado, y el administrador les asigna roles en `/usuarios`.
- Si Carlos lo aprueba, hay que definir: dónde vive la clave (solo en el servidor, nunca en `NEXT_PUBLIC_*`), qué acción la usa, cómo se valida que quien la invoca es administrador, y sus pruebas.
- Relacionado: bloquear también en Supabase Auth a un usuario desactivado (hoy la app cierra su sesión y la base le niega todo) requiere la misma clave o un hook de Auth.

## Pruebas

- `07_usuarios.test.sql`: 78 pruebas. Ejecutar solo en local con `supabase test db`; no contra el proyecto remoto.
- `05_agenda.test.sql` y `supabase/scripts/sql_editor_pruebas.sql`: la lista exacta de funciones RPC incluye las tres nuevas. El script del SQL Editor ya incluye las pruebas 07: 870 en total (01 a 07).
