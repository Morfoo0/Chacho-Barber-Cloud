# Chacho Barber Cloud

Sistema web administrativo para **El Chacho Barber Spa**, que reemplaza a Fresha. Centraliza clientes, citas, comisiones, caja, inventario y reportes financieros.

> Estado: **Sprint 6 — Roles y permisos.** Los empleados inician sesión con Supabase Auth y la base de datos aplica los permisos de cada rol (RLS). Todavía no hay funcionalidades de negocio en la interfaz.

Documentación:

- [Reglas de negocio](docs/reglas_negocio.md.txt)
- [Convenciones de desarrollo](docs/convenciones.md)
- [Seguridad: roles y permisos](docs/seguridad.md)
- [Flujo de Git](docs/flujo-git.md)

## Stack

- [Next.js](https://nextjs.org/) (App Router) + TypeScript en modo estricto
- CSS tradicional: estilos globales en `src/styles/` y CSS Modules por componente. **Sin Tailwind.**
- [Supabase](https://supabase.com/): PostgreSQL, Supabase Auth y Row Level Security (RLS)
- `@supabase/supabase-js` + `@supabase/ssr`
- ESLint (`eslint-config-next`) y Prettier

## Requisitos

- Node.js 20.9 o superior (probado con Node 24)
- npm 10 o superior
- Acceso al proyecto de Supabase (URL y clave publishable)

## Instalación

```bash
git clone https://github.com/Morfoo0/Chacho-Barber-Cloud.git
cd Chacho-Barber-Cloud
npm install
```

## Variables de entorno

1. Copia el archivo de ejemplo:

   ```bash
   cp .env.example .env.local
   ```

   En Windows (PowerShell): `Copy-Item .env.example .env.local`

2. Llena los valores desde el Dashboard de Supabase (**Project Settings → API Keys** / botón **Connect**):

   | Variable                               | Valor                                               |
   | -------------------------------------- | --------------------------------------------------- |
   | `NEXT_PUBLIC_SUPABASE_URL`             | URL del proyecto, p. ej. `https://xxxx.supabase.co` |
   | `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | Clave publishable (`sb_publishable_...`)            |

`.env.local` está en `.gitignore` y **nunca** debe subirse al repositorio. La clave `service_role` / secret **no** va en este archivo ni en código que llegue al navegador.

## Ejecutar en local

```bash
npm run dev
```

Abre <http://localhost:3000>. Sin sesión, la app te lleva a `/login` (ver [Iniciar sesión](#iniciar-sesión)).

Scripts disponibles:

| Comando             | Qué hace                                             |
| ------------------- | ---------------------------------------------------- |
| `npm run dev`       | Servidor de desarrollo en <http://localhost:3000>    |
| `npm run build`     | Compila para producción (también valida TypeScript)  |
| `npm run start`     | Sirve la compilación de producción                   |
| `npm run lint`      | Revisa el código con ESLint (reglas de Next.js y TS) |
| `npm run format`    | Formatea todo el proyecto con Prettier               |
| `npm run typecheck` | Solo revisa tipos (`tsc --noEmit`)                   |

Antes de abrir un Pull Request deben pasar `lint`, `typecheck` y `build`. Ver [Flujo de Git](docs/flujo-git.md).

## Verificar la conexión con Supabase

Con el servidor corriendo y `.env.local` configurado, abre:

<http://localhost:3000/api/health/supabase>

- **Conexión correcta** (HTTP 200):

  ```json
  { "ok": true, "message": "Cliente de Supabase inicializado y conexión verificada.", ... }
  ```

- **Faltan variables** (HTTP 500, `"step": "client_init"`): revisa que exista `.env.local` y reinicia `npm run dev`.
- **Error de conexión o clave** (HTTP 502, `"step": "connection"`): revisa la URL y la clave publishable.

La verificación inicializa el cliente de servidor y consulta el endpoint de salud de Supabase Auth. No depende de ninguna tabla y no requiere sesión. Es temporal: se puede eliminar borrando `src/app/api/health/` y quitándola de `PUBLIC_PATHS` en `src/proxy.ts`.

## Iniciar sesión

No hay registro público: las cuentas las crea un administrador desde el panel de Supabase.

### Crear un usuario de prueba (panel de Supabase)

1. Abre el proyecto en el Dashboard de Supabase → **Authentication → Users**.
2. Clic en **Add user → Create new user**.
3. Escribe un correo y una contraseña de prueba (por ejemplo `cajera.prueba@example.com`) y marca **Auto Confirm User**, para que pueda entrar sin confirmar el correo.
4. Clic en **Create user**.

Si la migración `0012_perfil_automatico.sql` ya está aplicada, al crear el usuario se crea también su fila en `profiles` (con el nombre de `full_name` en los metadatos o, si no hay, la parte del correo antes de la `@`). Los **roles no se asignan solos**: el administrador los asigna en **Usuarios** (`/usuarios`, migración 0018). El primer administrador se asigna una sola vez con `supabase/scripts/asignar_roles_carlos.sql` en el SQL Editor. Para un proyecto de prueba sin 0018 también puedes asignarlos así (cambia el correo y el rol: `barber`, `cashier` o `admin`):

```sql
insert into public.profile_roles (profile_id, role_id)
select u.id, r.id
from auth.users u
join public.roles r on r.code = 'cashier'
where u.email = 'cajera.prueba@example.com'
on conflict do nothing;
```

Un barbero necesita además su ficha en `barbers` ligada al perfil (`profile_id`). Qué puede hacer cada rol: [docs/seguridad.md](docs/seguridad.md).

**Desactiva el registro público** en **Authentication → Sign In / Providers → Allow new users to sign up**. La app no tiene página de registro, pero mientras esa opción esté activa, cualquiera con la clave publicable podría crear una cuenta llamando directamente a la API de Supabase Auth.

### Entrar y salir

1. Con `npm run dev` corriendo, abre <http://localhost:3000/login>.
2. Escribe el correo y la contraseña del usuario de prueba y pulsa **Iniciar sesión**. Entrarás a la agenda (`/agenda`), la página principal. El menú lateral muestra los módulos que tu rol permite.
3. Para salir, pulsa **Cerrar sesión** en el menú lateral: vuelves a `/login`.

Detalles:

- Si el correo o la contraseña no coinciden, el mensaje es siempre **"Correo o contraseña incorrectos."**, sin indicar si la cuenta existe.
- La sesión se guarda en cookies que administra `@supabase/ssr` (nunca en `localStorage`) y sobrevive a recargar la página. `src/proxy.ts` la refresca en cada petición.
- Rutas públicas: `/login`, `/api/health/supabase`, `/_next/*` y archivos estáticos. Cualquier otra ruta sin sesión redirige a `/login`.
- Cerrar sesión solo cierra la sesión de ese navegador, no la de otros dispositivos del mismo usuario.
- Cada usuario solo ve y hace lo que permite su rol; lo decide la base de datos (RLS), no la interfaz. El menú lateral solo muestra los módulos permitidos. Ver [docs/seguridad.md](docs/seguridad.md).
- La recuperación de contraseña está fuera de este sprint; un administrador puede cambiarla desde **Authentication → Users**.

## Estructura

```
src/
├── proxy.ts                Refresca la sesión y protege rutas (antes middleware.ts)
├── app/                    Rutas (App Router): páginas, layout, error.tsx, not-found.tsx
│   ├── login/              Inicio de sesión (página y Server Action)
│   ├── (protegido)/        Rutas que exigen sesión, con el menú lateral
│   └── api/health/supabase/  Verificación temporal de conexión con Supabase
├── components/             Componentes reutilizables, sin lógica de negocio
│   ├── ui/                 Button, Card, ErrorMessage
│   ├── layout/             PageHeader, SideMenu
│   ├── forms/              FormField, LoginForm
│   └── tables/             (sprint posterior)
├── lib/
│   ├── supabase/           Clientes de Supabase (navegador y servidor) y variables de entorno
│   ├── validations/        Validaciones puras: texto requerido, teléfono, montos
│   └── utils/              AppError y conversión de errores, utilidades de CSS
├── services/               Acceso a datos por módulo (auth.ts: inicio y cierre de sesión)
├── types/                  Tipos compartidos
├── hooks/                  Hooks de React reutilizables
└── styles/
    └── globals.css         Variables CSS (colores, tipografía, espaciado) y estilos base
supabase/
├── migrations/             Migraciones SQL (0001–0013)
├── tests/database/         Pruebas pgTAP
├── scripts/                Bloque de pruebas para el SQL Editor
└── seed.sql                Datos de prueba ficticios
tests/                      Pruebas (framework pendiente)
docs/                       Reglas de negocio, convenciones y flujo de Git
```

Detalle de cada carpeta y reglas de nombres en [docs/convenciones.md](docs/convenciones.md).
