# Diccionario de datos

Diseño del Sprint 3. Las tablas se crean en el Sprint 4. Lo marcado con ⚠️ depende de una respuesta en [pendientes.md](pendientes.md) (el número entre corchetes, p. ej. **[P7]**, es la pregunta).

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
| Autoría        | `created_by`, `updated_by`, `cancelled_by`, `closed_by`, `paid_by` → `profiles.id`.                                                                                        |
| Borrado        | No hay borrado físico en tablas operativas. Los catálogos se desactivan con `is_active`; las citas y los tickets se cancelan con estado. Las FK usan `ON DELETE RESTRICT`. |

Abreviaturas de las tablas: **Nulo** = admite `NULL`; **PK** = llave primaria; **FK** = llave foránea (tabla referida).

---

## Autenticación y personal

### `roles`

Catálogo de roles de acceso. Valores propuestos: `admin`, `manager` (encargado), `cashier`, `barber`. ⚠️ **[P5]**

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
| `role_id`    | uuid        | No   |     | `roles.id`      |                                       | Rol de acceso (uno por persona). ⚠️ **[P5]**                  |
| `is_active`  | boolean     | No   |     |                 | DEFAULT `true`                        | Se desactiva cuando la persona deja de trabajar; no se borra. |
| `updated_at` | timestamptz | No   |     |                 |                                       | Última modificación.                                          |

---

## Clientes

### `customers`

| Columna      | Tipo        | Nulo | PK  | FK            | Restricción                               | Descripción                                                                             |
| ------------ | ----------- | ---- | --- | ------------- | ----------------------------------------- | --------------------------------------------------------------------------------------- |
| `id`         | uuid        | No   | ✓   |               |                                           | Identificador.                                                                          |
| `full_name`  | text        | No   |     |               | `CHECK (length(trim(full_name)) > 0)`     | Nombre (obligatorio por regla).                                                         |
| `phone`      | char(10)    | No   |     |               | Formato de 10 dígitos; UNIQUE ⚠️ **[P6]** | Teléfono normalizado (obligatorio por regla). Clave de búsqueda para evitar duplicados. |
| `notes`      | text        | Sí   |     |               |                                           | Notas libres. Otros datos opcionales se agregan cuando se definan. ⚠️ **[P7]**          |
| `created_by` | uuid        | No   |     | `profiles.id` |                                           | Quién registró al cliente.                                                              |
| `updated_at` | timestamptz | No   |     |               |                                           | Última modificación.                                                                    |

---

## Barberos y servicios

### `barbers`

| Columna           | Tipo         | Nulo | PK  | FK            | Restricción                                 | Descripción                                                                                  |
| ----------------- | ------------ | ---- | --- | ------------- | ------------------------------------------- | -------------------------------------------------------------------------------------------- |
| `id`              | uuid         | No   | ✓   |               |                                             | Identificador.                                                                               |
| `profile_id`      | uuid         | Sí   |     | `profiles.id` | UNIQUE                                      | Cuenta de usuario del barbero (necesaria para que cree y elimine citas). ⚠️ **[P25]**        |
| `display_name`    | text         | No   |     |               | `CHECK (length(trim(display_name)) > 0)`    | Nombre que aparece en citas, tickets y el mensaje de WhatsApp.                               |
| `commission_rate` | numeric(5,2) | No   |     |               | `CHECK (commission_rate BETWEEN 0 AND 100)` | Porcentaje vigente: 55 para los 4 barberos, 100 para el dueño. Solo aplica a cortes futuros. |
| `is_active`       | boolean      | No   |     |               | DEFAULT `true`                              | Barbero activo.                                                                              |
| `updated_at`      | timestamptz  | No   |     |               |                                             | Última modificación.                                                                         |

### `services`

Catálogo de servicios. Por ahora: Corte grande ($170) y Corte mediano ($100). Sin servicios de spa. ⚠️ **[P16]**

| Columna      | Tipo          | Nulo | PK  | FK  | Restricción         | Descripción                                                       |
| ------------ | ------------- | ---- | --- | --- | ------------------- | ----------------------------------------------------------------- |
| `id`         | uuid          | No   | ✓   |     |                     | Identificador.                                                    |
| `name`       | text          | No   |     |     | UNIQUE              | Nombre del servicio.                                              |
| `price`      | numeric(12,2) | No   |     |     | `CHECK (price > 0)` | Precio vigente por tipo de corte (igual para todos los barberos). |
| `is_active`  | boolean       | No   |     |     | DEFAULT `true`      | Servicio disponible.                                              |
| `updated_at` | timestamptz   | No   |     |     |                     | Última modificación.                                              |

