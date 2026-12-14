# Diagrama entidad-relación

Modelo de datos de Chacho Barber Cloud. Diseñado en el Sprint 3 y actualizado en el Sprint 4 (2026-12-10) con las respuestas del dueño a P1, P5, P6, P9, P11, P13 y P18, y con las tablas de la migración `0017` (`service_sections` y `cancellation_reasons`).

- Detalle de columnas y restricciones: [diccionario-datos.md](diccionario-datos.md)
- Agrupación por módulo y transacciones: [modelo-logico.md](modelo-logico.md)
- Por qué existe cada relación: [justificacion.md](justificacion.md)
- Preguntas abiertas: [pendientes.md](pendientes.md)

## Cómo leer el diagrama

- Se muestran la llave primaria (`PK`), las llaves foráneas (`FK`), las llaves únicas (`UK`) y los atributos clave. La lista completa de columnas está en el diccionario.
- En el diagrama, `numeric` es siempre `numeric(12,2)` para montos y `numeric(5,2)` para porcentajes.
- Cardinalidad (notación de pata de gallo): `||` exactamente uno · `|o` cero o uno · `|{` uno o muchos · `o{` cero o muchos.
- **Columnas de autoría** (`created_by`, `updated_by`, `cancelled_by`, `voided_by`, `closed_by`, `paid_by`, `difference_responsible_id`) apuntan a `profiles`. Para que el diagrama se pueda leer, solo se dibujan las relaciones con `profiles` que tienen significado de negocio (cajero del turno, cuenta del barbero, roles, autorización de descuentos, auditoría). Todas están en el diccionario.

