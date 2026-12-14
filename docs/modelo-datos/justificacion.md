# Justificación del modelo

Por qué existe cada relación y restricción importante. Las referencias **[Pn]** apuntan a [pendientes.md](pendientes.md); "Regla" cita `docs/reglas_negocio.md.txt` o los ajustes acordados del Sprint 3; "Dueño" cita las respuestas del dueño recibidas el 2026-12-10 (Sprint 4).

## 1. Relaciones

### Autenticación y personal

| Relación                                      | Por qué existe                                                                                                                                                                                                                                                                       |
| --------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `profiles.id` → `auth.users.id` (1:1)         | Supabase Auth guarda las credenciales; `profiles` guarda los datos del negocio sin duplicar el login.                                                                                                                                                                                |
| `profile_roles` → `profiles` y `roles` (N:M)  | Regla: permisos por rol, validados en servidor y base de datos. Dueño (P5): una persona puede tener varios roles (el dueño es administrador y barbero), así que el rol no puede ser una columna de `profiles`. La tabla intermedia permite que RLS pregunte "¿tiene este rol?".      |
| `barbers.profile_id` → `profiles` (0..1:0..1) | Regla: el barbero crea y elimina citas, así que necesita cuenta. Es nulo porque no está confirmado que todos los barberos tengan usuario **[P25]**. El barbero es una entidad aparte del perfil porque tiene datos propios (porcentaje) y aparece en ventas aunque no inicie sesión. |
| Columnas de autoría → `profiles`              | Regla: cada operación queda ligada a quien la realizó, y cada pago registra a su responsable.                                                                                                                                                                                        |

### Clientes y citas

| Relación                                               | Por qué existe                                                                                                                                                                           |
| ------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `appointments.customer_id` → `customers` (obligatoria) | Regla: el equipo envía la confirmación por WhatsApp; sin cliente no hay teléfono al cual enviarla.                                                                                       |
| `appointments.barber_id` → `barbers` (obligatoria)     | Regla: la cita se registra con barbero.                                                                                                                                                  |
| `appointment_services` → `appointments` y `services`   | Lista preliminar. Permite guardar el costo informado (`quoted_price`) aparte del precio del catálogo, y deja abierta la posibilidad de varios servicios por cita sin cambiar el esquema. |

### Caja

| Relación                                                            | Por qué existe                                                                                                                                                                                                                |
| ------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `cash_shifts.daily_closing_id` → `daily_closings` (1:N, al menos 1) | Regla: cada día tiene turnos (2 entre semana, 1 en domingo) y un cierre diario con folio. El día agrupa sus turnos para el corte.                                                                                             |
| `cash_shifts.cashier_id` → `profiles`                               | Regla: un cajero por turno; el turno es comprobante de que trabajó y liga cada operación a él.                                                                                                                                |
| `cash_movements.cash_shift_id` → `cash_shifts` (obligatoria)        | Todo movimiento de efectivo ocurre en un turno, así se sabe quién lo hizo y en qué cuadre entra.                                                                                                                              |
| `shift_handoffs.from_shift_id` y `to_shift_id` → `cash_shifts`      | Dueño (P11): el cuadre es diario con dos turnos; la mañana deja nota de entrega y la tarde verifica su fondo. Dos referencias únicas dicen qué turno entregó y cuál recibió, sin repetir a las cajeras (están en cada turno). |

### Ventas