---

## Citas

### `appointments`

Cita registrada por el equipo a partir de un mensaje de WhatsApp. El texto de confirmación se genera con los datos de la cita; no se guarda.

| Columna               | Tipo        | Nulo | PK  | FK             | Restricción                                                                      | Descripción                                                     |
| --------------------- | ----------- | ---- | --- | -------------- | -------------------------------------------------------------------------------- | --------------------------------------------------------------- |
| `id`                  | uuid        | No   | ✓   |                |                                                                                  | Identificador.                                                  |
| `customer_id`         | uuid        | No   |     | `customers.id` |                                                                                  | Cliente (su teléfono es necesario para confirmar por WhatsApp). |
| `barber_id`           | uuid        | No   |     | `barbers.id`   |                                                                                  | Barbero asignado.                                               |
| `scheduled_at`        | timestamptz | No   |     |                |                                                                                  | Fecha y hora de la cita. ⚠️ **[P15]** (duración y empalmes)     |
| `status`              | text        | No   |     |                | `CHECK (status IN ('scheduled','completed','cancelled'))`; DEFAULT `'scheduled'` | Estado. ⚠️ **[P17]** (estado "no se presentó")                  |
| `notes`               | text        | Sí   |     |                |                                                                                  | Notas.                                                          |
| `created_by`          | uuid        | No   |     | `profiles.id`  |                                                                                  | Quién registró la cita.                                         |
| `updated_by`          | uuid        | Sí   |     | `profiles.id`  |                                                                                  | Último en modificarla.                                          |
| `updated_at`          | timestamptz | No   |     |                |                                                                                  | Última modificación.                                            |
| `cancelled_at`        | timestamptz | Sí   |     |                | Obligatorio si `status = 'cancelled'`                                            | Cuándo se canceló (cancelación lógica). ⚠️ **[P3]**             |
| `cancelled_by`        | uuid        | Sí   |     | `profiles.id`  | Obligatorio si `status = 'cancelled'`                                            | Quién la canceló. ⚠️ **[P3]**                                   |
| `cancellation_reason` | text        | Sí   |     |                |                                                                                  | Motivo opcional.                                                |

Restricción de tabla: `CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL AND cancelled_by IS NOT NULL))`.

### `appointment_services`

| Columna          | Tipo          | Nulo | PK  | FK                | Restricción                             | Descripción                                                                            |
| ---------------- | ------------- | ---- | --- | ----------------- | --------------------------------------- | -------------------------------------------------------------------------------------- |
| `id`             | uuid          | No   | ✓   |                   |                                         | Identificador.                                                                         |
| `appointment_id` | uuid          | No   |     | `appointments.id` |                                         | Cita.                                                                                  |
| `service_id`     | uuid          | No   |     | `services.id`     | UNIQUE (`appointment_id`, `service_id`) | Servicio agendado.                                                                     |
| `quoted_price`   | numeric(12,2) | No   |     |                   | `CHECK (quoted_price >= 0)`             | Costo informado al cliente al agendar (copia histórica; va en el mensaje de WhatsApp). |

---

## Caja

### `daily_closings`

Día de operación y su corte diario con folio. Se crea al abrir el primer turno del día.

| Columna                    | Tipo          | Nulo | PK  | FK            | Restricción                                             | Descripción                                                                |
| -------------------------- | ------------- | ---- | --- | ------------- | ------------------------------------------------------- | -------------------------------------------------------------------------- |
| `id`                       | uuid          | No   | ✓   |               |                                                         | Identificador.                                                             |
| `business_date`            | date          | No   |     |               | UNIQUE                                                  | Día de negocio. ⚠️ **[P24]** (zona horaria)                                |
| `folio`                    | text          | Sí   |     |               | UNIQUE                                                  | Folio del corte diario; se asigna al cerrar. ⚠️ **[P4]** (formato)         |
| `status`                   | text          | No   |     |               | `CHECK (status IN ('open','closed'))`; DEFAULT `'open'` | Estado del día.                                                            |
| `envelope_register_amount` | numeric(12,2) | Sí   |     |               | `CHECK (>= 0)`                                          | Efectivo en el sobre de caja. ⚠️ **[P11]**                                 |
| `envelope_barbers_amount`  | numeric(12,2) | Sí   |     |               | `CHECK (>= 0)`                                          | Efectivo en el sobre de barberos. ⚠️ **[P11]**                             |
| `envelope_products_amount` | numeric(12,2) | Sí   |     |               | `CHECK (>= 0)`                                          | Efectivo en el sobre de productos (separado del de barberos). ⚠️ **[P11]** |
| `closed_at`                | timestamptz   | Sí   |     |               |                                                         | Momento del cierre.                                                        |
| `closed_by`                | uuid          | Sí   |     | `profiles.id` |                                                         | Quién hizo el cierre.                                                      |
| `notes`                    | text          | Sí   |     |               |                                                         | Observaciones.                                                             |

