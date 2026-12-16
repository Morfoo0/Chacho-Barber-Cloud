# Diccionario de datos

Diseño del Sprint 3, actualizado en el Sprint 4 (2026-12-10) con las respuestas del dueño, en el Sprint 8 (agenda, migración `0015`) y con la migración `0017` (catálogo por secciones, nombre completo y motivos de cancelación). Las tablas se crean con las migraciones del Sprint 4. Lo marcado con ⚠️ depende de una respuesta en [pendientes.md](pendientes.md) (el número entre corchetes, p. ej. **[P7]**, es la pregunta).

## Convenciones comunes

| Concepto       | Regla                                                                                                                                                                      |
| -------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Nombres        | Tablas en inglés, plural, `snake_case`. Columnas en inglés, `snake_case`.                                                                                                  |
| Llave primaria | `id uuid`, valor por defecto `gen_random_uuid()`. Excepción: `profiles.id`, que es el mismo `id` de `auth.users`.                                                          |
| Montos         | `numeric(12,2)`. Nunca `float`/`real`.                                                                                                                                     |
| Porcentajes    | `numeric(5,2)` entre 0 y 100.                                                                                                                                              |
| Fechas y horas | `timestamptz` para instantes; `date` para días de negocio.                                                                                                                 |
| Estados        | `text` con `CHECK (... IN (...))`. Se prefiere a `enum` de PostgreSQL porque agregar o quitar valores con `CHECK` se hace en una migración simple.                         |
| Teléfonos      | `char(10)` con `CHECK (phone ~ '^[0-9]{10}$')`: solo los 10 dígitos, como los normaliza `validatePhone`.                                                                   |
| `created_at`   | `timestamptz NOT NULL DEFAULT now()` en todas las tablas. Se omite en las tablas de abajo para no repetir.                                                                 |
| `updated_at`   | `timestamptz NOT NULL DEFAULT now()`, actualizado por trigger, solo en tablas de catálogo y en `appointments`.                                                             |
| Autoría        | `created_by`, `updated_by`, `cancelled_by`, `voided_by`, `closed_by`, `paid_by` → `profiles.id`.                                                                           |
| Borrado        | No hay borrado físico en tablas operativas. Los catálogos se desactivan con `is_active`; las citas y los tickets se cancelan con estado. Las FK usan `ON DELETE RESTRICT`. |

Abreviaturas de las tablas: **Nulo** = admite `NULL`; **PK** = llave primaria; **FK** = llave foránea (tabla referida).

---

## Autenticación y personal

### `roles`

Catálogo de roles de acceso. Valores propuestos: `admin`, `manager` (encargado), `cashier`, `barber`. Una persona puede tener varios roles (ver `profile_roles`). El encargado administra el catálogo y los motivos de cancelación, y consulta agenda y clientes (migración `0017`). ⚠️ **[P30]** (lo que falta de sus permisos)

| Columna       | Tipo | Nulo | PK  | FK  | Restricción                          | Descripción                             |
| ------------- | ---- | ---- | --- | --- | ------------------------------------ | --------------------------------------- |
| `id`          | uuid | No   | ✓   |     |                                      | Identificador.                          |
| `code`        | text | No   |     |     | UNIQUE; `CHECK (code ~ '^[a-z_]+$')` | Código estable que usa el código y RLS. |
| `name`        | text | No   |     |     |                                      | Nombre visible ("Cajero").              |
| `description` | text | Sí   |     |     |                                      | Qué puede hacer el rol.                 |

### `profiles`

Persona del equipo con acceso al sistema. Relación 1:1 con `auth.users` de Supabase Auth.

| Columna      | Tipo        | Nulo | PK  | FK              | Restricción                           | Descripción                                                   |
| ------------ | ----------- | ---- | --- | --------------- | ------------------------------------- | ------------------------------------------------------------- |
| `id`         | uuid        | No   | ✓   | `auth.users.id` | `ON DELETE RESTRICT`                  | Mismo id que el usuario de Supabase Auth.                     |
| `full_name`  | text        | No   |     |                 | `CHECK (length(trim(full_name)) > 0)` | Nombre completo.                                              |
| `phone`      | char(10)    | Sí   |     |                 | Formato de 10 dígitos                 | Teléfono de contacto.                                         |
| `is_active`  | boolean     | No   |     |                 | DEFAULT `true`                        | Se desactiva cuando la persona deja de trabajar; no se borra. |
| `updated_at` | timestamptz | No   |     |                 |                                       | Última modificación.                                          |

Los roles ya no son una columna de `profiles`: están en `profile_roles`.

### `profile_roles`

Roles de cada persona (relación N:M entre `profiles` y `roles`). Ejemplo: el dueño tiene `admin` y `barber`.

| Columna      | Tipo | Nulo | PK  | FK            | Restricción                      | Descripción                                                             |
| ------------ | ---- | ---- | --- | ------------- | -------------------------------- | ----------------------------------------------------------------------- |
| `id`         | uuid | No   | ✓   |               |                                  | Identificador.                                                          |
| `profile_id` | uuid | No   |     | `profiles.id` | UNIQUE (`profile_id`, `role_id`) | Persona.                                                                |
| `role_id`    | uuid | No   |     | `roles.id`    |                                  | Rol asignado.                                                           |
| `created_by` | uuid | Sí   |     | `profiles.id` |                                  | Quién asignó el rol. Nulo solo para el primer administrador (arranque). |

Toda persona activa debe tener al menos un rol; se valida en la operación de alta de usuario.

---

## Clientes

### `customers`

Buscar: barbero activo, cajero (con o sin turno, migración `0016`), administrador y encargado (migración `0017`). Registrar: los mismos, menos el encargado. Editar: cajero en turno y administrador. Borrar: nadie (ver [seguridad.md](../seguridad.md)).

| Columna      | Tipo        | Nulo | PK  | FK            | Restricción                                                        | Descripción                                                                                                                                                                                                                                                                                 |
| ------------ | ----------- | ---- | --- | ------------- | ------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `id`         | uuid        | No   | ✓   |               |                                                                    | Identificador.                                                                                                                                                                                                                                                                              |
| `full_name`  | text        | No   |     |               | `CHECK (full_name ~ '\S\s+\S')` `NOT VALID`: al menos dos palabras | Nombre y apellidos, en un solo texto (la app los captura en dos campos y los une). Desde `0017` son obligatorios: la regla no revisa a los clientes anteriores, pero sí toda alta y **cualquier** edición, así que un cliente con una sola palabra se completa la próxima vez que se edite. |
| `phone`      | char(10)    | No   |     |               | Formato de 10 dígitos; UNIQUE                                      | Teléfono normalizado (obligatorio por regla). Único por cliente (confirmado, P6). Clave de búsqueda.                                                                                                                                                                                        |
| `notes`      | text        | Sí   |     |               |                                                                    | Notas libres. Otros datos opcionales se agregan cuando se definan. ⚠️ **[P7]**                                                                                                                                                                                                              |
| `created_by` | uuid        | No   |     | `profiles.id` |                                                                    | Quién registró al cliente.                                                                                                                                                                                                                                                                  |
| `updated_at` | timestamptz | No   |     |               |                                                                    | Última modificación.                                                                                                                                                                                                                                                                        |

