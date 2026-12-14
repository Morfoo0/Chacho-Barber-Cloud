# Modelo lógico

Entidades agrupadas por módulo, qué operaciones las modifican y cuáles operaciones deben ejecutarse en una sola transacción (funciones PostgreSQL llamadas por RPC, según el stack definido en las reglas de negocio).

Referencias: [diagrama-er.md](diagrama-er.md) · [diccionario-datos.md](diccionario-datos.md) · [justificacion.md](justificacion.md) · [pendientes.md](pendientes.md)

## Principios del modelo

1. **El historial no se recalcula.** Precios, porcentajes, comisiones, tarifas y costos se copian en el registro de la operación al momento en que ocurre. Cambiar un catálogo solo afecta operaciones futuras.
2. **Existencias y efectivo cambian solo por movimientos.** No hay columnas de saldo que se editen; los saldos se calculan sumando movimientos.
3. **Nada operativo se borra.** Citas y tickets se cancelan o anulan con estado, fecha y responsable; los catálogos se desactivan. Las correcciones de dinero (como revertir una comisión) son filas nuevas, nunca ediciones.
4. **Cada operación tiene responsable.** Toda fila operativa guarda quién la hizo (`created_by`, `paid_by`, etc.) y las de caja están ligadas al turno (`cash_shift_id`) y, por lo tanto, al cajero.
5. **Las reglas se validan en la base de datos**, no solo en la interfaz: `CHECK`, llaves únicas, RLS y funciones transaccionales.

---

## Módulos

### 1. Autenticación

| Entidad                 | Rol en el módulo                                         |
| ----------------------- | -------------------------------------------------------- |
| `auth.users` (Supabase) | Credenciales. No se modela; la administra Supabase Auth. |
| `profiles`              | Datos de la persona del equipo.                          |
| `roles`                 | Catálogo de roles para RLS.                              |
| `profile_roles`         | Roles de cada persona; una persona puede tener varios.   |

Operaciones: alta de usuario (crear en Auth + `profiles` + al menos un rol en `profile_roles`), asignar o quitar roles, desactivación. Ejemplo: el dueño tiene `admin` y `barber`, y además un registro en `barbers` con 100% de comisión.

### 2. Clientes

| Entidad     | Rol en el módulo                                       |
| ----------- | ------------------------------------------------------ |
| `customers` | Nombre y teléfono obligatorios; búsqueda por teléfono. |

Operaciones: buscar por teléfono, registrar, editar. No hay migración desde Fresha: los clientes se registran conforme llegan.

### 3. Barberos

| Entidad   | Rol en el módulo                                                   |
| --------- | ------------------------------------------------------------------ |
| `barbers` | Barbero, su cuenta de usuario y su porcentaje de comisión vigente. |

Operaciones: alta, cambio de porcentaje (solo afecta cortes futuros), desactivación. Fuera de alcance: asistencia y orden de prioridad entre barberos.

### 4. Servicios

| Entidad            | Rol en el módulo                                      |
| ------------------ | ----------------------------------------------------- |
| `services`         | Servicios con sección, precio único y duración.       |
| `service_sections` | Secciones del catálogo (p. ej. Cortes), con su orden. |

Operaciones: alta, cambio de precio (solo afecta ventas futuras), cambio de sección, desactivación. Las hacen el administrador y el encargado en `/catalogo` (migración `0017`). Una sección con servicios activos no se desactiva, y un servicio activo no queda en una sección inactiva. Spa fuera de alcance.

### 5. Citas

| Entidad                | Rol en el módulo                                                                                                |
| ---------------------- | --------------------------------------------------------------------------------------------------------------- |
| `appointments`         | Cita registrada a partir de WhatsApp, o walk-in (cliente sin cita). Guarda el horario reservado y la hora real. |
| `appointment_services` | Servicio(s) y costo informado.                                                                                  |
| `cancellation_reasons` | Motivos para cancelar una cita. El motivo `otro` exige una nota. Siempre queda al menos uno activo.             |

Operaciones: crear, registrar walk-in, modificar o reasignar, iniciar, terminar, cancelar (lógico, con un motivo de la lista), administrar los motivos de cancelación (administrador y encargado), generar el texto de confirmación de WhatsApp (solo lectura: barbero, fecha y hora, servicio y costo; no se guarda ni se envía), cobrar la cita (pasa al módulo de ventas).

### 6. Caja

| Entidad          | Rol en el módulo                                                   |
| ---------------- | ------------------------------------------------------------------ |
| `daily_closings` | Día de operación, folio, cuadre diario y sobres.                   |
| `cash_shifts`    | Turno (mañana y tarde; domingo uno solo), cajera y fondo inicial.  |
| `shift_handoffs` | Nota de entrega de la mañana y verificación del fondo de la tarde. |
| `cash_movements` | Entradas y salidas de efectivo que no son cobros.                  |