| Relación                                                      | Por qué existe                                                                                                                                                                                    |
| ------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `sales.cash_shift_id` → `cash_shifts` (obligatoria)           | Regla: los cortes se registran en caja y cada operación queda ligada al cajero.                                                                                                                   |
| `sales.appointment_id` → `appointments` (opcional, única)     | Regla: el corte sin cita es el flujo principal, así que el ticket no exige cita. Cuando la hay, una cita se cobra en un solo ticket.                                                              |
| `sales.customer_id` → `customers` (opcional)                  | Las reglas no piden cliente en el corte sin cita (solo barbero, tipo, precio y cobro) **[P8]**.                                                                                                   |
| `sale_items.sale_id` → `sales`                                | Un ticket puede incluir corte y producto, cobrados juntos.                                                                                                                                        |
| `sale_items.barber_id` → `barbers` (obligatoria en servicios) | Regla: la comisión es por barbero y por corte.                                                                                                                                                    |
| `sale_items.service_id` / `product_id` (exclusivas)           | Una línea es corte **o** producto. Separarlas por tipo permite calcular el sobre de productos sin mezclarlo con el dinero de barberos.                                                            |
| `sale_discounts.sale_item_id` → `sale_items` (1:0..1)         | Dueño (P9): el descuento se registra aparte con monto, motivo y autorización, y no toca el precio que usa la comisión.                                                                            |
| `sale_discounts.authorized_by` → `profiles`                   | Dueño (P9): solo el dueño autoriza descuentos; la referencia deja quién lo autorizó y permite validarlo (rol `admin`) **[P33]**.                                                                  |
| `sale_payments.sale_id` → `sales` (1:N)                       | Las ventas con tarjeta llevan su comprobante; separar el pago de la venta permite registrar la forma de pago y el comprobante sin duplicar el ticket. Admite pago mixto si se confirma **[P10]**. |
| `tips` → `sales` y `barbers`                                  | Regla: propinas 100% del barbero y entran en la liquidación. Son una tabla aparte porque no son venta del negocio ni generan comisión.                                                            |

### Comisiones y liquidación

| Relación                                                                                                    | Por qué existe                                                                                                                                                                                                                                        |
| ----------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `commissions.sale_item_id` → `sale_items` (única por `entry_type`)                                          | Regla: una comisión por corte, y solo cuando el servicio está terminado y cobrado. Ser una fila (y no una columna de la línea) marca el momento en que nace y hace imposible duplicarla. La llave única por tipo permite, además, una sola reversión. |
| `commissions.reverses_commission_id` → `commissions` (autorrelación, única)                                 | Dueño (P18): al anular un ticket la comisión se revierte con una fila nueva y nunca se borra. La referencia liga la reversión con la comisión original, y ser única impide revertirla dos veces.                                                      |
| `commissions.settlement_id`, `tips.settlement_id`, `barber_deductions.settlement_id` → `barber_settlements` | Regla: la liquidación suma cortes y propinas y descuenta préstamos. Ligar cada fila a su liquidación impide pagarla dos veces y deja ver qué incluyó cada pago.                                                                                       |
| `barber_pending_balances.origin_settlement_id` y `applied_settlement_id` → `barber_settlements`             | Regla: los pendientes son saldos a favor que se pagan en la siguiente liquidación. Dos referencias registran dónde nació el saldo y en qué pago se cubrió.                                                                                            |
| `barber_settlements.barber_id` → `barbers`                                                                  | Una liquidación es de un barbero.                                                                                                                                                                                                                     |
| `barber_settlements.cash_movement_id`, `barber_deductions.cash_movement_id` → `cash_movements`              | El dinero sale físicamente de caja en un turno; la referencia conecta el pago con el cuadre **[P22]**.                                                                                                                                                |

### Pago de cajeros

| Relación                                                     | Por qué existe                                                                                                    |
| ------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------- |
| `cashier_payments.cash_shift_id` → `cash_shifts` (1:0..1)    | Dueño (P1): se paga por turno y cada pago se liga a un turno. El turno ya dice quién fue la cajera y qué día fue. |
| `cashier_payments.pay_rate_id` → `cashier_pay_rates`         | Registra qué tarifa ($200 o $300) se aplicó, aunque la tarifa cambie después.                                     |
| `cashier_payments.cash_movement_id` → `cash_movements` (N:1) | El pago semanal de los sábados cubre varios turnos con una sola salida de efectivo.                               |

### Inventario y compras

| Relación                                                              | Por qué existe                                                             |
| --------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| `inventory_movements.product_id` → `products`                         | Regla: las existencias no se modifican directamente, sino por movimientos. |
| `inventory_movements.sale_item_id` → `sale_items`                     | Cada venta de producto explica su salida de inventario.                    |
| `inventory_movements.purchase_item_id` → `purchase_items` (única)     | Cada línea de compra produce exactamente una entrada.                      |
| `purchases` → `suppliers`, `purchase_items` → `purchases`, `products` | Lista preliminar **[P19]**.                                                |
| `purchases.cash_movement_id` → `cash_movements`                       | Si la compra se paga de caja, sale en el cuadre del turno.                 |

