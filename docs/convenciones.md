# Convenciones de desarrollo

Estas reglas aplican a todo el código de Chacho Barber Cloud. Si algo no está cubierto aquí, sigue el patrón del código existente y propón agregarlo a este documento.

## 1. Estructura de carpetas

```
src/
├── app/              Rutas de Next.js (App Router): page, layout, error, not-found, route handlers.
│                     Solo composición de pantallas; sin lógica de negocio ni acceso directo a datos complejo.
├── components/       Componentes de React reutilizables, sin lógica de negocio.
│   ├── ui/           Piezas básicas: Button, Card, ErrorMessage…
│   ├── layout/       Estructura de página: PageHeader, menús, contenedores…
│   ├── forms/        Campos y piezas de formulario: FormField…
│   └── tables/       Tablas y listados reutilizables (sprint posterior).
├── lib/              Código de infraestructura, sin React.
│   ├── supabase/     Clientes de Supabase (navegador y servidor) y lectura de variables.
│   ├── validations/  Funciones puras de validación de campos.
│   └── utils/        Utilidades generales (errores, clases CSS…).
├── services/         Acceso a datos y reglas de negocio por módulo (customers, appointments…).
│                     Única capa que llama a Supabase desde las pantallas.
├── types/            Tipos compartidos entre capas (incluidos los tipos generados de la base de datos).
├── hooks/            Hooks de React reutilizables (solo Client Components).
└── styles/           Estilos globales y variables CSS.
supabase/
├── migrations/       Migraciones SQL versionadas.
└── seed.sql          Datos semilla para desarrollo.
tests/                Pruebas (framework pendiente de definir).
docs/                 Reglas de negocio y documentación del proyecto.
```

**Dirección de dependencias:** `app` → `components` / `services` / `hooks` → `lib` / `types`.
`components` no importa de `services` (recibe datos por props). `lib` no importa de `components` ni de `app`.

## 2. Nombres de archivos y carpetas

**Regla general:** todos los archivos y carpetas van en **kebab-case**.

**Excepción — componentes de React:** la carpeta de cada componente y los archivos del componente dentro de ella van en **PascalCase** (`Button/Button.tsx`, `Button/Button.module.css`). El `index.ts` de la carpeta conserva su nombre en minúsculas. Cualquier otro archivo (utilidades, servicios, hooks, tipos, rutas) sigue en kebab-case.

| Elemento                                     | Convención                             | Ejemplo                                           |
| -------------------------------------------- | -------------------------------------- | ------------------------------------------------- |
| Rutas de `app/` (carpetas)                   | kebab-case                             | `app/cierre-de-caja/page.tsx`                     |
| Archivos especiales de Next.js               | nombre fijo de Next.js                 | `page.tsx`, `layout.tsx`, `error.tsx`, `route.ts` |
| Archivos `.ts` (lib, services, hooks, types) | kebab-case                             | `class-names.ts`, `required-text.ts`              |
| Componentes de React (carpeta y archivo)     | PascalCase                             | `components/ui/Button/Button.tsx`                 |
| CSS Module de un componente                  | mismo nombre que el componente         | `Button.module.css`                               |
| CSS Module de una ruta                       | mismo nombre que el archivo de la ruta | `page.module.css`, `error.module.css`             |
| Hooks                                        | archivo kebab-case, función `useAlgo`  | `hooks/use-debounce.ts` → `useDebounce`           |

### Componentes

- **Un componente por archivo.**
- Cada componente vive en su propia carpeta con tres archivos:
  ```
  Button/
  ├── Button.tsx          Componente (export con nombre, no default)
  ├── Button.module.css   Estilos del componente
  └── index.ts            Re-export: export { Button, type ButtonProps } from "./Button";
  ```
- Se importa desde la carpeta: `import { Button } from "@/components/ui/Button";`
- Las props se declaran como `interface NombreProps` y se exportan.
- Excepción: los archivos especiales de `app/` (`page.tsx`, `error.tsx`…) usan `export default` porque Next.js lo exige.

## 3. Nombres en el código

| Elemento              | Convención                      | Ejemplo                                 |
| --------------------- | ------------------------------- | --------------------------------------- |
| Variables y funciones | camelCase                       | `validatePhone`, `totalAmount`          |
| Componentes de React  | PascalCase                      | `PageHeader`                            |
| Tipos e interfaces    | PascalCase                      | `AppError`, `ValidationResult`          |
| Constantes globales   | UPPER_SNAKE_CASE                | `PHONE_DIGITS`, `DEFAULT_USER_MESSAGES` |
| Clases de CSS Modules | camelCase                       | `.inputError` → `styles.inputError`     |
| Variables CSS         | kebab-case con prefijo de grupo | `--color-primary`, `--space-3`          |

- Código (identificadores) en **inglés**; textos visibles para el usuario en **español**.
- Comentarios en español.
- Importaciones de tipos con `import type` (lo exige ESLint).
- Rutas absolutas con el alias `@/` (`@/lib/utils/errors`) en lugar de `../../..`.

## 4. Base de datos

