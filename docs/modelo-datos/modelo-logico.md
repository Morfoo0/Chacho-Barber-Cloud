# Modelo lógico

Entidades agrupadas por módulo, qué operaciones las modifican y cuáles operaciones deben ejecutarse en una sola transacción (funciones PostgreSQL llamadas por RPC, según el stack definido en las reglas de negocio).

Referencias: [diagrama-er.md](diagrama-er.md) · [diccionario-datos.md](diccionario-datos.md) · [justificacion.md](justificacion.md) · [pendientes.md](pendientes.md)

## Principios del modelo

1. **El historial no se recalcula.** Precios, porcentajes, comisiones, tarifas y costos se copian en el registro de la operación al momento en que ocurre. Cambiar un catálogo solo afecta operaciones futuras.
2. **Existencias y efectivo cambian solo por movimientos.** No hay columnas de saldo que se editen; los saldos se calculan sumando movimientos.
3. **Nada operativo se borra.** Citas y tickets se cancelan con estado, fecha y responsable; los catálogos se desactivan.
4. **Cada operación tiene responsable.** Toda fila operativa guarda quién la hizo (`created_by`, `paid_by`, etc.) y las de caja están ligadas al turno (`cash_shift_id`) y, por lo tanto, al cajero.
5. **Las reglas se validan en la base de datos**, no solo en la interfaz: `CHECK`, llaves únicas, RLS y funciones transaccionales.

---

## Módulos

### 1. Autenticación

| Entidad                 | Rol en el módulo                                         |
| ----------------------- | -------------------------------------------------------- |
| `auth.users` (Supabase) | Credenciales. No se modela; la administra Supabase Auth. |
| `profiles`              | Datos de la persona del equipo y su rol.                 |
| `roles`                 | Catálogo de roles para RLS.                              |

Operaciones: alta de usuario (crear en Auth + `profiles`), cambio de rol, desactivación.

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

| Entidad    | Rol en el módulo                          |
| ---------- | ----------------------------------------- |
| `services` | Tipos de corte con precio único por tipo. |

Operaciones: alta, cambio de precio (solo afecta ventas futuras), desactivación. Spa fuera de alcance.

### 5. Citas

| Entidad                | Rol en el módulo                      |
| ---------------------- | ------------------------------------- |
| `appointments`         | Cita registrada a partir de WhatsApp. |
| `appointment_services` | Servicio(s) y costo informado.        |

Operaciones: crear, modificar, cancelar (lógico), generar el texto de confirmación de WhatsApp (solo lectura: barbero, fecha y hora, servicio y costo; no se guarda ni se envía), cobrar la cita (pasa al módulo de ventas).

### 6. Caja

| Entidad          | Rol en el módulo                                   |
| ---------------- | -------------------------------------------------- |
| `daily_closings` | Día de operación, folio y sobres del corte diario. |
| `cash_shifts`    | Turno, fondo inicial, entrega, conteo y cuadre.    |
| `cash_movements` | Entradas y salidas de efectivo que no son cobros.  |

Efectivo esperado de un turno (se calcula, no se guarda hasta el cierre):

```
opening_float
+ Σ sale_payments (method = 'cash') de tickets pagados del turno
+ Σ tips (method = 'cash') de tickets pagados del turno
+ Σ cash_movements de tipo 'income'
− Σ cash_movements de los demás tipos
```

> Si la entrega de turno (`handover_amount`) sale del cajón y se resta del esperado depende de la respuesta a **[P12]**.

Sobres (corte diario): **productos** = efectivo de líneas `product`; **barberos** y **caja** = según **[P11]** y **[P22]**. El sobre de productos nunca se mezcla con el de barberos: se calcula solo con líneas de tipo `product`.

### 7. Ventas

| Entidad         | Rol en el módulo                                           |
| --------------- | ---------------------------------------------------------- |
| `sales`         | Ticket: corte sin cita, cita cobrada o venta de productos. |
| `sale_items`    | Líneas: cortes (con barbero) y productos.                  |
| `sale_payments` | Efectivo y tarjeta (con comprobante).                      |
| `tips`          | Propinas por barbero.                                      |