```mermaid
erDiagram
    %% ===== Autenticación y personal =====
    roles {
        uuid id PK
        text code UK
        text name
    }
    profiles {
        uuid id PK, FK "auth.users.id"
        text full_name
        bool is_active
    }
    profile_roles {
        uuid id PK
        uuid profile_id FK
        uuid role_id FK
    }

    %% ===== Clientes =====
    customers {
        uuid id PK
        text full_name
        char phone UK "10 dígitos"
        text notes
    }

    %% ===== Barberos y servicios =====
    barbers {
        uuid id PK
        uuid profile_id FK, UK
        text display_name
        numeric commission_rate "55 o 100"
        bool is_active
    }
    service_sections {
        uuid id PK
        text name UK
        int sort_order
        bool is_active
    }
    services {
        uuid id PK
        uuid section_id FK
        text name UK
        numeric price
        int duration_minutes
        bool is_active
    }

    %% ===== Citas =====
    cancellation_reasons {
        uuid id PK
        text code UK "otro exige nota"
        text name UK
        int sort_order
        bool is_active
    }
    appointments {
        uuid id PK
        uuid customer_id FK
        uuid barber_id FK
        timestamptz scheduled_at "inicio reservado"
        timestamptz ends_at "fin reservado"
        timestamptz started_at "inicio real"
        timestamptz finished_at "fin real"
        bool is_walk_in
        bool is_outside_hours "calculada"
        text status "scheduled, in_progress, completed, paid, cancelled"
        timestamptz cancelled_at
        uuid cancelled_by FK
        uuid cancellation_reason_id FK
        text cancellation_note
    }
    appointment_services {
        uuid id PK
        uuid appointment_id FK
        uuid service_id FK
        numeric quoted_price "copia histórica"
    }

    %% ===== Caja =====
    daily_closings {
        uuid id PK
        date business_date UK
        text folio UK
        text status "open, closed"
        numeric expected_cash_snapshot
        numeric counted_cash
        numeric envelope_register_amount
        numeric envelope_barbers_amount
        numeric envelope_products_amount
    }
    cash_shifts {
        uuid id PK
        uuid daily_closing_id FK
        uuid cashier_id FK
        text shift_type "morning, afternoon, sunday"
        text status "open, closed"
        numeric opening_float
    }
    shift_handoffs {
        uuid id PK
        uuid from_shift_id FK, UK "turno mañana"
        uuid to_shift_id FK, UK "turno tarde"
        numeric delivered_amount
        text handoff_note
        numeric verified_amount
    }
    cash_movements {
        uuid id PK
        uuid cash_shift_id FK
        text movement_type
        numeric amount
        text description
    }

    %% ===== Ventas =====
    sales {
        uuid id PK
        uuid cash_shift_id FK
        uuid customer_id FK
        uuid appointment_id FK, UK
        text status "open, paid, cancelled, voided"
        timestamptz paid_at
        timestamptz voided_at
        uuid voided_by FK
        text void_reason
    }
    sale_items {
        uuid id PK
        uuid sale_id FK
        text item_type "service, product"
        uuid service_id FK
        uuid product_id FK
        uuid barber_id FK
        int quantity
        numeric unit_price "copia histórica"
    }
    sale_discounts {
        uuid id PK
        uuid sale_item_id FK, UK
        numeric amount
        text reason
        uuid authorized_by FK "solo el dueño"
    }
    sale_payments {
        uuid id PK
        uuid sale_id FK
        text method "cash, card"
        numeric amount
        text terminal_voucher
    }
    tips {
        uuid id PK
        uuid sale_id FK
        uuid barber_id FK
        uuid settlement_id FK
        text method "cash, card"
        numeric amount
    }

    %% ===== Comisiones y liquidación =====
    commissions {
        uuid id PK
        uuid sale_item_id FK
        uuid reverses_commission_id FK, UK
        uuid settlement_id FK
        text entry_type "earned, reversal"
        numeric base_amount "precio sin descuento"
        numeric commission_rate "copia histórica"
        numeric amount "pesos enteros, con signo"
        timestamptz earned_at
    }
    barber_settlements {
        uuid id PK
        uuid barber_id FK
        uuid cash_movement_id FK, UK
        date period_start
        date period_end
        numeric paid_amount
        timestamptz paid_at
    }
    barber_deductions {
        uuid id PK
        uuid barber_id FK
        uuid settlement_id FK
        uuid cash_movement_id FK, UK
        text deduction_type "loan, recharge"
        numeric amount
    }
    barber_pending_balances {
        uuid id PK
        uuid barber_id FK
        uuid origin_settlement_id FK
        uuid applied_settlement_id FK
        numeric amount
    }

    %% ===== Pago de cajeros =====
    cashier_pay_rates {
        uuid id PK
        text day_type "monday_saturday, sunday"
        numeric amount "por turno"
        date effective_from
    }
    cashier_payments {
        uuid id PK
        uuid cash_shift_id FK, UK
        uuid pay_rate_id FK
        uuid cash_movement_id FK
        numeric amount "copia histórica"
        timestamptz paid_at
    }

    %% ===== Inventario y compras =====
    products {
        uuid id PK
        text name UK
        numeric sale_price
        bool is_active
    }
    inventory_movements {
        uuid id PK
        uuid product_id FK
        uuid sale_item_id FK
        uuid purchase_item_id FK, UK
        text movement_type "purchase, sale, adjustment"
        int quantity "con signo"
    }
    suppliers {
        uuid id PK
        text name
        char phone
    }
    purchases {
        uuid id PK
        uuid supplier_id FK
        uuid cash_movement_id FK, UK
        timestamptz purchased_at
        text invoice_number
    }
    purchase_items {
        uuid id PK
        uuid purchase_id FK
        uuid product_id FK
        int quantity
        numeric unit_cost "copia histórica"
    }

    %% ===== Auditoría =====
    audit_logs {
        uuid id PK
        text table_name
        uuid record_id
        text action "insert, update, delete"
        jsonb old_data
        jsonb new_data
        uuid performed_by FK
        timestamptz performed_at
    }

    %% ===== Relaciones =====
    roles ||--o{ profile_roles : "se asigna"
    profiles ||--|{ profile_roles : "tiene"
    profiles |o--o| barbers : "cuenta de usuario"
    profiles ||--o{ cash_shifts : "opera como cajero"
    profiles ||--o{ sale_discounts : "autoriza"
    profiles |o--o{ audit_logs : "realiza"

    customers |o--o{ appointments : "agenda"
    barbers ||--o{ appointments : "atiende"
    cancellation_reasons |o--o{ appointments : "motivo de cancelación"
    service_sections ||--o{ services : "agrupa"
    appointments ||--|{ appointment_services : "incluye"
    services ||--o{ appointment_services : "se agenda como"

    daily_closings ||--|{ cash_shifts : "agrupa"
    cash_shifts ||--o{ sales : "registra"
    cash_shifts ||--o{ cash_movements : "registra"
    cash_shifts ||--o| shift_handoffs : "entrega"
    cash_shifts |o--o| shift_handoffs : "recibe"
    cash_shifts ||--o| cashier_payments : "se paga"

    customers |o--o{ sales : "compra"
    appointments |o--o| sales : "se cobra en"
    sales ||--|{ sale_items : "contiene"
    sale_items ||--o| sale_discounts : "tiene descuento"
    sales ||--o{ sale_payments : "se paga con"
    sales ||--o{ tips : "incluye"
    services |o--o{ sale_items : "se vende como"
    products |o--o{ sale_items : "se vende como"
    barbers |o--o{ sale_items : "realiza"
    barbers ||--o{ tips : "recibe"

    sale_items ||--o{ commissions : "genera y revierte"
    commissions |o--o| commissions : "revierte"
    barbers ||--o{ barber_settlements : "recibe"
    barber_settlements |o--o{ commissions : "liquida"
    barber_settlements |o--o{ tips : "liquida"
    barbers ||--o{ barber_deductions : "debe"
    barber_settlements |o--o{ barber_deductions : "descuenta"
    barbers ||--o{ barber_pending_balances : "tiene a favor"
    barber_settlements |o--o{ barber_pending_balances : "origina"
    barber_settlements |o--o{ barber_pending_balances : "aplica"

    cash_movements |o--o| barber_deductions : "entrega préstamo"
    cash_movements |o--o| barber_settlements : "paga liquidación"
    cash_movements |o--o{ cashier_payments : "paga"
    cash_movements |o--o| purchases : "paga compra"
    cashier_pay_rates ||--o{ cashier_payments : "tarifa aplicada"

    products ||--o{ inventory_movements : "mueve existencia"
    sale_items |o--o{ inventory_movements : "descuenta"
    purchase_items |o--o| inventory_movements : "ingresa"
    suppliers |o--o{ purchases : "surte"
    purchases ||--|{ purchase_items : "contiene"
    products ||--o{ purchase_items : "se compra como"
```