---

## Barberos y servicios

### `barbers`

Leer: cajero en turno (calcula y revisa el pago semanal) y administrador, todos; barbero, solo su ficha. El encargado no lee esta tabla, porque incluye el porcentaje: recibe los nombres de `list_barber_names` (migración `0017`).

| Columna           | Tipo         | Nulo | PK  | FK            | Restricción                                 | Descripción                                                                                  |
| ----------------- | ------------ | ---- | --- | ------------- | ------------------------------------------- | -------------------------------------------------------------------------------------------- |
| `id`              | uuid         | No   | ✓   |               |                                             | Identificador.                                                                               |
| `profile_id`      | uuid         | Sí   |     | `profiles.id` | UNIQUE                                      | Cuenta de usuario del barbero (necesaria para que cree y elimine citas). ⚠️ **[P25]**        |
| `display_name`    | text         | No   |     |               | `CHECK (length(trim(display_name)) > 0)`    | Nombre que aparece en citas, tickets y el mensaje de WhatsApp.                               |
| `commission_rate` | numeric(5,2) | No   |     |               | `CHECK (commission_rate BETWEEN 0 AND 100)` | Porcentaje vigente: 55 para los 4 barberos, 100 para el dueño. Solo aplica a cortes futuros. |
| `is_active`       | boolean      | No   |     |               | DEFAULT `true`                              | Barbero activo.                                                                              |
| `updated_at`      | timestamptz  | No   |     |               |                                             | Última modificación.                                                                         |

### `service_sections`

Secciones del catálogo (migración `0017`). La migración crea "Cortes" con los dos cortes; las demás se dan de alta en `/catalogo`. Leer: todo el personal activo. Crear, editar y desactivar: administrador y encargado. Borrar: nadie (ver [seguridad.md](../seguridad.md)).

| Columna      | Tipo        | Nulo | PK  | FK  | Restricción                                                            | Descripción                                                                               |
| ------------ | ----------- | ---- | --- | --- | ---------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `id`         | uuid        | No   | ✓   |     |                                                                        | Identificador.                                                                            |
| `name`       | text        | No   |     |     | No vacío; UNIQUE sin distinguir mayúsculas ni espacios en los extremos | Nombre de la sección.                                                                     |
| `sort_order` | integer     | No   |     |     | DEFAULT `0`; `CHECK (sort_order >= 0)`                                 | Orden en la agenda y en el catálogo. Con empate, por nombre.                              |
| `is_active`  | boolean     | No   |     |     | DEFAULT `true`                                                         | No se puede desactivar si tiene servicios activos (trigger `check_section_deactivation`). |
| `updated_at` | timestamptz | No   |     |     |                                                                        | Última modificación.                                                                      |

### `services`

Catálogo de servicios, agrupado por secciones. La migración 0014 carga Corte grande ($170, nivel Grande) y Corte mediano ($100, nivel Mediano) con ids fijos; los demás los dan de alta el administrador y el encargado en `/catalogo` (migración `0017`), que también cambian precios. Leer: todo el personal activo. Borrar: nadie. Sin servicios de spa. ⚠️ **[P16]**

| Columna            | Tipo          | Nulo | PK  | FK                    | Restricción                                                                                                | Descripción                                                                                                                |
| ------------------ | ------------- | ---- | --- | --------------------- | ---------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| `id`               | uuid          | No   | ✓   |                       |                                                                                                            | Identificador.                                                                                                             |
| `name`             | text          | No   |     |                       | UNIQUE                                                                                                     | Nombre del servicio.                                                                                                       |
| `section_id`       | uuid          | No   |     | `service_sections.id` | `ON DELETE RESTRICT`; un servicio activo exige una sección activa (trigger `check_service_section_active`) | Sección a la que pertenece (migración `0017`).                                                                             |
| `level`            | text          | Sí   |     |                       | `CHECK (level IN ('large','medium'))`                                                                      | Nivel del corte: Grande o Mediano (migración 0014). Opcional desde `0017`: nulo si no aplica.                              |
| `price`            | numeric(12,2) | No   |     |                       | `CHECK (price > 0)` y `CHECK (price = trunc(price))`                                                       | Precio vigente en pesos enteros (igual para todos los barberos). Cambiarlo no altera citas ni ventas ya hechas.            |
| `duration_minutes` | integer       | No   |     |                       | `CHECK (duration_minutes > 0)`                                                                             | Duración en minutos (migración 0015). Corte grande 40 y Corte mediano 20. Con ella se calcula el fin reservado de la cita. |
| `is_active`        | boolean       | No   |     |                       | DEFAULT `true`                                                                                             | Servicio disponible.                                                                                                       |
| `updated_at`       | timestamptz   | No   |     |                       |                                                                                                            | Última modificación.                                                                                                       |

---

## Citas

### `cancellation_reasons`

Motivos para cancelar una cita (migración `0017`). La migración carga siete, en este orden: `reprogramado`, `no_show`, `cancelo_aviso`, `barbero_no_disponible`, `barberia_no_atiende`, `duplicada` y `otro`. Leer: todo el personal activo. Crear, editar nombre y orden, y desactivar: administrador y encargado, en `/catalogo`. Borrar: nadie (ver [seguridad.md](../seguridad.md)).

| Columna      | Tipo        | Nulo | PK  | FK  | Restricción                                                            | Descripción                                                                                                                                                       |
| ------------ | ----------- | ---- | --- | --- | ---------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `id`         | uuid        | No   | ✓   |     |                                                                        | Identificador.                                                                                                                                                    |
| `code`       | text        | No   |     |     | UNIQUE; `CHECK (code ~ '^[a-z0-9_]+$')`                                | Código estable. No se cambia desde la API: el código `otro` es el que exige nota. En los motivos nuevos la app lo deriva del nombre.                              |
| `name`       | text        | No   |     |     | No vacío; UNIQUE sin distinguir mayúsculas ni espacios en los extremos | Nombre visible. Si se edita, cambia también en las citas ya canceladas.                                                                                           |
| `sort_order` | integer     | No   |     |     | DEFAULT `0`; `CHECK (sort_order >= 0)`                                 | Orden en la lista. Con empate, por nombre.                                                                                                                        |
| `is_active`  | boolean     | No   |     |     | DEFAULT `true`                                                         | Un motivo inactivo no se puede usar en cancelaciones nuevas. El último activo no se puede desactivar (trigger `check_active_cancellation_reason`, error `23514`). |
| `updated_at` | timestamptz | No   |     |     |                                                                        | Última modificación.                                                                                                                                              |

Los cambios quedan en `audit_logs`.

### `appointments`