**El cuadre es diario, con dos turnos** (P11). Entre semana el día se ve así:

1. La cajera de la mañana abre con su fondo inicial y cobra.
2. Al cerrar su turno deja una **nota de entrega** (`shift_handoffs.delivered_amount` y `handoff_note`).
3. La cajera de la tarde cuenta y **verifica** el efectivo recibido (`verified_amount`); ese monto es su `opening_float`. Si no coincide con lo entregado, explica la diferencia.
4. Al cerrar el día se hace el cuadre (efectivo esperado vs. contado) y se reparten los sobres.

Efectivo esperado del día (se calcula; se congela en `daily_closings.expected_cash_snapshot` al cerrar):

```
opening_float del primer turno del día
+ Σ sale_payments (method = 'cash') de tickets pagados del día
+ Σ cash_movements de tipo 'income'
− Σ cash_movements de los demás tipos
```

Las propinas no se suman aparte: ya van dentro de `sale_payments`, porque un ticket se paga con Σ líneas − Σ descuentos + Σ propinas. (Corrección del Sprint 4: la versión anterior sumaba las propinas en efectivo dos veces.)

> Si en la entrega de turno se retira parte del efectivo (y entonces debe restarse del esperado) depende de **[P12]**. Qué pasa con el efectivo de un ticket anulado depende de **[P32]**.

Sobres (corte diario): **productos** = efectivo de líneas `product`; **barberos** y **caja** = según **[P31]** y **[P22]**. El sobre de productos nunca se mezcla con el de barberos: se calcula solo con líneas de tipo `product`.

### 7. Ventas

| Entidad          | Rol en el módulo                                                  |
| ---------------- | ----------------------------------------------------------------- |
| `sales`          | Ticket: corte sin cita, cita cobrada o venta de productos.        |
| `sale_items`     | Líneas: cortes (con barbero) y productos, a precio sin descuento. |
| `sale_discounts` | Descuento de una línea, con motivo y autorización del dueño.      |
| `sale_payments`  | Efectivo y tarjeta (con comprobante).                             |
| `tips`           | Propinas por barbero.                                             |

Flujo principal (corte sin cita): el cajero abre un ticket en su turno → agrega la línea de corte con barbero, tipo de corte y precio → al terminar el servicio, cobra. Al cobrar nacen la comisión y, si hay productos, el movimiento de inventario. Si el dueño autoriza un descuento, se registra en `sale_discounts` y no cambia la comisión.

Un ticket cobrado puede **anularse** (P18): pasa a `voided` con fecha, responsable y motivo, y su comisión se revierte con una fila nueva.

### 8. Comisiones y liquidación

| Entidad                   | Rol en el módulo                                                                                   |
| ------------------------- | -------------------------------------------------------------------------------------------------- |
| `commissions`             | Parte del barbero por corte cobrado, con porcentaje e importe congelados; reversiones en negativo. |
| `barber_deductions`       | Préstamos a descontar; una recarga es un préstamo con concepto "recarga" (P13).                    |
| `barber_pending_balances` | Saldos chicos a favor que pasan a la siguiente semana.                                             |
| `barber_settlements`      | Pago semanal con periodo, importe y responsable.                                                   |

Cálculo de la comisión de un corte (al cobrar):

```
base_amount     = sale_items.unit_price          -- precio SIN descuento (P9)
commission_rate = barbers.commission_rate vigente
amount          = round(base_amount × commission_rate / 100)   -- pesos enteros, mitad hacia arriba según [P26]
```

Ejemplos de la tabla de reglas: grande $170 × 55% = 93.50 → **$94**; mediano $100 × 55% = **$55**; dueño 100% → $170 / $100. Un corte grande con $20 de descuento se cobra en $150, pero la comisión sigue siendo $94.

Reversión por anulación: fila nueva con `entry_type = 'reversal'`, `amount = −amount` de la original y `reverses_commission_id` apuntando a ella. Si la original ya se liquidó, la reversión se descuenta en la siguiente liquidación.

Liquidación semanal de un barbero:

```
  Σ commissions.amount            (sin liquidar, earned_at dentro del periodo; reversiones en negativo)
+ Σ tips.amount                   (sin liquidar, del periodo)
+ Σ barber_pending_balances.amount (sin aplicar)
− Σ barber_deductions.amount       (préstamos y recargas sin descontar)
= total a pagar
```

### 9. Pago de cajeros

| Entidad             | Rol en el módulo                                                              |
| ------------------- | ----------------------------------------------------------------------------- |
| `cashier_pay_rates` | $200 por turno de lunes a sábado, $300 por el turno de domingo, con vigencia. |
| `cashier_payments`  | Un registro por turno trabajado, con importe congelado y fecha de pago.       |