### Auditoría

| Relación                               | Por qué existe                                                                                                                                                |
| -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `audit_logs.performed_by` → `profiles` | Regla: historial de operaciones con responsable.                                                                                                              |
| `audit_logs.record_id` **sin FK**      | La bitácora registra cambios de cualquier tabla (relación polimórfica). Una FK exigiría una columna por tabla y bloquearía guardar el registro de un borrado. |

## 2. Restricciones importantes

| Restricción                                                                                                | Por qué                                                                                                                                            |
| ---------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| `customers.phone` `char(10)`, solo dígitos, UNIQUE                                                         | Regla: teléfono obligatorio, guardado con 10 dígitos, y la búsqueda por teléfono evita duplicar clientes. Dueño (P6): el teléfono es único.        |
| Montos `numeric(12,2)` con `CHECK (> 0)` o `(>= 0)`                                                        | Regla: tipos numéricos exactos; no hay montos negativos (la dirección la da el tipo de movimiento).                                                |
| `barbers.commission_rate BETWEEN 0 AND 100`                                                                | Regla: 55% y 100%.                                                                                                                                 |
| `commissions.amount = round(amount)`                                                                       | Regla: la parte del barbero se redondea a pesos enteros por corte.                                                                                 |
| `commissions`: `earned` ⇒ `amount >= 0`; `reversal` ⇒ `amount <= 0` y `reverses_commission_id` obligatorio | Dueño (P18): la reversión es una fila nueva en negativo; la original no se toca.                                                                   |
| `commissions.base_amount` = `sale_items.unit_price`                                                        | Dueño (P9): la comisión se calcula sobre el precio sin descuento.                                                                                  |
| `sale_discounts`: motivo obligatorio, monto > 0 y ≤ importe de la línea, autorizador con rol `admin`       | Dueño (P9): descuentos con monto, motivo y autorización del dueño.                                                                                 |
| `sale_items.quantity = 1` en servicios                                                                     | Una comisión por corte; dos cortes son dos líneas.                                                                                                 |
| `sale_items` servicio ⇒ `barber_id` obligatorio; producto ⇒ `barber_id` nulo                               | Regla: los cortes generan comisión y los productos no.                                                                                             |
| `sale_payments.terminal_voucher` obligatorio con tarjeta                                                   | Regla: las ventas con tarjeta se registran con su número de comprobante.                                                                           |
| Índice único parcial `cash_shifts (status) WHERE status = 'open'`                                          | Regla: solo un cajero activo a la vez.                                                                                                             |
| UNIQUE `cash_shifts (daily_closing_id, shift_type)`                                                        | Regla: máximo dos turnos (mañana y tarde) entre semana y uno en domingo.                                                                           |
| `daily_closings`: responsable obligatorio si `counted_cash ≠ expected_cash_snapshot`                       | Regla: la diferencia debe ser $0; si no, se registran el importe y el responsable. Dueño (P11): el cuadre es diario.                               |
| `shift_handoffs`: nota obligatoria; explicación si lo verificado ≠ lo entregado                            | Dueño (P11): la mañana entrega con nota y la tarde verifica su fondo inicial.                                                                      |
| `daily_closings.business_date` y `folio` UNIQUE                                                            | Regla: cada cierre diario tiene un folio **[P4]**.                                                                                                 |
| `appointments`: `cancelled` ⇔ `cancelled_at` y `cancelled_by`                                              | Propuesta de cancelación lógica con quién y cuándo **[P3]**.                                                                                       |
| `appointments`: `cancelled` ⇔ `cancellation_reason_id`; nota obligatoria con el motivo `otro` (trigger)    | Decisión del 2026-12-13: toda cancelación tiene un motivo de una lista que se puede contar; el texto libre queda solo para lo que no está en ella. |
| `sales`: `paid` ⇒ `paid_at`                                                                                | La comisión nace al cobrar; `paid_at` es ese momento.                                                                                              |
| `sales`: `voided` ⇔ `voided_at`, `voided_by` y `void_reason` no vacío                                      | Dueño (P18): un ticket cobrado puede anularse, siempre con fecha, responsable y motivo.                                                            |
| `barber_settlements` sin traslape de periodos (`EXCLUDE`)                                                  | Que ningún día se liquide dos veces al mismo barbero.                                                                                              |
| UNIQUE `cashier_payments (cash_shift_id)`                                                                  | Dueño (P1): pago por turno; no pagar dos veces el mismo turno.                                                                                     |
| UNIQUE `profile_roles (profile_id, role_id)`                                                               | No asignar el mismo rol dos veces a una persona.                                                                                                   |
| `inventory_movements.quantity <> 0` con signo según tipo                                                   | Una compra solo suma y una venta solo resta.                                                                                                       |
| `ON DELETE RESTRICT` en todas las FK                                                                       | Nada operativo se borra físicamente; un borrado accidental de catálogo no puede dejar historia huérfana.                                           |