Cita registrada por el equipo a partir de un mensaje de WhatsApp, o **walk-in** (cliente sin cita) registrado al momento. El texto de confirmación se genera con los datos de la cita; no se guarda. Columnas y reglas de agenda: migración `0015`.

Cada cita tiene dos horarios:

- **Reservado** (`scheduled_at` a `ends_at`): lo que ocupa el lugar del barbero y se valida contra traslapes.
- **Real** (`started_at` a `finished_at`): lo pone la base al iniciar y al terminar. Empezar tarde no mueve ninguna reserva.

| Columna                  | Tipo        | Nulo | PK  | FK                        | Restricción                                                                                           | Descripción                                                                                                                                                                                                 |
| ------------------------ | ----------- | ---- | --- | ------------------------- | ----------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `id`                     | uuid        | No   | ✓   |                           |                                                                                                       | Identificador.                                                                                                                                                                                              |
| `customer_id`            | uuid        | Sí   |     | `customers.id`            | Obligatorio si `is_walk_in` es falso                                                                  | Cliente ya registrado (su teléfono es necesario para confirmar por WhatsApp). Opcional solo en walk-ins. ⚠️ **[P8]**                                                                                        |
| `barber_id`              | uuid        | No   |     | `barbers.id`              |                                                                                                       | Barbero asignado.                                                                                                                                                                                           |
| `scheduled_at`           | timestamptz | No   |     |                           |                                                                                                       | Inicio **reservado**. En un walk-in es la hora en que se registró.                                                                                                                                          |
| `ends_at`                | timestamptz | No   |     |                           | `CHECK (ends_at > scheduled_at)`                                                                      | Fin **reservado**: inicio + duración de los servicios. Si la cita termina antes, se recorta a la hora real y libera al barbero; nunca se alarga sola.                                                       |
| `is_walk_in`             | boolean     | No   |     |                           | DEFAULT `false`                                                                                       | Cliente sin cita. Nace en curso y con la hora de la base.                                                                                                                                                   |
| `started_at`             | timestamptz | Sí   |     |                           | Según el estado                                                                                       | Hora **real** de inicio. La pone la base.                                                                                                                                                                   |
| `finished_at`            | timestamptz | Sí   |     |                           | Según el estado; `>= started_at`                                                                      | Hora **real** de fin. La pone la base.                                                                                                                                                                      |
| `is_outside_hours`       | boolean     | No   |     |                           | Columna generada                                                                                      | Inicio (real o, si no ha empezado, reservado) fuera de lunes a sábado 08:00–20:00 o domingo 10:00–15:00, hora de `America/Mazatlan`. Solo informa. ⚠️ **[P34]** (no es la regla de comisiones)              |
| `status`                 | text        | No   |     |                           | `CHECK (status IN ('scheduled','in_progress','completed','paid','cancelled'))`; DEFAULT `'scheduled'` | Programada, en curso, terminada, cobrada o cancelada. ⚠️ **[P17]** (estado "no se presentó")                                                                                                                |
| `notes`                  | text        | Sí   |     |                           |                                                                                                       | Notas.                                                                                                                                                                                                      |
| `created_by`             | uuid        | No   |     | `profiles.id`             |                                                                                                       | Quién registró la cita.                                                                                                                                                                                     |
| `updated_by`             | uuid        | Sí   |     | `profiles.id`             |                                                                                                       | Último en modificarla.                                                                                                                                                                                      |
| `updated_at`             | timestamptz | No   |     |                           |                                                                                                       | Última modificación.                                                                                                                                                                                        |
| `cancelled_at`           | timestamptz | Sí   |     |                           | Obligatorio si `status = 'cancelled'`                                                                 | Cuándo se canceló (cancelación lógica). Lo pone la base con `now()`; la API no lo acepta (migración `0015`). ⚠️ **[P3]**                                                                                    |
| `cancelled_by`           | uuid        | Sí   |     | `profiles.id`             | Obligatorio si `status = 'cancelled'`                                                                 | Quién la canceló. Lo pone la base con la sesión; la API no lo acepta. El nombre lo ven administrador, encargado y cajero en turno, con `list_appointment_cancellers`; el barbero, solo el suyo. ⚠️ **[P3]** |
| `cancellation_reason_id` | uuid        | Sí   |     | `cancellation_reasons.id` | Obligatorio si `status = 'cancelled'`; nulo si no. `ON DELETE RESTRICT`                               | Motivo de la cancelación (migración `0017`). ⚠️ **[P3]**                                                                                                                                                    |
| `cancellation_note`      | text        | Sí   |     |                           | Máximo 120 caracteres; obligatoria si el motivo es `otro`                                             | Nota de la cancelación (migración `0017`). Opcional con los demás motivos.                                                                                                                                  |

Hasta la migración `0015` el motivo era un texto libre (`cancellation_reason`). La `0017` lo quita: las citas ya canceladas quedan con el motivo `otro` y su texto como nota.

Restricciones de tabla:

- `appointments_cancellation_reason_chk`: `CHECK ((status = 'cancelled') = (cancellation_reason_id IS NOT NULL))`.
- `appointments_cancellation_note_chk`: solo las canceladas llevan nota, de máximo 120 caracteres.
- Trigger `check_appointment_cancellation`: el motivo existe y está activo al cancelar; con `otro`, la nota es obligatoria (error `23514`).
- `CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL AND cancelled_by IS NOT NULL))`.
- `appointments_no_overlap`: `EXCLUDE USING gist (barber_id WITH =, tstzrange(scheduled_at, ends_at, '[)') WITH &&) WHERE (status <> 'cancelled')`. Un barbero no puede tener dos reservas traslapadas (error `23P01`). Las citas seguidas sí se permiten. Usa la extensión `btree_gist` (0001).
- `appointments_real_times_chk`: programada, sin hora real; en curso, solo inicio; terminada y cobrada, inicio y fin.

Cambios de estado permitidos (trigger `apply_appointment_status`):

| De            | A                          | Qué guarda la base                                    |
| ------------- | -------------------------- | ----------------------------------------------------- |
| `scheduled`   | `in_progress`, `cancelled` | `started_at`; o quién, cuándo y motivo de cancelación |
| `in_progress` | `completed`, `cancelled`   | `finished_at`; o quién, cuándo y motivo               |
| `completed`   | `paid`                     | Lo hará el cobro del ticket (T3); no se marca a mano  |

### `appointment_services`

| Columna          | Tipo          | Nulo | PK  | FK                | Restricción                             | Descripción                                                                            |
| ---------------- | ------------- | ---- | --- | ----------------- | --------------------------------------- | -------------------------------------------------------------------------------------- |
| `id`             | uuid          | No   | ✓   |                   |                                         | Identificador.                                                                         |
| `appointment_id` | uuid          | No   |     | `appointments.id` |                                         | Cita.                                                                                  |
| `service_id`     | uuid          | No   |     | `services.id`     | UNIQUE (`appointment_id`, `service_id`) | Servicio agendado.                                                                     |
| `quoted_price`   | numeric(12,2) | No   |     |                   | `CHECK (quoted_price >= 0)`             | Costo informado al cliente al agendar (copia histórica; va en el mensaje de WhatsApp). |