- Tablas en **inglés, plural y snake_case**: `customers`, `appointments`, `cash_shifts`.
- Columnas en **inglés y snake_case**: `phone_number`, `created_at`.
- Montos con tipos numéricos exactos (`numeric(12,2)`), nunca `float`/`real`.
- Cada cambio de esquema es una migración en `supabase/migrations/`; no se modifica la base a mano.
- El diseño de tablas se define en el Sprint 3.

## 5. Estilos

- CSS tradicional. **No se usa Tailwind.**
- Variables globales (colores, tipografía, espaciado, bordes) en `src/styles/globals.css`.
- Los CSS Modules usan siempre esas variables, no valores fijos de color o espaciado.
- Para combinar clases: `classNames()` de `@/lib/utils/class-names`.

## 6. Errores

- Todo error que llegue a la interfaz se convierte a `AppError` con `toAppError()` (`@/lib/utils/errors`).
- Al usuario solo se le muestra `userMessage`. `technicalMessage` se usa solo en logs del servidor.
- Nunca mostrar mensajes de PostgreSQL, de Supabase o stack traces en pantalla.
- Errores no controlados de una ruta los atrapa `app/error.tsx`; rutas inexistentes, `app/not-found.tsx`.

## 7. Validaciones

- Funciones puras en `src/lib/validations/`, sin dependencias externas.
- Devuelven `ValidationResult<T>`: `{ ok: true, value }` con el valor normalizado, o `{ ok: false, message }` con un mensaje en español.
- Se validan en el servidor siempre; en el navegador solo como ayuda al usuario.

### Teléfono (`validatePhone`)

10 dígitos de México. Se guarda **solo con los 10 dígitos**, para que el mismo número no genere clientes duplicados por venir con otro formato.

| Entrada                | Resultado                                      |
| ---------------------- | ---------------------------------------------- |
| `"3312345678"`         | ✅ `"3312345678"`                              |
| `"33 1234 5678"`       | ✅ `"3312345678"`                              |
| `"(33) 1234-5678"`     | ✅ `"3312345678"`                              |
| `"33.1234.5678"`       | ✅ `"3312345678"`                              |
| `"+52 33 1234 5678"`   | ✅ `"3312345678"` (se quita la lada +52)       |
| `"52 3312345678"`      | ✅ `"3312345678"`                              |
| `"+52 1 33 1234 5678"` | ✅ `"3312345678"` (formato antiguo de celular) |
| `"12345"`              | ❌ El teléfono debe tener 10 dígitos.          |
| `"33-12-ab"`           | ❌ El teléfono solo puede contener números.    |
| `""`                   | ❌ El teléfono es obligatorio.                 |

### Montos (`validatePositiveAmount`)

Positivos (mayores que cero) y con hasta dos decimales. Se devuelven como **texto con dos decimales**, no como `number`, porque los flotantes de JavaScript pierden precisión (`0.1 + 0.2 !== 0.3`). En PostgreSQL la columna debe ser `numeric(12,2)`: el texto se convierte de forma exacta, sin redondeo.

| Entrada          | Resultado                                               |
| ---------------- | ------------------------------------------------------- |
| `"170"`          | ✅ `"170.00"`                                           |
| `94`             | ✅ `"94.00"`                                            |
| `"007.5"`        | ✅ `"7.50"`                                             |
| `"$1,250.5"`     | ✅ `"1250.50"` (se aceptan `$` y comas de miles)        |
| `"0"` / `"0.00"` | ❌ El monto debe ser mayor que cero.                    |
| `"-5"`           | ❌ El monto debe ser un número con hasta dos decimales. |
| `"1.234"`        | ❌ El monto debe ser un número con hasta dos decimales. |
| `"1,25"`         | ❌ (la coma no es separador decimal)                    |
| `""` / `null`    | ❌ El monto es obligatorio.                             |

### Texto requerido (`validateRequiredText`)

Recorta espacios al inicio y al final y une espacios repetidos: `"  Juan   Pérez "` → `"Juan Pérez"`. Un texto vacío o solo con espacios es inválido.

Cuando se defina el framework de pruebas (carpeta `tests/`), estas tablas se convierten en los primeros casos de prueba.

## 8. Seguridad

- La clave `service_role` / secret **nunca** se usa en código que llegue al navegador ni en variables `NEXT_PUBLIC_*`.
- Los módulos que solo deben correr en el servidor importan `"server-only"`.
- Los permisos se validan en el servidor y en la base de datos (RLS), no solo en la interfaz.

## 9. Calidad

### Finales de línea (LF)

- Todos los archivos de texto del repositorio usan finales de línea **LF**. Lo fija `.gitattributes` (`* text=auto eol=lf`) y coincide con `"endOfLine": "lf"` de `.prettierrc`.
- Así no importa si cada equipo tiene `core.autocrlf=true` (Windows) o `false`: Git guarda y entrega siempre LF, y Prettier no marca cambios falsos.
- Si alguna vez cambian las reglas de `.gitattributes`, hay que normalizar los archivos que ya estaban en el repositorio y hacer commit del resultado:

  ```bash
  git add --renormalize .
  git commit -m "chore: normalizar finales de línea"
  ```

### Antes de abrir un PR

Deben pasar:

```bash
npm run lint
npm run typecheck
npm run build
```

Y el código debe estar formateado con `npm run format`.