## 3. Decisiones de normalización

| Decisión                                                                                                                                      | Motivo                                                                                                                                                                                                                      |
| --------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Ticket único** (`sales` + `sale_items`) para cortes y productos, en lugar de tablas separadas                                               | Un cliente paga corte, producto y propina en un solo cobro y con una sola forma de pago. Con tablas separadas habría que partir el pago. Los sobres se separan por `item_type`, así que productos y barberos no se mezclan. |
| `commission_payments` → **`barber_settlements`**                                                                                              | El pago semanal incluye propinas, saldos pendientes y descuentos, no solo comisiones.                                                                                                                                       |
| **Se quita `cash_registers`**                                                                                                                 | Las reglas describen una sola caja con un cajero activo a la vez. Una tabla con una sola fila no aporta; se agrega si hay más de una caja **[P23]**.                                                                        |
| Se agregan `daily_closings`, `sale_payments`, `tips`, `barber_deductions`, `barber_pending_balances`, `cashier_pay_rates`, `cashier_payments` | Cada una representa un hecho de las reglas que no cabía en la lista preliminar: folio del día, comprobante de tarjeta, propinas, préstamos y recargas, pendientes a favor, tarifas y pagos de cajeros.                      |
| `commissions` **no** guarda `barber_id`                                                                                                       | Ya está en `sale_items.barber_id`, que no cambia después de cobrar. Duplicarlo permitiría inconsistencias.                                                                                                                  |
| `cash_movements` **no** guarda `direction`                                                                                                    | Se deduce del `movement_type` (solo `income` es entrada).                                                                                                                                                                   |
| Sobres y cuadre como columnas de `daily_closings`                                                                                             | Las reglas fijan exactamente tres sobres (caja, barberos, productos) y el dueño confirmó que el cuadre es diario (P11). El turno solo guarda su fondo inicial; la entrega entre turnos va en `shift_handoffs`.              |
| Roles en tabla intermedia `profile_roles` (N:M)                                                                                               | Dueño (P5): una persona puede tener varios roles. El rol `barber` da permisos de acceso; el registro en `barbers` guarda los datos para comisión (porcentaje). Son cosas distintas y conviven.                              |
| `inventory_movements.product_id` aunque exista `sale_item_id`                                                                                 | Los ajustes no tienen línea de venta ni de compra, y la existencia se suma por producto sin uniones. La coherencia con la línea se valida en la transacción.                                                                |
| Estados con `text` + `CHECK` en lugar de `enum`                                                                                               | Cambiar valores (por ejemplo, agregar "no se presentó" **[P17]**) es una migración simple.                                                                                                                                  |
| Anulación como valor `voided` de `sales.status` (no una segunda columna de estado)                                                            | Dueño (P18) pidió un estado activo/anulado. Un ticket `paid` es el ticket activo; `voided` es el anulado. Una sola columna evita combinaciones imposibles (por ejemplo, "abierto y anulado").                               |
| Descuento en tabla aparte (`sale_discounts`) y no columna de `sale_items`                                                                     | Dueño (P9): el descuento lleva monto, motivo y autorizador. En la línea quedaría el precio mezclado con la autorización; aparte, la línea conserva el precio completo que usa la comisión.                                  |
| `cashier_payments` sin `cashier_id` ni `work_date`                                                                                            | Se obtienen del turno (`cash_shift_id`); repetirlos permitiría pagar a una cajera un turno que no fue suyo.                                                                                                                 |