Cada pago se liga a un turno de `cash_shifts` (P1), que es el comprobante de que la cajera trabajó. Una cajera que cubre mañana y tarde cobra dos turnos ($400).

### 10. Inventario y compras

| Entidad                                    | Rol en el módulo                                           |
| ------------------------------------------ | ---------------------------------------------------------- |
| `products`                                 | Catálogo con precio de venta.                              |
| `inventory_movements`                      | Entradas (compras), salidas (ventas) y ajustes, con signo. |
| `suppliers`, `purchases`, `purchase_items` | Compras a proveedores (de la lista preliminar; **[P19]**). |

Existencia = `SUM(quantity)` de `inventory_movements` por producto.

### 11. Reportes

Sin tablas propias. Se construyen con vistas o funciones de solo lectura sobre las tablas anteriores:

| Reporte                                      | Fuente                                            |
| -------------------------------------------- | ------------------------------------------------- |
| Ingresos por día/turno, efectivo vs. tarjeta | `sales`, `sale_payments`, `tips`                  |
| Egresos                                      | `cash_movements`                                  |
| Cortes y comisiones por barbero              | `sale_items`, `commissions`                       |
| Liquidaciones y saldos pendientes            | `barber_settlements` y filas ligadas              |
| Pago de cajeros                              | `cashier_payments`                                |
| Ventas de productos y existencias            | `sale_items` (`product`), `inventory_movements`   |
| Cortes diarios y diferencias de cuadre       | `daily_closings`, `cash_shifts`, `shift_handoffs` |
| Descuentos autorizados y tickets anulados    | `sale_discounts`, `sales` (`voided`)              |
| Historial de operaciones                     | `audit_logs`                                      |

### 12. Auditoría

| Entidad      | Rol en el módulo                                                                                          |
| ------------ | --------------------------------------------------------------------------------------------------------- |
| `audit_logs` | Bitácora de inserciones, cambios y borrados, llenada por triggers en las tablas operativas y de catálogo. |

---

## Operaciones que requieren transacción

Cada operación se implementa como una función PostgreSQL (RPC) que hace todo o nada.

| #   | Operación                                                               | Tablas que modifica                                                                                           | Validaciones dentro de la transacción                                                                                                                                                                                                                                                                                                                              |
| --- | ----------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| T1  | **Abrir turno**                                                         | `daily_closings` (crea el del día si no existe), `cash_shifts`, `shift_handoffs` (turno de la tarde)          | No hay otro turno abierto; el día no está cerrado; el tipo de turno corresponde al día de la semana; no existe ya ese tipo de turno ese día. En la tarde: existe la nota de entrega de la mañana; se guarda la verificación y `opening_float = verified_amount`. ⚠️ **[P12]**                                                                                      |
| T2  | **Cerrar turno**                                                        | `cash_shifts`, `shift_handoffs` (turno de la mañana)                                                          | Turno abierto y del cajero. En la mañana (lunes a sábado): crea la nota de entrega con monto y nota. El cuadre no se hace aquí sino en T10. Qué pasa con un ticket `open` al cambiar de turno: ⚠️ **[P29]**.                                                                                                                                                       |
| T3  | **Cobrar ticket**                                                       | `sales`, `sale_discounts`, `sale_payments`, `tips`, `commissions`, `inventory_movements`, `appointments`      | Turno abierto; descuentos autorizados por el dueño (rol `admin`) y no mayores a la línea; Σ pagos = Σ líneas − Σ descuentos + Σ propinas; comprobante en pagos con tarjeta; crea una comisión `earned` por línea de servicio sobre el precio sin descuento; crea la salida de inventario por línea de producto; marca la cita terminada (`completed`) como `paid`. |
| T4  | **Cancelar ticket no cobrado**                                          | `sales`                                                                                                       | Solo `open`; guarda quién y cuándo.                                                                                                                                                                                                                                                                                                                                |
| T5  | **Anular ticket cobrado**                                               | `sales`, `commissions`                                                                                        | Solo `paid`; motivo obligatorio; guarda `voided_at` y `voided_by`; crea una comisión `reversal` (negativa) por cada comisión `earned` del ticket, sin borrar ni editar la original. Quién puede anular y qué pasa con efectivo, inventario y propinas: ⚠️ **[P32]**.                                                                                               |
| T6  | **Cancelar cita**                                                       | `appointments`                                                                                                | Solo `scheduled` (cajero en turno y administrador, también `in_progress`); motivo obligatorio, activo y de `cancellation_reasons`; nota obligatoria si es `otro` (máximo 120 caracteres). La base guarda `cancelled_by` y `cancelled_at` con la sesión. ⚠️ **[P3]**                                                                                                |
| T7  | **Registrar préstamo o recarga**                                        | `barber_deductions`, `cash_movements` (si sale efectivo)                                                      | Turno abierto si sale de caja; `deduction_type` = `loan` o `recharge`; queda pendiente hasta la liquidación, donde se descuenta. ⚠️ **[P22]**                                                                                                                                                                                                                      |
| T8  | **Liquidación semanal**                                                 | `barber_settlements`, `commissions`, `tips`, `barber_deductions`, `barber_pending_balances`, `cash_movements` | Sin traslape de periodos; liga las filas pendientes del periodo; si se paga menos del total, crea el saldo pendiente con origen en esta liquidación; bloquea las filas para que no entren en dos liquidaciones.                                                                                                                                                    |
| T9  | **Pago a cajero**                                                       | `cashier_payments`, `cash_movements`                                                                          | Un pago por turno cerrado; tarifa vigente según el tipo de turno ($200 lunes a sábado, $300 domingo); no se paga dos veces el mismo turno.                                                                                                                                                                                                                         |
| T10 | **Corte diario**                                                        | `daily_closings`                                                                                              | Todos los turnos del día cerrados y la entrega verificada; calcula y guarda `expected_cash_snapshot`; registra `counted_cash`; exige responsable y explicación si hay diferencia; asigna el folio; registra los sobres. ⚠️ **[P31]**                                                                                                                               |
| T11 | **Recepción de compra**                                                 | `purchases`, `purchase_items`, `inventory_movements`, `cash_movements` (si se paga de caja)                   | Una entrada de inventario por línea. ⚠️ **[P19]**                                                                                                                                                                                                                                                                                                                  |
| T12 | **Ajuste de inventario**                                                | `inventory_movements`                                                                                         | Motivo obligatorio; existencia resultante ≥ 0. ⚠️ **[P28]**                                                                                                                                                                                                                                                                                                        |
| T13 | **Crear cita o walk-in** (`create_appointment`, migración `0015`)       | `appointments`, `appointment_services`                                                                        | Servicios activos; barbero activo; cliente obligatorio salvo en walk-in; sin traslape con otra cita no cancelada del barbero; calcula el fin y copia los precios.                                                                                                                                                                                                  |
| T14 | **Modificar o reasignar cita** (`update_appointment`, migración `0015`) | `appointments`, `appointment_services`                                                                        | Cajero en turno o administrador; no cobrada ni cancelada; sin traslape; la hora reservada solo cambia si sigue `scheduled`.                                                                                                                                                                                                                                        |