### Funciones de la agenda (RPC)

Las dos primeras guardan la cita y sus servicios en una sola transacción y son `SECURITY INVOKER`: no dan permisos nuevos. Las otras dos son `SECURITY DEFINER` y validan el rol por dentro (ver [seguridad.md](../seguridad.md)).

| Función                       | Qué hace                                                                                                                                                                                                                                  |
| ----------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `create_appointment`          | Crea una cita o un walk-in. Calcula `ends_at` con la duración de los servicios y copia su precio en `quoted_price`. Devuelve el id.                                                                                                       |
| `update_appointment`          | Cambia o reasigna barbero, cliente, hora, servicios y notas, y recalcula `ends_at`. Los servicios que se conservan mantienen su `quoted_price`. La hora reservada solo cambia si sigue `scheduled`.                                       |
| `list_appointment_cancellers` | Devuelve quién canceló cada cita (`appointment_id`, `cancelled_by_name`). Administrador, encargado y cajero en turno reciben el nombre; el barbero, el suyo u "Otra persona", solo de su agenda. La fecha y hora están en `cancelled_at`. |
| `list_barber_names`           | Devuelve `barber_id` y `display_name`, sin el porcentaje de comisión (migración `0017`). Sin argumento, los barberos activos; con una lista de ids, esos, aunque estén inactivos. El barbero solo recibe el suyo.                         |

---

## Caja

### `daily_closings`

Día de operación y su corte diario con folio. Se crea al abrir el primer turno del día.

| Columna                     | Tipo          | Nulo | PK  | FK            | Restricción                                             | Descripción                                                                |
| --------------------------- | ------------- | ---- | --- | ------------- | ------------------------------------------------------- | -------------------------------------------------------------------------- |
| `id`                        | uuid          | No   | ✓   |               |                                                         | Identificador.                                                             |
| `business_date`             | date          | No   |     |               | UNIQUE                                                  | Día de negocio. ⚠️ **[P24]** (zona horaria)                                |
| `folio`                     | text          | Sí   |     |               | UNIQUE                                                  | Folio del corte diario; se asigna al cerrar. ⚠️ **[P4]** (formato)         |
| `status`                    | text          | No   |     |               | `CHECK (status IN ('open','closed'))`; DEFAULT `'open'` | Estado del día.                                                            |
| `envelope_register_amount`  | numeric(12,2) | Sí   |     |               | `CHECK (>= 0)`                                          | Efectivo en el sobre de caja. ⚠️ **[P31]**                                 |
| `envelope_barbers_amount`   | numeric(12,2) | Sí   |     |               | `CHECK (>= 0)`                                          | Efectivo en el sobre de barberos. ⚠️ **[P31]**                             |
| `envelope_products_amount`  | numeric(12,2) | Sí   |     |               | `CHECK (>= 0)`                                          | Efectivo en el sobre de productos (separado del de barberos). ⚠️ **[P31]** |
| `expected_cash_snapshot`    | numeric(12,2) | Sí   |     |               |                                                         | Efectivo esperado del día, calculado al cerrar (copia del cuadre).         |
| `counted_cash`              | numeric(12,2) | Sí   |     |               | `CHECK (>= 0)`                                          | Efectivo contado al cierre del día.                                        |
| `difference_responsible_id` | uuid          | Sí   |     | `profiles.id` | Obligatorio si `counted_cash <> expected_cash_snapshot` | Responsable de la diferencia de cuadre.                                    |
| `difference_notes`          | text          | Sí   |     |               | Obligatorio si hay diferencia                           | Explicación de la diferencia.                                              |
| `closed_at`                 | timestamptz   | Sí   |     |               |                                                         | Momento del cierre.                                                        |
| `closed_by`                 | uuid          | Sí   |     | `profiles.id` |                                                         | Quién hizo el cierre.                                                      |
| `notes`                     | text          | Sí   |     |               |                                                         | Observaciones.                                                             |

Restricciones de tabla: si `status = 'closed'`, entonces `folio`, `closed_at`, `closed_by`, `expected_cash_snapshot`, `counted_cash` y los tres sobres son obligatorios. El **cuadre es diario** (P11): la diferencia (`counted_cash - expected_cash_snapshot`) no se guarda; si no es cero, se exigen responsable y explicación. ⚠️ **[P31]** (qué va en cada sobre)

### `cash_shifts`

Turno de caja. Lunes a sábado: `morning` y `afternoon`; domingo: `sunday` (turno único).

| Columna            | Tipo          | Nulo | PK  | FK                  | Restricción                                                                         | Descripción                                                                                     |
| ------------------ | ------------- | ---- | --- | ------------------- | ----------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `id`               | uuid          | No   | ✓   |                     |                                                                                     | Identificador.                                                                                  |
| `daily_closing_id` | uuid          | No   |     | `daily_closings.id` | UNIQUE (`daily_closing_id`, `shift_type`)                                           | Día al que pertenece.                                                                           |
| `cashier_id`       | uuid          | No   |     | `profiles.id`       |                                                                                     | Cajero del turno. Todas las operaciones del turno quedan ligadas a él.                          |
| `shift_type`       | text          | No   |     |                     | `CHECK (shift_type IN ('morning','afternoon','sunday'))`                            | Tipo de turno. Coherencia con el día de la semana: se valida en la transacción de apertura.     |
| `status`           | text          | No   |     |                     | `CHECK (status IN ('open','closed'))`; índice único parcial `WHERE status = 'open'` | Solo un turno abierto a la vez (un solo cajero activo).                                         |
| `opened_at`        | timestamptz   | No   |     |                     | DEFAULT `now()`                                                                     | Apertura.                                                                                       |
| `opening_float`    | numeric(12,2) | No   |     |                     | `CHECK (>= 0)`                                                                      | Fondo inicial. En el turno de la tarde es el monto verificado en `shift_handoffs`. ⚠️ **[P12]** |
| `closed_at`        | timestamptz   | Sí   |     |                     | Obligatorio si `status = 'closed'`                                                  | Cierre.                                                                                         |

El conteo de efectivo y la diferencia de cuadre ya no están en el turno: el cuadre es diario (`daily_closings`) y el paso de mañana a tarde queda en `shift_handoffs`.

### `shift_handoffs`

Entrega de turno de lunes a sábado: la cajera de la mañana deja una nota con el efectivo que entrega, y la cajera de la tarde verifica su fondo inicial. El domingo tiene un solo turno y no lleva entrega. Quién entrega y quién recibe se obtienen de `cash_shifts.cashier_id` de cada turno.