## Entidades (31)

| Módulo                   | Entidades                                                                           |
| ------------------------ | ----------------------------------------------------------------------------------- |
| Autenticación y personal | `roles`, `profiles`, `profile_roles`                                                |
| Clientes                 | `customers`                                                                         |
| Barberos y servicios     | `barbers`, `service_sections`, `services`                                           |
| Citas                    | `appointments`, `appointment_services`, `cancellation_reasons`                      |
| Caja                     | `daily_closings`, `cash_shifts`, `shift_handoffs`, `cash_movements`                 |
| Ventas                   | `sales`, `sale_items`, `sale_discounts`, `sale_payments`, `tips`                    |
| Comisiones y liquidación | `commissions`, `barber_settlements`, `barber_deductions`, `barber_pending_balances` |
| Pago de cajeros          | `cashier_pay_rates`, `cashier_payments`                                             |
| Inventario y compras     | `products`, `inventory_movements`, `suppliers`, `purchases`, `purchase_items`       |
| Auditoría                | `audit_logs`                                                                        |

## Relaciones dibujadas (49)

Se cuentan las líneas de relación del diagrama (incluye la autorrelación `commissions` → `commissions` y las dos relaciones entre `cash_shifts` y `shift_handoffs`). Las columnas de autoría que no se dibujan están en el diccionario.

## Cambios del Sprint 4 (respuestas del dueño)

| Pregunta | Cambio en el modelo                                                                                                                                          |
| -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| P1       | `cashier_payments` se liga a un turno (`cash_shift_id` UNIQUE) en lugar de a un día; se quitan `cashier_id` y `work_date` (se obtienen del turno).           |
| P5       | Nueva tabla `profile_roles` (N:M entre `profiles` y `roles`); se quita `profiles.role_id`.                                                                   |
| P6       | Se confirma UNIQUE en `customers.phone`.                                                                                                                     |
| P9       | Nueva tabla `sale_discounts`; se quita `sale_items.discount_amount`. La comisión usa el precio sin descuento.                                                |
| P11      | Cuadre diario: `expected_cash_snapshot`, `counted_cash` y responsable de diferencia pasan de `cash_shifts` a `daily_closings`. Nueva tabla `shift_handoffs`. |
| P13      | Sin cambio de tablas: las recargas son préstamos con `deduction_type = 'recharge'` en `barber_deductions`.                                                   |
| P18      | `sales.status` agrega `voided` con `voided_at`, `voided_by` y `void_reason`. `commissions` agrega `entry_type` y `reverses_commission_id`.                   |