Restricción de tabla: si `status = 'closed'`, entonces `folio`, `closed_at`, `closed_by` y los tres sobres son obligatorios.

### `cash_shifts`

Turno de caja. Lunes a sábado: `morning` y `afternoon`; domingo: `sunday` (turno único).

| Columna                     | Tipo          | Nulo | PK  | FK                  | Restricción                                                                         | Descripción                                                                                 |
| --------------------------- | ------------- | ---- | --- | ------------------- | ----------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| `id`                        | uuid          | No   | ✓   |                     |                                                                                     | Identificador.                                                                              |
| `daily_closing_id`          | uuid          | No   |     | `daily_closings.id` | UNIQUE (`daily_closing_id`, `shift_type`)                                           | Día al que pertenece.                                                                       |
| `cashier_id`                | uuid          | No   |     | `profiles.id`       |                                                                                     | Cajero del turno. Todas las operaciones del turno quedan ligadas a él.                      |
| `shift_type`                | text          | No   |     |                     | `CHECK (shift_type IN ('morning','afternoon','sunday'))`                            | Tipo de turno. Coherencia con el día de la semana: se valida en la transacción de apertura. |
| `status`                    | text          | No   |     |                     | `CHECK (status IN ('open','closed'))`; índice único parcial `WHERE status = 'open'` | Solo un turno abierto a la vez (un solo cajero activo).                                     |
| `opened_at`                 | timestamptz   | No   |     |                     | DEFAULT `now()`                                                                     | Apertura.                                                                                   |
| `opening_float`             | numeric(12,2) | No   |     |                     | `CHECK (>= 0)`                                                                      | Fondo inicial. ⚠️ **[P12]**                                                                 |
| `closed_at`                 | timestamptz   | Sí   |     |                     |                                                                                     | Cierre.                                                                                     |
| `counted_cash`              | numeric(12,2) | Sí   |     |                     | `CHECK (>= 0)`                                                                      | Efectivo contado al cerrar.                                                                 |
| `expected_cash_snapshot`    | numeric(12,2) | Sí   |     |                     |                                                                                     | Efectivo esperado calculado al cerrar (copia del cuadre).                                   |
| `handover_amount`           | numeric(12,2) | Sí   |     |                     | `CHECK (>= 0)`                                                                      | Entrega de turno. ⚠️ **[P12]**                                                              |
| `difference_responsible_id` | uuid          | Sí   |     | `profiles.id`       | Obligatorio si `counted_cash <> expected_cash_snapshot`                             | Responsable de la diferencia de cuadre.                                                     |
| `difference_notes`          | text          | Sí   |     |                     |                                                                                     | Explicación de la diferencia.                                                               |

Restricciones de tabla: si `status = 'closed'`, `closed_at`, `counted_cash` y `expected_cash_snapshot` son obligatorios. La diferencia (`counted_cash - expected_cash_snapshot`) no se guarda: se calcula de esas dos columnas.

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