| Columna              | Tipo          | Nulo | PK  | FK               | Restricción                                          | Descripción                                                     |
| -------------------- | ------------- | ---- | --- | ---------------- | ---------------------------------------------------- | --------------------------------------------------------------- |
| `id`                 | uuid          | No   | ✓   |                  |                                                      | Identificador.                                                  |
| `from_shift_id`      | uuid          | No   |     | `cash_shifts.id` | UNIQUE                                               | Turno que entrega (mañana).                                     |
| `to_shift_id`        | uuid          | Sí   |     | `cash_shifts.id` | UNIQUE; `CHECK (to_shift_id <> from_shift_id)`       | Turno que recibe (tarde). Nulo hasta que la tarde verifica.     |
| `delivered_amount`   | numeric(12,2) | No   |     |                  | `CHECK (>= 0)`                                       | Efectivo que la mañana declara entregar.                        |
| `handoff_note`       | text          | No   |     |                  | `CHECK (length(trim(handoff_note)) > 0)`             | Nota de entrega de la cajera de la mañana.                      |
| `delivered_at`       | timestamptz   | No   |     |                  | DEFAULT `now()`                                      | Momento de la entrega.                                          |
| `withdrawn_amount`   | numeric(12,2) | Sí   |     |                  | `CHECK (>= 0)`                                       | Efectivo retirado del cajón al entregar. Opcional. ⚠️ **[P12]** |
| `verified_amount`    | numeric(12,2) | Sí   |     |                  | `CHECK (>= 0)`                                       | Fondo que contó la cajera de la tarde.                          |
| `verified_at`        | timestamptz   | Sí   |     |                  |                                                      | Momento de la verificación.                                     |
| `verification_notes` | text          | Sí   |     |                  | Obligatorio si `verified_amount <> delivered_amount` | Explicación si lo contado no coincide con lo entregado.         |

Restricciones de tabla: `to_shift_id`, `verified_amount` y `verified_at` van juntos (los tres nulos o los tres con valor). Que el turno que entrega sea `morning`, el que recibe sea `afternoon` del mismo día, y que el `opening_float` de la tarde sea igual a `verified_amount`, se valida en la transacción de apertura. ⚠️ **[P12]**

### `cash_movements`

Entradas y salidas de efectivo que **no** son cobros de tickets (los cobros están en `sale_payments`).

| Columna         | Tipo          | Nulo | PK  | FK               | Restricción                                                                                                    | Descripción                                                                                                    |
| --------------- | ------------- | ---- | --- | ---------------- | -------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- |
| `id`            | uuid          | No   | ✓   |                  |                                                                                                                | Identificador.                                                                                                 |
| `cash_shift_id` | uuid          | No   |     | `cash_shifts.id` |                                                                                                                | Turno en que ocurrió.                                                                                          |
| `movement_type` | text          | No   |     |                  | `CHECK (movement_type IN ('barber_loan','barber_settlement','cashier_payment','purchase','expense','income'))` | Tipo. La dirección se deduce del tipo: solo `income` es entrada; los demás son salidas. ⚠️ **[P20]** **[P22]** |
| `amount`        | numeric(12,2) | No   |     |                  | `CHECK (amount > 0)`                                                                                           | Importe, siempre positivo.                                                                                     |
| `description`   | text          | Sí   |     |                  | Obligatorio si `movement_type IN ('expense','income')`                                                         | Concepto.                                                                                                      |
| `created_by`    | uuid          | No   |     | `profiles.id`    |                                                                                                                | Quién lo registró.                                                                                             |

---

## Ventas

### `sales`

Ticket de cobro. Un ticket puede tener cortes, productos o ambos. Un corte sin cita es un ticket sin `appointment_id`.

| Columna          | Tipo        | Nulo | PK  | FK                | Restricción                                                                | Descripción                                                                                                                             |
| ---------------- | ----------- | ---- | --- | ----------------- | -------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| `id`             | uuid        | No   | ✓   |                   |                                                                            | Identificador.                                                                                                                          |
| `cash_shift_id`  | uuid        | No   |     | `cash_shifts.id`  |                                                                            | Turno (y cajero) en que se registró.                                                                                                    |
| `customer_id`    | uuid        | Sí   |     | `customers.id`    |                                                                            | Cliente, si se registró. ⚠️ **[P8]**                                                                                                    |
| `appointment_id` | uuid        | Sí   |     | `appointments.id` | UNIQUE                                                                     | Cita que se cobra, si existe. Nulo en cortes sin cita (flujo principal).                                                                |
| `status`         | text        | No   |     |                   | `CHECK (status IN ('open','paid','cancelled','voided'))`; DEFAULT `'open'` | `open`: en proceso; `paid`: terminado y cobrado (activo); `cancelled`: descartado antes de cobrar; `voided`: cobrado y después anulado. |
| `paid_at`        | timestamptz | Sí   |     |                   | Obligatorio si `status IN ('paid','voided')`                               | Momento del cobro; ahí nace la comisión.                                                                                                |
| `cancelled_at`   | timestamptz | Sí   |     |                   | Obligatorio si `status = 'cancelled'`                                      | Cancelación.                                                                                                                            |
| `cancelled_by`   | uuid        | Sí   |     | `profiles.id`     | Obligatorio si `status = 'cancelled'`                                      | Quién canceló.                                                                                                                          |
| `voided_at`      | timestamptz | Sí   |     |                   | Obligatorio si `status = 'voided'`                                         | Momento de la anulación.                                                                                                                |
| `voided_by`      | uuid        | Sí   |     | `profiles.id`     | Obligatorio si `status = 'voided'`                                         | Quién anuló. ⚠️ **[P32]** (quién puede hacerlo)                                                                                         |
| `void_reason`    | text        | Sí   |     |                   | Obligatorio y no vacío si `status = 'voided'`                              | Motivo de la anulación.                                                                                                                 |
| `created_by`     | uuid        | No   |     | `profiles.id`     |                                                                            | Cajero que registró el ticket.                                                                                                          |

Restricción de tabla: `(status = 'voided') = (voided_at IS NOT NULL AND voided_by IS NOT NULL AND length(trim(void_reason)) > 0)`. Un ticket solo pasa a `voided` desde `paid`, y nunca se borra (P18). Qué pasa con el dinero, los productos y la propina de un ticket anulado: ⚠️ **[P32]**. La lógica de anulación (T5) no se implementa en las migraciones hasta resolver P32; solo existen las columnas y sus restricciones.

### `sale_items`

