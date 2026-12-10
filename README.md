# Chacho Barber Cloud

Sistema web administrativo para **El Chacho Barber Spa**, que reemplaza a Fresha. Centraliza clientes, citas, comisiones, caja, inventario y reportes financieros.

> Estado: **Sprint 2 — Estructura y estándares de desarrollo.** Todavía no hay funcionalidades de negocio ni tablas en la base de datos.

Documentación:

- [Reglas de negocio](docs/reglas_negocio.md.txt)
- [Convenciones de desarrollo](docs/convenciones.md)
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

Abre <http://localhost:3000>.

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

La verificación inicializa el cliente de servidor y consulta el endpoint de salud de Supabase Auth. No depende de ninguna tabla. Es temporal: se puede eliminar borrando `src/app/api/health/` (y el enlace en `src/app/page.tsx`).

## Estructura

```
src/
├── app/                    Rutas (App Router): páginas, layout, error.tsx, not-found.tsx
│   └── api/health/supabase/  Verificación temporal de conexión con Supabase
├── components/             Componentes reutilizables, sin lógica de negocio
│   ├── ui/                 Button, Card, ErrorMessage
│   ├── layout/             PageHeader
│   ├── forms/              FormField
│   └── tables/             (sprint posterior)
├── lib/
│   ├── supabase/           Clientes de Supabase (navegador y servidor) y variables de entorno
│   ├── validations/        Validaciones puras: texto requerido, teléfono, montos
│   └── utils/              AppError y conversión de errores, utilidades de CSS
├── services/               Acceso a datos por módulo (a partir del Sprint 3)
├── types/                  Tipos compartidos
├── hooks/                  Hooks de React reutilizables
└── styles/
    └── globals.css         Variables CSS (colores, tipografía, espaciado) y estilos base
supabase/
├── migrations/             Migraciones SQL (vacía hasta el Sprint 3)
└── seed.sql                Datos semilla (vacío)
tests/                      Pruebas (framework pendiente)
docs/                       Reglas de negocio, convenciones y flujo de Git
```

Detalle de cada carpeta y reglas de nombres en [docs/convenciones.md](docs/convenciones.md).
