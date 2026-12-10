# Flujo de Git

Repositorio: [Morfoo0/Chacho-Barber-Cloud](https://github.com/Morfoo0/Chacho-Barber-Cloud)

## 1. Ramas

- **`main`** es la rama principal y siempre debe compilar. **No se trabaja ni se hace commit directo sobre `main`**; todo entra por Pull Request.
- Cada tarea se hace en su propia rama, creada desde `main` actualizada:

| Prefijo    | Uso                                                                       | Ejemplo                     |
| ---------- | ------------------------------------------------------------------------- | --------------------------- |
| `feature/` | Funcionalidad nueva                                                       | `feature/registro-clientes` |
| `fix/`     | Corrección de un error                                                    | `fix/validacion-telefono`   |
| `chore/`   | Configuración, dependencias, documentación, refactor sin cambio funcional | `chore/configurar-eslint`   |

Nombres cortos, en minúsculas y en kebab-case.

## 2. Commits

Se usa [Conventional Commits](https://www.conventionalcommits.org/es/v1.0.0/), **en español**, en modo imperativo y sin punto final:

```
<tipo>: <descripción corta>
<tipo>(<ámbito>): <descripción corta>
```

| Tipo       | Uso                                                  |
| ---------- | ---------------------------------------------------- |
| `feat`     | Funcionalidad nueva                                  |
| `fix`      | Corrección de un error                               |
| `chore`    | Configuración, dependencias, tareas de mantenimiento |
| `docs`     | Solo documentación                                   |
| `style`    | Formato (Prettier), sin cambio de lógica             |
| `refactor` | Cambio de código sin cambiar el comportamiento       |
| `test`     | Pruebas                                              |
| `db`       | Migraciones de base de datos                         |

Ejemplos:

```
feat: agregar componente Button
feat(clientes): buscar cliente por teléfono
fix(caja): corregir redondeo de comisión
chore: configurar ESLint y Prettier
docs: documentar flujo de Git
db: crear tabla customers
```

Reglas:

- **Commits pequeños**, de un solo propósito.
- Nunca subir `.env.local`, claves ni credenciales.
- No mezclar cambios de formato masivos con cambios de lógica en el mismo commit.

## 3. Procedimiento para integrar cambios

1. **Actualizar `main` y crear la rama:**

   ```bash
   git switch main
   git pull
   git switch -c feature/nombre-corto
   ```

2. **Trabajar con commits pequeños:**

   ```bash
   git add <archivos>
   git commit -m "feat: descripción corta"
   ```

3. **Antes de abrir el PR, verificar localmente** (todos deben pasar sin errores):

   ```bash
   npm run format
   npm run lint
   npm run typecheck
   npm run build
   ```

4. **Subir la rama y abrir el Pull Request hacia `main`:**

   ```bash
   git push -u origin feature/nombre-corto
   ```

   En la descripción del PR: qué cambia, por qué y cómo probarlo.

5. **Revisión:** el PR se revisa antes de integrarse. Los comentarios se resuelven con nuevos commits en la misma rama.

6. **Merge a `main` por PR** (preferentemente _Squash and merge_ para dejar un commit por tarea). Después, borrar la rama:

   ```bash
   git switch main
   git pull
   git branch -d feature/nombre-corto
   ```

## 4. Protección de `main`

Por ahora la protección es una regla del equipo. Cuando se configure en GitHub (_Settings → Branches → Branch protection rules_), se recomienda:

- Requerir Pull Request antes de hacer merge.
- Bloquear push directo y force push a `main`.