| Columna      | Tipo          | Nulo | PK  | FK            | Restricción                                  | Descripción                                                                                                 |
| ------------ | ------------- | ---- | --- | ------------- | -------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| `id`         | uuid          | No   | ✓   |               |                                              | Identificador.                                                                                              |
| `sale_id`    | uuid          | No   |     | `sales.id`    |                                              | Ticket.                                                                                                     |
| `item_type`  | text          | No   |     |               | `CHECK (item_type IN ('service','product'))` | Corte o producto.                                                                                           |
| `service_id` | uuid          | Sí   |     | `services.id` | Obligatorio si `service`, nulo si `product`  | Servicio.                                                                                                   |
| `product_id` | uuid          | Sí   |     | `products.id` | Obligatorio si `product`, nulo si `service`  | Producto.                                                                                                   |
| `barber_id`  | uuid          | Sí   |     | `barbers.id`  | Obligatorio si `service`, nulo si `product`  | Barbero que hizo el corte. Los productos no tienen comisión.                                                |
| `quantity`   | integer       | No   |     |               | `CHECK (quantity > 0)`; `= 1` si `service`   | Cantidad. Un corte por línea para tener una comisión por corte.                                             |
| `unit_price` | numeric(12,2) | No   |     |               | `CHECK (unit_price >= 0)`                    | Precio del catálogo al momento de la venta, **sin descuento** (copia histórica). Es la base de la comisión. |

El importe de la línea (`unit_price * quantity - sale_discounts.amount`) se calcula; no se guarda. El descuento ya no es una columna de la línea: está en `sale_discounts`.

### `sale_discounts`

Descuento de una línea, registrado aparte del precio (P9). Solo el dueño puede autorizarlo. No cambia la comisión, que se calcula sobre el precio sin descuento.

| Columna         | Tipo          | Nulo | PK  | FK              | Restricción                                 | Descripción                                                                              |
| --------------- | ------------- | ---- | --- | --------------- | ------------------------------------------- | ---------------------------------------------------------------------------------------- |
| `id`            | uuid          | No   | ✓   |                 |                                             | Identificador.                                                                           |
| `sale_item_id`  | uuid          | No   |     | `sale_items.id` | UNIQUE                                      | Línea descontada (un descuento por línea).                                               |
| `amount`        | numeric(12,2) | No   |     |                 | `CHECK (amount > 0)`; ≤ importe de la línea | Monto del descuento. El tope contra la línea se valida con trigger (está en otra tabla). |
| `reason`        | text          | No   |     |                 | `CHECK (length(trim(reason)) > 0)`          | Motivo.                                                                                  |
| `authorized_by` | uuid          | No   |     | `profiles.id`   | Debe tener rol `admin` (trigger)            | Quién autorizó: el dueño. ⚠️ **[P30]** **[P33]**                                         |
| `authorized_at` | timestamptz   | No   |     |                 | DEFAULT `now()`                             | Momento de la autorización.                                                              |
| `created_by`    | uuid          | No   |     | `profiles.id`   |                                             | Quién lo registró (normalmente el cajero del turno).                                     |

### `sale_payments`

| Columna            | Tipo          | Nulo | PK  | FK         | Restricción                           | Descripción                           |
| ------------------ | ------------- | ---- | --- | ---------- | ------------------------------------- | ------------------------------------- |
| `id`               | uuid          | No   | ✓   |            |                                       | Identificador.                        |
| `sale_id`          | uuid          | No   |     | `sales.id` |                                       | Ticket.                               |
| `method`           | text          | No   |     |            | `CHECK (method IN ('cash','card'))`   | Forma de pago. ⚠️ **[P10]**           |
| `amount`           | numeric(12,2) | No   |     |            | `CHECK (amount > 0)`                  | Importe pagado con esta forma.        |
| `terminal_voucher` | text          | Sí   |     |            | Obligatorio si `card`, nulo si `cash` | Número de comprobante de la terminal. |

Al cobrar se valida que la suma de pagos sea igual a la suma de líneas, menos los descuentos, más las propinas del ticket.

### `tips`

| Columna         | Tipo          | Nulo | PK  | FK                      | Restricción                         | Descripción                                               |
| --------------- | ------------- | ---- | --- | ----------------------- | ----------------------------------- | --------------------------------------------------------- |
| `id`            | uuid          | No   | ✓   |                         |                                     | Identificador.                                            |
| `sale_id`       | uuid          | No   |     | `sales.id`              |                                     | Ticket en que se dio la propina.                          |
| `barber_id`     | uuid          | No   |     | `barbers.id`            |                                     | Barbero que la recibe (100%).                             |
| `method`        | text          | No   |     |                         | `CHECK (method IN ('cash','card'))` | Forma de pago. ⚠️ **[P21]**                               |
| `amount`        | numeric(12,2) | No   |     |                         | `CHECK (amount > 0)`                | Importe.                                                  |
| `settlement_id` | uuid          | Sí   |     | `barber_settlements.id` |                                     | Liquidación en que se pagó; nulo mientras esté pendiente. |

---

## Comisiones y liquidación

### `commissions`

Libro de comisiones: una fila `earned` por corte cobrado, creada en la misma transacción que marca el ticket como `paid`. Si el ticket se anula, se agrega una fila `reversal` con el importe en negativo; la fila original **nunca se borra ni se modifica** (P18).

| Columna                  | Tipo          | Nulo | PK  | FK                      | Restricción                                                                | Descripción                                                                                             |
| ------------------------ | ------------- | ---- | --- | ----------------------- | -------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| `id`                     | uuid          | No   | ✓   |                         |                                                                            | Identificador.                                                                                          |
| `sale_item_id`           | uuid          | No   |     | `sale_items.id`         | UNIQUE (`sale_item_id`, `entry_type`)                                      | Línea de servicio. El barbero es `sale_items.barber_id`. Máximo una comisión y una reversión por línea. |
| `entry_type`             | text          | No   |     |                         | `CHECK (entry_type IN ('earned','reversal'))`; DEFAULT `'earned'`          | `earned`: comisión ganada; `reversal`: reversión por anulación.                                         |
| `reverses_commission_id` | uuid          | Sí   |     | `commissions.id`        | UNIQUE; obligatorio si y solo si `entry_type = 'reversal'`                 | Comisión que se revierte.                                                                               |
| `base_amount`            | numeric(12,2) | No   |     |                         | `CHECK (base_amount >= 0)`                                                 | Base usada: el **precio del corte sin descuento** (`sale_items.unit_price`), confirmado en P9.          |
| `commission_rate`        | numeric(5,2)  | No   |     |                         | `CHECK (commission_rate BETWEEN 0 AND 100)`                                | Porcentaje usado (copia de `barbers.commission_rate`).                                                  |
| `amount`                 | numeric(12,2) | No   |     |                         | `CHECK (amount = round(amount))`; `>= 0` si `earned`, `<= 0` si `reversal` | Parte del barbero, en pesos enteros; negativa en la reversión. ⚠️ **[P26]** (redondeo)                  |
| `earned_at`              | timestamptz   | No   |     |                         |                                                                            | Momento en que nació (`sales.paid_at`, o `sales.voided_at` en la reversión).                            |
| `settlement_id`          | uuid          | Sí   |     | `barber_settlements.id` |                                                                            | Liquidación en que se pagó o descontó; nulo = pendiente.                                                |

Si la comisión original ya se pagó en una liquidación, la reversión queda pendiente y se descuenta en la siguiente.

### `barber_settlements`

Liquidación semanal. Su total se obtiene de las filas ligadas.