Flujo principal (corte sin cita): el cajero abre un ticket en su turno → agrega la línea de corte con barbero, tipo de corte y precio → al terminar el servicio, cobra. Al cobrar nacen la comisión y, si hay productos, el movimiento de inventario.

### 8. Comisiones y liquidación

| Entidad                   | Rol en el módulo                                                          |
| ------------------------- | ------------------------------------------------------------------------- |
| `commissions`             | Parte del barbero por corte cobrado, con porcentaje e importe congelados. |
| `barber_deductions`       | Préstamos y recargas a descontar.                                         |
| `barber_pending_balances` | Saldos chicos a favor que pasan a la siguiente semana.                    |
| `barber_settlements`      | Pago semanal con periodo, importe y responsable.                          |

Cálculo de la comisión de un corte (al cobrar):

```
base_amount     = precio del corte (unit_price; con o sin descuento según [P9])
commission_rate = barbers.commission_rate vigente
amount          = round(base_amount × commission_rate / 100)   -- pesos enteros, mitad hacia arriba según [P26]
```

Ejemplos de la tabla de reglas: grande $170 × 55% = 93.50 → **$94**; mediano $100 × 55% = **$55**; dueño 100% → $170 / $100.

Liquidación semanal de un barbero:

```
  Σ commissions.amount            (sin liquidar, earned_at dentro del periodo)
+ Σ tips.amount                   (sin liquidar, del periodo)
+ Σ barber_pending_balances.amount (sin aplicar)
− Σ barber_deductions.amount       (sin descontar)
= total a pagar
```

### 9. Pago de cajeros

| Entidad             | Rol en el módulo                                                      |
| ------------------- | --------------------------------------------------------------------- |
| `cashier_pay_rates` | $200 lunes a sábado, $300 domingo, con fecha de vigencia.             |
| `cashier_payments`  | Un registro por día trabajado, con importe congelado y fecha de pago. |

El turno registrado en `cash_shifts` es el comprobante de que el cajero trabajó ese día.

### 10. Inventario y compras

| Entidad                                    | Rol en el módulo                                           |
| ------------------------------------------ | ---------------------------------------------------------- |
| `products`                                 | Catálogo con precio de venta.                              |
| `inventory_movements`                      | Entradas (compras), salidas (ventas) y ajustes, con signo. |
| `suppliers`, `purchases`, `purchase_items` | Compras a proveedores (de la lista preliminar; **[P19]**). |

Existencia = `SUM(quantity)` de `inventory_movements` por producto.

### 11. Reportes

Sin tablas propias. Se construyen con vistas o funciones de solo lectura sobre las tablas anteriores:

| Reporte                                      | Fuente                                          |
| -------------------------------------------- | ----------------------------------------------- |
| Ingresos por día/turno, efectivo vs. tarjeta | `sales`, `sale_payments`, `tips`                |
| Egresos                                      | `cash_movements`                                |
| Cortes y comisiones por barbero              | `sale_items`, `commissions`                     |
| Liquidaciones y saldos pendientes            | `barber_settlements` y filas ligadas            |
| Pago de cajeros                              | `cashier_payments`                              |
| Ventas de productos y existencias            | `sale_items` (`product`), `inventory_movements` |
| Cortes diarios y diferencias de cuadre       | `daily_closings`, `cash_shifts`                 |
| Historial de operaciones                     | `audit_logs`                                    |

### 12. Auditoría

| Entidad      | Rol en el módulo                                                                                          |
| ------------ | --------------------------------------------------------------------------------------------------------- |
| `audit_logs` | Bitácora de inserciones, cambios y borrados, llenada por triggers en las tablas operativas y de catálogo. |

---

## Operaciones que requieren transacción

Cada operación se implementa como una función PostgreSQL (RPC) que hace todo o nada.