| Columna          | Tipo        | Nulo | PK  | FK                | Restricción                                                       | Descripción                                                                                            |
| ---------------- | ----------- | ---- | --- | ----------------- | ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| `id`             | uuid        | No   | ✓   |                   |                                                                   | Identificador.                                                                                         |
| `cash_shift_id`  | uuid        | No   |     | `cash_shifts.id`  |                                                                   | Turno (y cajero) en que se registró.                                                                   |
| `customer_id`    | uuid        | Sí   |     | `customers.id`    |                                                                   | Cliente, si se registró. ⚠️ **[P8]**                                                                   |
| `appointment_id` | uuid        | Sí   |     | `appointments.id` | UNIQUE                                                            | Cita que se cobra, si existe. Nulo en cortes sin cita (flujo principal).                               |
| `status`         | text        | No   |     |                   | `CHECK (status IN ('open','paid','cancelled'))`; DEFAULT `'open'` | `open`: en proceso; `paid`: terminado y cobrado; `cancelled`: descartado antes de cobrar. ⚠️ **[P18]** |
| `paid_at`        | timestamptz | Sí   |     |                   | Obligatorio si `status = 'paid'`                                  | Momento del cobro; ahí nace la comisión.                                                               |
| `cancelled_at`   | timestamptz | Sí   |     |                   | Obligatorio si `status = 'cancelled'`                             | Cancelación.                                                                                           |
| `cancelled_by`   | uuid        | Sí   |     | `profiles.id`     | Obligatorio si `status = 'cancelled'`                             | Quién canceló.                                                                                         |
| `created_by`     | uuid        | No   |     | `profiles.id`     |                                                                   | Cajero que registró el ticket.                                                                         |

### `sale_items`

| Columna           | Tipo          | Nulo | PK  | FK            | Restricción                                                                            | Descripción                                                     |
| ----------------- | ------------- | ---- | --- | ------------- | -------------------------------------------------------------------------------------- | --------------------------------------------------------------- |
| `id`              | uuid          | No   | ✓   |               |                                                                                        | Identificador.                                                  |
| `sale_id`         | uuid          | No   |     | `sales.id`    |                                                                                        | Ticket.                                                         |
| `item_type`       | text          | No   |     |               | `CHECK (item_type IN ('service','product'))`                                           | Corte o producto.                                               |
| `service_id`      | uuid          | Sí   |     | `services.id` | Obligatorio si `service`, nulo si `product`                                            | Servicio.                                                       |
| `product_id`      | uuid          | Sí   |     | `products.id` | Obligatorio si `product`, nulo si `service`                                            | Producto.                                                       |
| `barber_id`       | uuid          | Sí   |     | `barbers.id`  | Obligatorio si `service`, nulo si `product`                                            | Barbero que hizo el corte. Los productos no tienen comisión.    |
| `quantity`        | integer       | No   |     |               | `CHECK (quantity > 0)`; `= 1` si `service`                                             | Cantidad. Un corte por línea para tener una comisión por corte. |
| `unit_price`      | numeric(12,2) | No   |     |               | `CHECK (unit_price >= 0)`                                                              | Precio del catálogo al momento de la venta (copia histórica).   |
| `discount_amount` | numeric(12,2) | No   |     |               | DEFAULT 0; `CHECK (discount_amount >= 0 AND discount_amount <= unit_price * quantity)` | Descuento de la línea. ⚠️ **[P9]**                              |

El importe de la línea (`unit_price * quantity - discount_amount`) se calcula; no se guarda.

### `sale_payments`

| Columna            | Tipo          | Nulo | PK  | FK         | Restricción                           | Descripción                           |
| ------------------ | ------------- | ---- | --- | ---------- | ------------------------------------- | ------------------------------------- |
| `id`               | uuid          | No   | ✓   |            |                                       | Identificador.                        |
| `sale_id`          | uuid          | No   |     | `sales.id` |                                       | Ticket.                               |
| `method`           | text          | No   |     |            | `CHECK (method IN ('cash','card'))`   | Forma de pago. ⚠️ **[P10]**           |
| `amount`           | numeric(12,2) | No   |     |            | `CHECK (amount > 0)`                  | Importe pagado con esta forma.        |
| `terminal_voucher` | text          | Sí   |     |            | Obligatorio si `card`, nulo si `cash` | Número de comprobante de la terminal. |

Al cobrar se valida que la suma de pagos sea igual a la suma de líneas más las propinas del ticket.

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

Una fila por corte cobrado. Se crea en la misma transacción que marca el ticket como `paid`.

| Columna           | Tipo          | Nulo | PK  | FK                      | Restricción                                      | Descripción                                                            |
| ----------------- | ------------- | ---- | --- | ----------------------- | ------------------------------------------------ | ---------------------------------------------------------------------- |
| `id`              | uuid          | No   | ✓   |                         |                                                  | Identificador.                                                         |
| `sale_item_id`    | uuid          | No   |     | `sale_items.id`         | UNIQUE                                           | Línea de servicio que la generó. El barbero es `sale_items.barber_id`. |
| `base_amount`     | numeric(12,2) | No   |     |                         | `CHECK (base_amount >= 0)`                       | Base usada: el precio del corte. ⚠️ **[P9]** (con o sin descuento)     |
| `commission_rate` | numeric(5,2)  | No   |     |                         | `CHECK (commission_rate BETWEEN 0 AND 100)`      | Porcentaje usado (copia de `barbers.commission_rate`).                 |
| `amount`          | numeric(12,2) | No   |     |                         | `CHECK (amount >= 0 AND amount = round(amount))` | Parte del barbero, en pesos enteros. ⚠️ **[P26]** (redondeo)           |
| `earned_at`       | timestamptz   | No   |     |                         |                                                  | Momento en que nació (igual a `sales.paid_at`).                        |
| `settlement_id`   | uuid          | Sí   |     | `barber_settlements.id` |                                                  | Liquidación en que se pagó; nulo = pendiente de pago.                  |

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