| Columna            | Tipo          | Nulo | PK  | FK                  | Restricción                                                                                       | Descripción                                      |
| ------------------ | ------------- | ---- | --- | ------------------- | ------------------------------------------------------------------------------------------------- | ------------------------------------------------ |
| `id`               | uuid          | No   | ✓   |                     |                                                                                                   | Identificador.                                   |
| `barber_id`        | uuid          | No   |     | `barbers.id`        |                                                                                                   | Barbero liquidado. ⚠️ **[P27]** (dueño)          |
| `period_start`     | date          | No   |     |                     | UNIQUE (`barber_id`, `period_start`); sin traslape de periodos por barbero (`EXCLUDE USING gist`) | Inicio del periodo. ⚠️ **[P2]**                  |
| `period_end`       | date          | No   |     |                     | `CHECK (period_end >= period_start)`                                                              | Fin del periodo.                                 |
| `paid_amount`      | numeric(12,2) | No   |     |                     | `CHECK (paid_amount >= 0)`                                                                        | Importe entregado al barbero.                    |
| `paid_at`          | timestamptz   | No   |     |                     |                                                                                                   | Fecha del pago.                                  |
| `paid_by`          | uuid          | No   |     | `profiles.id`       |                                                                                                   | Responsable del pago.                            |
| `cash_movement_id` | uuid          | Sí   |     | `cash_movements.id` | UNIQUE                                                                                            | Salida de efectivo con que se pagó. ⚠️ **[P22]** |
| `notes`            | text          | Sí   |     |                     |                                                                                                   | Observaciones.                                   |

Total a pagar = Σ `commissions.amount` (incluye reversiones en negativo) + Σ `tips.amount` + Σ `barber_pending_balances.amount` (aplicados) − Σ `barber_deductions.amount`, de las filas con este `settlement_id` (o `applied_settlement_id`). Si `paid_amount` es menor que el total, la diferencia se registra como un nuevo saldo pendiente con `origin_settlement_id` = esta liquidación.

### `barber_deductions`

Préstamos que se descuentan al barbero en la liquidación. Una **recarga** es un préstamo con concepto "recarga" (P13); se distingue con `deduction_type`.

| Columna            | Tipo          | Nulo | PK  | FK                      | Restricción                                     | Descripción                                        |
| ------------------ | ------------- | ---- | --- | ----------------------- | ----------------------------------------------- | -------------------------------------------------- |
| `id`               | uuid          | No   | ✓   |                         |                                                 | Identificador.                                     |
| `barber_id`        | uuid          | No   |     | `barbers.id`            |                                                 | Barbero.                                           |
| `deduction_type`   | text          | No   |     |                         | `CHECK (deduction_type IN ('loan','recharge'))` | Préstamo (`loan`) o recarga (`recharge`).          |
| `amount`           | numeric(12,2) | No   |     |                         | `CHECK (amount > 0)`                            | Importe a descontar.                               |
| `description`      | text          | Sí   |     |                         |                                                 | Detalle.                                           |
| `cash_movement_id` | uuid          | Sí   |     | `cash_movements.id`     | UNIQUE                                          | Salida de efectivo, si el préstamo se dio de caja. |
| `settlement_id`    | uuid          | Sí   |     | `barber_settlements.id` |                                                 | Liquidación en que se descontó; nulo = pendiente.  |
| `created_by`       | uuid          | No   |     | `profiles.id`           |                                                 | Quién lo registró.                                 |

### `barber_pending_balances`

Saldos chicos a favor del barbero que pasan a la siguiente liquidación. No son deudas. ⚠️ **[P14]**

| Columna                 | Tipo          | Nulo | PK  | FK                      | Restricción                                                           | Descripción                                       |
| ----------------------- | ------------- | ---- | --- | ----------------------- | --------------------------------------------------------------------- | ------------------------------------------------- |
| `id`                    | uuid          | No   | ✓   |                         |                                                                       | Identificador.                                    |
| `barber_id`             | uuid          | No   |     | `barbers.id`            |                                                                       | Barbero a favor.                                  |
| `amount`                | numeric(12,2) | No   |     |                         | `CHECK (amount > 0)`                                                  | Monto a favor.                                    |
| `reason`                | text          | Sí   |     |                         |                                                                       | Origen del saldo.                                 |
| `origin_settlement_id`  | uuid          | Sí   |     | `barber_settlements.id` |                                                                       | Liquidación que lo generó (si nació de una).      |
| `applied_settlement_id` | uuid          | Sí   |     | `barber_settlements.id` | `CHECK (applied_settlement_id IS DISTINCT FROM origin_settlement_id)` | Liquidación en que se pagó; nulo = aún pendiente. |
| `created_by`            | uuid          | No   |     | `profiles.id`           |                                                                       | Quién lo registró.                                |

---

## Pago de cajeros

### `cashier_pay_rates`

Tarifas **por turno** (P1): $200 por cada turno de lunes a sábado (`morning` o `afternoon`) y $300 por el turno de domingo.

| Columna          | Tipo          | Nulo | PK  | FK            | Restricción                                                                               | Descripción                                                                                     |
| ---------------- | ------------- | ---- | --- | ------------- | ----------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `id`             | uuid          | No   | ✓   |               |                                                                                           | Identificador.                                                                                  |
| `day_type`       | text          | No   |     |               | `CHECK (day_type IN ('monday_saturday','sunday'))`; UNIQUE (`day_type`, `effective_from`) | Tipo de día del turno: `sunday` para `shift_type = 'sunday'`, `monday_saturday` para los demás. |
| `amount`         | numeric(12,2) | No   |     |               | `CHECK (amount > 0)`                                                                      | Pago por turno.                                                                                 |
| `effective_from` | date          | No   |     |               |                                                                                           | Desde cuándo aplica. La tarifa vigente es la de mayor `effective_from` ≤ fecha del turno.       |
| `created_by`     | uuid          | No   |     | `profiles.id` |                                                                                           | Quién la registró.                                                                              |

### `cashier_payments`

Un registro por **turno** trabajado (P1). Si una cajera cubre mañana y tarde el mismo día, tiene dos pagos. Los cajeros no cortan ni generan comisión. La cajera y la fecha se obtienen del turno (`cash_shifts.cashier_id` y `daily_closings.business_date`), por eso no se repiten aquí.