| #   | Operación                        | Tablas que modifica                                                                                           | Validaciones dentro de la transacción                                                                                                                                                                                                    |
| --- | -------------------------------- | ------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| T1  | **Abrir turno**                  | `daily_closings` (crea el del día si no existe), `cash_shifts`                                                | No hay otro turno abierto; el día no está cerrado; el tipo de turno corresponde al día de la semana; no existe ya ese tipo de turno ese día.                                                                                             |
| T2  | **Cerrar turno**                 | `cash_shifts`                                                                                                 | Turno abierto y del cajero; calcula y guarda `expected_cash_snapshot`; exige responsable si hay diferencia. Qué pasa con un ticket `open` (corte en proceso) al cambiar de turno: ⚠️ **[P29]**.                                          |
| T3  | **Cobrar ticket**                | `sales`, `sale_payments`, `tips`, `commissions`, `inventory_movements`, `appointments` (si viene de cita)     | Turno abierto; Σ pagos = Σ líneas + Σ propinas; comprobante en pagos con tarjeta; crea una comisión por línea de servicio con el porcentaje vigente; crea la salida de inventario por línea de producto; marca la cita como `completed`. |
| T4  | **Cancelar ticket no cobrado**   | `sales`                                                                                                       | Solo `open`; guarda quién y cuándo.                                                                                                                                                                                                      |
| T5  | **Anular ticket cobrado**        | `sales`, `commissions`, `inventory_movements`, …                                                              | ⚠️ No se diseña hasta resolver **[P18]**.                                                                                                                                                                                                |
| T6  | **Cancelar cita**                | `appointments`                                                                                                | Solo `scheduled`; guarda `cancelled_by` y `cancelled_at`. ⚠️ **[P3]**                                                                                                                                                                    |
| T7  | **Registrar préstamo o recarga** | `barber_deductions`, `cash_movements` (si sale efectivo)                                                      | Turno abierto si sale de caja. ⚠️ **[P13]**                                                                                                                                                                                              |
| T8  | **Liquidación semanal**          | `barber_settlements`, `commissions`, `tips`, `barber_deductions`, `barber_pending_balances`, `cash_movements` | Sin traslape de periodos; liga las filas pendientes del periodo; si se paga menos del total, crea el saldo pendiente con origen en esta liquidación; bloquea las filas para que no entren en dos liquidaciones.                          |
| T9  | **Pago a cajero**                | `cashier_payments`, `cash_movements`                                                                          | Existe turno del cajero en `work_date`; tarifa vigente según el tipo de día; no se paga dos veces el mismo día.                                                                                                                          |
| T10 | **Corte diario**                 | `daily_closings`                                                                                              | Todos los turnos del día cerrados; asigna el folio; registra los sobres.                                                                                                                                                                 |
| T11 | **Recepción de compra**          | `purchases`, `purchase_items`, `inventory_movements`, `cash_movements` (si se paga de caja)                   | Una entrada de inventario por línea. ⚠️ **[P19]**                                                                                                                                                                                        |
| T12 | **Ajuste de inventario**         | `inventory_movements`                                                                                         | Motivo obligatorio; existencia resultante ≥ 0. ⚠️ **[P28]**                                                                                                                                                                              |

---

## Permisos por rol (diseño; se implementa con RLS más adelante)

Solo se incluye lo que dicen las fuentes. "?" = pendiente de definir (**[P5]**).

| Operación                                              | Barbero    | Cajero en turno | Encargado | Administrador |
| ------------------------------------------------------ | ---------- | --------------- | --------- | ------------- |
| Crear cita                                             | ✅         | ?               | ?         | ?             |
| Modificar cita                                         | ❌         | ✅              | ?         | ?             |
| Eliminar (cancelar) cita                               | ✅ ⚠️ [P3] | ?               | ?         | ?             |
| Ver agenda                                             | ?          | ?               | ?         | ?             |
| Registrar y buscar clientes                            | ?          | ?               | ?         | ?             |
| Abrir y cerrar turno, cobrar, movimientos de caja      | ❌         | ✅              | ?         | ?             |
| Corte diario                                           | ❌         | ?               | ?         | ?             |
| Liquidación de barberos y pago de cajeros              | ❌         | ?               | ?         | ?             |
| Catálogos (servicios, productos, porcentajes, tarifas) | ❌         | ?               | ?         | ?             |
| Reportes                                               | ?          | ?               | ?         | ?             |

"Cajero en turno" = el usuario es `cash_shifts.cashier_id` de un turno con `status = 'open'`.