Total a pagar = Σ `commissions.amount` + Σ `tips.amount` + Σ `barber_pending_balances.amount` (aplicados) − Σ `barber_deductions.amount`, de las filas con este `settlement_id` (o `applied_settlement_id`). Si `paid_amount` es menor que el total, la diferencia se registra como un nuevo saldo pendiente con `origin_settlement_id` = esta liquidación.

### `barber_deductions`

Préstamos y recargas que se descuentan al barbero. ⚠️ **[P13]**

| Columna            | Tipo          | Nulo | PK  | FK                      | Restricción                                     | Descripción                                        |
| ------------------ | ------------- | ---- | --- | ----------------------- | ----------------------------------------------- | -------------------------------------------------- |
| `id`               | uuid          | No   | ✓   |                         |                                                 | Identificador.                                     |
| `barber_id`        | uuid          | No   |     | `barbers.id`            |                                                 | Barbero.                                           |
| `deduction_type`   | text          | No   |     |                         | `CHECK (deduction_type IN ('loan','recharge'))` | Préstamo o recarga.                                |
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

Tarifas por día trabajado: $200 de lunes a sábado y $300 en domingo. ⚠️ **[P1]**

| Columna          | Tipo          | Nulo | PK  | FK            | Restricción                                                                               | Descripción                                                                               |
| ---------------- | ------------- | ---- | --- | ------------- | ----------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `id`             | uuid          | No   | ✓   |               |                                                                                           | Identificador.                                                                            |
| `day_type`       | text          | No   |     |               | `CHECK (day_type IN ('monday_saturday','sunday'))`; UNIQUE (`day_type`, `effective_from`) | Tipo de día.                                                                              |
| `amount`         | numeric(12,2) | No   |     |               | `CHECK (amount > 0)`                                                                      | Pago por día.                                                                             |
| `effective_from` | date          | No   |     |               |                                                                                           | Desde cuándo aplica. La tarifa vigente es la de mayor `effective_from` ≤ fecha trabajada. |
| `created_by`     | uuid          | No   |     | `profiles.id` |                                                                                           | Quién la registró.                                                                        |

### `cashier_payments`

Un registro por día trabajado por un cajero. Los cajeros no cortan ni generan comisión.

| Columna            | Tipo          | Nulo | PK  | FK                     | Restricción                                    | Descripción                                                                                     |
| ------------------ | ------------- | ---- | --- | ---------------------- | ---------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `id`               | uuid          | No   | ✓   |                        |                                                | Identificador.                                                                                  |
| `cashier_id`       | uuid          | No   |     | `profiles.id`          | UNIQUE (`cashier_id`, `work_date`) ⚠️ **[P1]** | Cajero. Debe tener al menos un turno ese día (el turno es el comprobante).                      |
| `work_date`        | date          | No   |     |                        |                                                | Día trabajado.                                                                                  |
| `pay_rate_id`      | uuid          | No   |     | `cashier_pay_rates.id` |                                                | Tarifa aplicada.                                                                                |
| `amount`           | numeric(12,2) | No   |     |                        | `CHECK (amount > 0)`                           | Importe a pagar (copia de la tarifa).                                                           |
| `paid_at`          | timestamptz   | Sí   |     |                        | Junto con `paid_by`                            | Fecha de pago (sábado para lunes a sábado; el mismo domingo para el domingo). Nulo = pendiente. |
| `paid_by`          | uuid          | Sí   |     | `profiles.id`          | Obligatorio si `paid_at` no es nulo            | Responsable del pago.                                                                           |
| `cash_movement_id` | uuid          | Sí   |     | `cash_movements.id`    |                                                | Salida de efectivo (puede cubrir varios días). ⚠️ **[P22]**                                     |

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
