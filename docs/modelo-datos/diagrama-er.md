# Diagrama entidad-relación

Modelo de datos de Chacho Barber Cloud (Sprint 3, diseño). Las tablas se crean en el Sprint 4.

- Detalle de columnas y restricciones: [diccionario-datos.md](diccionario-datos.md)
- Agrupación por módulo y transacciones: [modelo-logico.md](modelo-logico.md)
- Por qué existe cada relación: [justificacion.md](justificacion.md)
- Preguntas abiertas: [pendientes.md](pendientes.md)

## Cómo leer el diagrama

- Se muestran la llave primaria (`PK`), las llaves foráneas (`FK`), las llaves únicas (`UK`) y los atributos clave. La lista completa de columnas está en el diccionario.
- En el diagrama, `numeric` es siempre `numeric(12,2)` para montos y `numeric(5,2)` para porcentajes.
- Cardinalidad (notación de pata de gallo): `||` exactamente uno · `|o` cero o uno · `|{` uno o muchos · `o{` cero o muchos.
- **Columnas de autoría** (`created_by`, `updated_by`, `cancelled_by`, `closed_by`, `paid_by`, `difference_responsible_id`) apuntan a `profiles`. Para que el diagrama se pueda leer, solo se dibujan las relaciones con `profiles` que tienen significado de negocio (cajero del turno, cajero pagado, cuenta del barbero, rol, auditoría). Todas están en el diccionario.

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
        uuid role_id FK
        bool is_active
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
    services {
        uuid id PK
        text name UK
        numeric price
        bool is_active
    }

    %% ===== Citas =====
    appointments {
        uuid id PK
        uuid customer_id FK
        uuid barber_id FK
        timestamptz scheduled_at
        text status "scheduled, completed, cancelled"
        timestamptz cancelled_at
        uuid cancelled_by FK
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
        numeric handover_amount
        numeric counted_cash
        numeric expected_cash_snapshot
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
        text status "open, paid, cancelled"
        timestamptz paid_at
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
        numeric discount_amount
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
        uuid sale_item_id FK, UK
        uuid settlement_id FK
        numeric base_amount "copia histórica"
        numeric commission_rate "copia histórica"
        numeric amount "pesos enteros"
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
        numeric amount
        date effective_from
    }
    cashier_payments {
        uuid id PK
        uuid cashier_id FK
        uuid pay_rate_id FK
        uuid cash_movement_id FK
        date work_date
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
    roles ||--o{ profiles : "asigna permisos"
    profiles |o--o| barbers : "cuenta de usuario"
    profiles ||--o{ cash_shifts : "opera como cajero"
    profiles ||--o{ cashier_payments : "recibe pago"
    profiles |o--o{ audit_logs : "realiza"

    customers ||--o{ appointments : "agenda"
    barbers ||--o{ appointments : "atiende"
    appointments ||--|{ appointment_services : "incluye"
    services ||--o{ appointment_services : "se agenda como"

    daily_closings ||--|{ cash_shifts : "agrupa"
    cash_shifts ||--o{ sales : "registra"
    cash_shifts ||--o{ cash_movements : "registra"

    customers |o--o{ sales : "compra"
    appointments |o--o| sales : "se cobra en"
    sales ||--|{ sale_items : "contiene"
    sales ||--o{ sale_payments : "se paga con"
    sales ||--o{ tips : "incluye"
    services |o--o{ sale_items : "se vende como"
    products |o--o{ sale_items : "se vende como"
    barbers |o--o{ sale_items : "realiza"
    barbers ||--o{ tips : "recibe"

    sale_items ||--o| commissions : "genera"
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

## Entidades (26)

| Módulo                   | Entidades                                                                           |
| ------------------------ | ----------------------------------------------------------------------------------- |
| Autenticación y personal | `roles`, `profiles`                                                                 |
| Clientes                 | `customers`                                                                         |
| Barberos y servicios     | `barbers`, `services`                                                               |
| Citas                    | `appointments`, `appointment_services`                                              |
| Caja                     | `daily_closings`, `cash_shifts`, `cash_movements`                                   |
| Ventas                   | `sales`, `sale_items`, `sale_payments`, `tips`                                      |
| Comisiones y liquidación | `commissions`, `barber_settlements`, `barber_deductions`, `barber_pending_balances` |
| Pago de cajeros          | `cashier_pay_rates`, `cashier_payments`                                             |
| Inventario y compras     | `products`, `inventory_movements`, `suppliers`, `purchases`, `purchase_items`       |
| Auditoría                | `audit_logs`                                                                        |