| Columna            | Tipo          | Nulo | PK  | FK                     | Restricción                         | Descripción                                                                                                   |
| ------------------ | ------------- | ---- | --- | ---------------------- | ----------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| `id`               | uuid          | No   | ✓   |                        |                                     | Identificador.                                                                                                |
| `cash_shift_id`    | uuid          | No   |     | `cash_shifts.id`       | UNIQUE                              | Turno pagado. Un turno se paga una sola vez.                                                                  |
| `pay_rate_id`      | uuid          | No   |     | `cashier_pay_rates.id` |                                     | Tarifa aplicada (según el tipo de turno).                                                                     |
| `amount`           | numeric(12,2) | No   |     |                        | `CHECK (amount > 0)`                | Importe a pagar (copia de la tarifa).                                                                         |
| `paid_at`          | timestamptz   | Sí   |     |                        | Junto con `paid_by`                 | Fecha de pago (sábado para los turnos de lunes a sábado; el mismo domingo para el domingo). Nulo = pendiente. |
| `paid_by`          | uuid          | Sí   |     | `profiles.id`          | Obligatorio si `paid_at` no es nulo | Responsable del pago.                                                                                         |
| `cash_movement_id` | uuid          | Sí   |     | `cash_movements.id`    |                                     | Salida de efectivo (puede cubrir varios turnos). ⚠️ **[P22]**                                                 |

---

## Inventario y compras

### `products`

| Columna      | Tipo          | Nulo | PK  | FK  | Restricción              | Descripción              |
| ------------ | ------------- | ---- | --- | --- | ------------------------ | ------------------------ |
| `id`         | uuid          | No   | ✓   |     |                          | Identificador.           |
| `name`       | text          | No   |     |     | UNIQUE                   | Nombre.                  |
| `sale_price` | numeric(12,2) | No   |     |     | `CHECK (sale_price > 0)` | Precio de venta vigente. |
| `is_active`  | boolean       | No   |     |     | DEFAULT `true`           | Se sigue vendiendo.      |
| `updated_at` | timestamptz   | No   |     |     |                          | Última modificación.     |

La existencia **no** es una columna: es `SUM(inventory_movements.quantity)` del producto.

### `inventory_movements`

| Columna            | Tipo    | Nulo | PK  | FK                  | Restricción                                                   | Descripción                               |
| ------------------ | ------- | ---- | --- | ------------------- | ------------------------------------------------------------- | ----------------------------------------- |
| `id`               | uuid    | No   | ✓   |                     |                                                               | Identificador.                            |
| `product_id`       | uuid    | No   |     | `products.id`       |                                                               | Producto.                                 |
| `movement_type`    | text    | No   |     |                     | `CHECK (movement_type IN ('purchase','sale','adjustment'))`   | Tipo. ⚠️ **[P28]** (ajustes)              |
| `quantity`         | integer | No   |     |                     | `CHECK (quantity <> 0)`; `> 0` si `purchase`, `< 0` si `sale` | Cantidad con signo: entra (+) o sale (−). |
| `sale_item_id`     | uuid    | Sí   |     | `sale_items.id`     | Obligatorio si `sale`                                         | Línea de venta que lo generó.             |
| `purchase_item_id` | uuid    | Sí   |     | `purchase_items.id` | UNIQUE; obligatorio si `purchase`                             | Línea de compra que lo generó.            |
| `reason`           | text    | Sí   |     |                     | Obligatorio si `adjustment`                                   | Motivo del ajuste.                        |
| `created_by`       | uuid    | No   |     | `profiles.id`       |                                                               | Quién lo registró.                        |

### `suppliers`

⚠️ **[P19]** Tabla de la lista preliminar; las reglas de negocio no mencionan proveedores.

| Columna      | Tipo        | Nulo | PK  | FK  | Restricción           | Descripción           |
| ------------ | ----------- | ---- | --- | --- | --------------------- | --------------------- |
| `id`         | uuid        | No   | ✓   |     |                       | Identificador.        |
| `name`       | text        | No   |     |     | UNIQUE                | Nombre del proveedor. |
| `phone`      | char(10)    | Sí   |     |     | Formato de 10 dígitos | Teléfono.             |
| `notes`      | text        | Sí   |     |     |                       | Notas.                |
| `is_active`  | boolean     | No   |     |     | DEFAULT `true`        | Proveedor activo.     |
| `updated_at` | timestamptz | No   |     |     |                       | Última modificación.  |

### `purchases`

⚠️ **[P19]**

| Columna            | Tipo        | Nulo | PK  | FK                  | Restricción | Descripción                             |
| ------------------ | ----------- | ---- | --- | ------------------- | ----------- | --------------------------------------- |
| `id`               | uuid        | No   | ✓   |                     |             | Identificador.                          |
| `supplier_id`      | uuid        | Sí   |     | `suppliers.id`      |             | Proveedor, si se registró.              |
| `purchased_at`     | timestamptz | No   |     |                     |             | Fecha de compra.                        |
| `invoice_number`   | text        | Sí   |     |                     |             | Número de nota o factura.               |
| `cash_movement_id` | uuid        | Sí   |     | `cash_movements.id` | UNIQUE      | Salida de efectivo, si se pagó de caja. |
| `notes`            | text        | Sí   |     |                     |             | Notas.                                  |
| `created_by`       | uuid        | No   |     | `profiles.id`       |             | Quién la registró.                      |

### `purchase_items`

| Columna       | Tipo          | Nulo | PK  | FK             | Restricción                          | Descripción                              |
| ------------- | ------------- | ---- | --- | -------------- | ------------------------------------ | ---------------------------------------- |
| `id`          | uuid          | No   | ✓   |                |                                      | Identificador.                           |
| `purchase_id` | uuid          | No   |     | `purchases.id` | UNIQUE (`purchase_id`, `product_id`) | Compra.                                  |
| `product_id`  | uuid          | No   |     | `products.id`  |                                      | Producto.                                |
| `quantity`    | integer       | No   |     |                | `CHECK (quantity > 0)`               | Piezas compradas.                        |
| `unit_cost`   | numeric(12,2) | No   |     |                | `CHECK (unit_cost >= 0)`             | Costo unitario pagado (copia histórica). |

---

## Auditoría

### `audit_logs`

Bitácora de cambios, llenada por triggers. Solo se inserta; nunca se modifica ni se borra.

| Columna        | Tipo        | Nulo | PK  | FK            | Restricción                                      | Descripción                                                                    |
| -------------- | ----------- | ---- | --- | ------------- | ------------------------------------------------ | ------------------------------------------------------------------------------ |
| `id`           | uuid        | No   | ✓   |               |                                                  | Identificador.                                                                 |
| `table_name`   | text        | No   |     |               |                                                  | Tabla afectada.                                                                |
| `record_id`    | uuid        | No   |     |               | Sin FK (puede apuntar a cualquier tabla)         | Id del registro afectado.                                                      |
| `action`       | text        | No   |     |               | `CHECK (action IN ('insert','update','delete'))` | Operación.                                                                     |
| `old_data`     | jsonb       | Sí   |     |               | Nulo en `insert`                                 | Registro antes del cambio.                                                     |
| `new_data`     | jsonb       | Sí   |     |               | Nulo en `delete`                                 | Registro después del cambio.                                                   |
| `performed_by` | uuid        | Sí   |     | `profiles.id` |                                                  | Usuario que hizo el cambio (`auth.uid()`); nulo si fue un proceso del sistema. |
| `performed_at` | timestamptz | No   |     |               | DEFAULT `now()`                                  | Momento del cambio.                                                            |