## 4. Datos históricos y valores calculados

**Regla general:** no se guarda nada que se pueda recalcular, **salvo** cuando el valor debe quedar congelado tal como se usó en una operación pasada (regla: los importes y porcentajes usados se conservan).

### Valores que se guardan aunque provengan de otro dato (justificados)

| Columna                                                | De dónde viene                             | Por qué se guarda                                                                                                                                                              |
| ------------------------------------------------------ | ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `sale_items.unit_price`                                | `services.price` / `products.sale_price`   | El precio del catálogo puede cambiar; la venta debe conservar lo que se cobró.                                                                                                 |
| `appointment_services.quoted_price`                    | `services.price`                           | Es el costo que se le dijo al cliente por WhatsApp.                                                                                                                            |
| `commissions.base_amount`, `commission_rate`, `amount` | Línea de venta y `barbers.commission_rate` | Regla explícita: cada corte guarda el porcentaje y el importe usados, para que los cambios futuros no alteren el histórico. La reversión copia los mismos valores en negativo. |
| `cashier_payments.amount`                              | `cashier_pay_rates.amount`                 | La tarifa puede cambiar; el pago debe conservar lo que se pagó.                                                                                                                |
| `purchase_items.unit_cost`                             | Nota del proveedor                         | Es un dato de origen (lo que se pagó), no un cálculo.                                                                                                                          |
| `daily_closings.expected_cash_snapshot`                | Suma de cobros y movimientos del día       | Es el registro del cuadre al cerrar. Si después se corrige una operación, el cuadre firmado ese día no debe cambiar.                                                           |
| `barber_settlements.paid_amount`                       | Suma de las filas ligadas                  | Es el dinero que realmente se entregó (dato de origen). Puede ser menor al total, y la diferencia queda como saldo pendiente.                                                  |

### Valores que no se guardan (se calculan)

| Valor                                               | Cálculo                                                                                               |
| --------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| Importe de línea                                    | `unit_price × quantity − sale_discounts.amount` (0 si no hay descuento)                               |
| Total del ticket                                    | Σ importes de línea                                                                                   |
| Comisión neta de un corte                           | Σ `commissions.amount` de la línea (`earned` + `reversal`)                                            |
| Diferencia de cuadre                                | `counted_cash − expected_cash_snapshot`                                                               |
| Total de una liquidación                            | Σ comisiones (con reversiones) + Σ propinas + Σ pendientes aplicados − Σ préstamos y recargas ligados |
| Existencia de producto                              | Σ `inventory_movements.quantity`                                                                      |
| Efectivo esperado de un turno abierto               | Fórmula en [modelo-logico.md](modelo-logico.md)                                                       |
| Estado "liquidado" de comisión, propina o descuento | `settlement_id IS NOT NULL`                                                                           |
| Estado "pagado" de un turno de cajero               | `paid_at IS NOT NULL`                                                                                 |

### Cómo se conserva el historial en caja, comisiones y liquidación

- **Caja:** turnos y días cerrados no se reabren; todo efectivo es una fila (`sale_payments`, `tips`, `cash_movements`) ligada a un turno; la entrega entre turnos queda en `shift_handoffs`, y el cuadre del día queda congelado en `daily_closings.expected_cash_snapshot` y `counted_cash`.
- **Comisiones:** nacen una vez, al cobrar, con base (precio sin descuento), porcentaje e importe congelados; cambiar el porcentaje del barbero o el precio del corte no las toca. Si el ticket se anula, se agrega una reversión en negativo; la comisión original no se borra ni se edita.
- **Liquidación:** cada comisión, propina, descuento y saldo pendiente apunta a la liquidación que lo pagó; después de pagada, esas filas se bloquean (RLS/trigger en el Sprint 4) y la liquidación conserva periodo, importe, fecha y responsable.
- **Auditoría:** `audit_logs` guarda el antes y el después de cada cambio.