---

## Permisos por rol (diseño; se implementa con RLS más adelante)

Solo se incluye lo que dicen las fuentes. "?" = pendiente de definir (**[P30]**). Una persona con varios roles tiene la suma de sus permisos (P5).

| Operación                                              | Barbero        | Cajero en turno        | Encargado                | Administrador       |
| ------------------------------------------------------ | -------------- | ---------------------- | ------------------------ | ------------------- |
| Crear cita                                             | ✅ (para él)   | ✅                     | ❌                       | ✅                  |
| Modificar cita                                         | ❌             | ✅                     | ❌                       | ✅                  |
| Eliminar (cancelar) cita                               | ✅ ⚠️ [P3]     | ✅                     | ❌                       | ✅                  |
| Ver quién canceló una cita                             | Solo si fue él | ✅                     | ✅                       | ✅                  |
| Ver agenda                                             | ✅ (la suya)   | ✅ (todas)             | ✅ (todas, solo lectura) | ✅ (todas)          |
| Buscar clientes                                        | ✅             | ✅ (también sin turno) | ✅                       | ✅                  |
| Registrar clientes                                     | ✅             | ✅ (también sin turno) | ❌                       | ✅                  |
| Editar clientes                                        | ❌             | ✅                     | ❌                       | ✅                  |
| Abrir y cerrar turno, cobrar, movimientos de caja      | ❌             | ✅                     | ?                        | ?                   |
| Autorizar descuentos                                   | ❌             | ❌                     | ❌                       | ✅ (dueño) ⚠️ [P33] |
| Anular ticket cobrado                                  | ?              | ? ⚠️ [P32]             | ?                        | ?                   |
| Corte diario                                           | ❌             | ?                      | ?                        | ?                   |
| Liquidación de barberos y pago de cajeros              | ❌             | ?                      | ?                        | ?                   |
| Secciones, servicios, precios y motivos de cancelación | ❌             | ❌                     | ✅                       | ✅                  |
| Leer los porcentajes de comisión                       | Solo el suyo   | ✅ (pago semanal)      | ❌                       | ✅                  |
| Catálogos (productos, porcentajes, tarifas)            | ❌             | ?                      | ?                        | ?                   |
| Reportes                                               | ?              | ?                      | ?                        | ?                   |

"Cajero en turno" = el usuario es `cash_shifts.cashier_id` de un turno con `status = 'open'`.
