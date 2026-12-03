# 04 · Modelo relacional AS-IS y TO-BE

Leyenda: **[E]** evidencia en repo (SQL o JS) · **[R]** existe en remoto según el JS pero sin definición local · **[P]** propuesta · **[?]** pendiente de confirmar.
Todos los nombres TO-BE son **propuestas**; no se ha creado nada.

## 1. AS-IS

### 1.1 Diagrama (lo que el repo y el frontend permiten afirmar)

Líneas continuas = FK definida en `002` [E]. Marcadas `R` = relación inferida del JS [R].

```mermaid
erDiagram
    AUTH_USERS ||--o| EMPLEADOS : "id = auth.users.id [E-JS]"
    AUTH_USERS ||--o| USER_ROLES : "FK cascade [E-SQL]"
    EMPLEADOS ||--o{ LEADS : "empleado_id (FK no verificada)"
    EMPLEADOS ||--o{ SELLER_IDENTITIES : "FK restrict"
    LEADS ||--o{ LEAD_EXTERNAL_IDENTITIES : "FK restrict"
    LEADS ||--o{ INTERACTIONS : "FK restrict (empleado_id NOT NULL)"
    LEADS ||--o{ APPOINTMENTS : "FK restrict"
    LEADS ||--o{ TICKETS : "FK restrict"
    LEADS ||--o{ LEAD_CAMPAIGNS : "PK compuesta"
    LEADS ||--o{ LEAD_PRODUCTS : "PK compuesta [stage,next_followup_at R]"
    LEADS ||--o{ CONVERSATIONS : "lead_id nullable"
    LEADS ||--o{ SALES : "R"
    CAMPAIGNS ||--o{ LEAD_CAMPAIGNS : ""
    PRODUCTS ||--o{ LEAD_PRODUCTS : ""
    CAMPAIGNS }o--o{ PRODUCTS : "campaign_products R"
    PRODUCTS ||--o{ SALES : "R"
    CHANNELS ||--o{ CHANNEL_ACCOUNTS : ""
    CHANNEL_ACCOUNTS ||--o{ CONVERSATIONS : ""
    CONVERSATIONS ||--o{ MESSAGES : ""
    MESSAGES ||--o{ MESSAGE_ATTACHMENTS : "storage_path"
    APPOINTMENTS ||--o{ INTERACTIONS : "appointment_id"
    TICKETS ||--o{ INTERACTIONS : "ticket_id"
    INTERACTIONS ||--o| INTERACTIONS : "correction_of"
    LEAD_CLASSIFICATIONS {
        varchar name "texto, sin FK desde leads"
    }
    EXTERNAL_EVENTS {
        text provider
        text idempotency_key "UNIQUE(provider,key)"
    }
    LEADS {
        uuid id
        text name
        text company "texto libre"
        text email "un solo valor"
        text phone "R/E 002"
        text classification "texto, sin FK"
        text source "new|referred"
        uuid empleado_id "unico responsable"
        timestamptz last_interaction_at "E 002"
    }
```

### 1.2 Limitaciones estructurales del AS-IS frente al Excel y la visión multiempresa

| # | Limitación | Consecuencia |
|---|---|---|
| L1 | `leads` mezcla persona, empresa y oportunidad en una sola fila (`name`, `company`, `email`) | No hay "empresa con N contactos y M oportunidades" |
| L2 | Sin `organization_id` / `project_id` en ninguna tabla | No hay aislamiento entre empresas contratantes |
| L3 | Un único `empleado_id` | No distingue SDR / closer / responsable operativo |
| L4 | `lead_products` tiene PK `(lead_id, product_id)` y sin `id` | Una sola oportunidad por producto y lead; no puede tener journey, contratos, stands ni toques propios |
| L5 | `interactions.empleado_id NOT NULL` | No registra toques históricos de actor desconocido ni leads sin asignar (defecto D-1) |
| L6 | `interactions.interaction_type` y `channels.code` con CHECK cerrado | No caben `llamada/reunión/LinkedIn/formulario web` como medio de toque |
| L7 | `leads.classification` es texto con 4 valores (Buzón de voz, Propuesta enviada, Ocupado, Fuera de servicio) | No equivale a temperatura (Congelador…Comal) ni a etapa del journey |
| L8 | `sales` sin contrato ni pagos; docs declaran que **no existe tabla de pagos** | Importes proyectados, pactados, ventas y cobros no se pueden separar hoy |
| L9 | `lead_external_identities` UNIQUE global | Colisiones entre organizaciones |
| L10 | Sin tablas de importación/staging | Importación se hace en el navegador y envía ≤ 500 filas a `crm_import_leads` (idempotencia por `p_batch_id`) |
| L11 | Sin stands/módulos, alertas manuales, historial de etapas | Campos del Excel sin destino |

## 2. TO-BE

### 2.1 Principios

1. **Incremental y no destructivo**: `leads` y `empleados` se conservan; Pabbly sigue escribiendo igual.
2. `leads` se reinterpreta como **"cliente/prospecto legado"** (la fila visible en el listado actual). Se le agregan columnas **nulables** de contexto (`organization_id`, `project_id`, `prospect_company_id`); no se renombra nada.
3. La **oportunidad** pasa a ser entidad propia (`opportunities`, con `id`), sustituyendo a `lead_products` como fuente de verdad. `lead_products` se mantiene como compatibilidad (vista o sincronización) mientras la UI migra.
4. Importes: **cuatro conceptos separados** (valoración/proyección → acuerdo en contrato → venta confirmada → pago recibido).
5. Los campos calculables (temperatura por defecto, alertas automáticas, toques completos, último toque) se **derivan**, no se almacenan.
6. Todo registro importado conserva `source_batch_id`, `source_record_id`, `source_row` y `data_origin`.

### 2.2 Diagrama TO-BE

```mermaid
erDiagram
    ORGANIZATIONS ||--o{ PROJECTS : "[P]"
    ORGANIZATIONS ||--o{ PROSPECT_COMPANIES : "[P] scope"
    ORGANIZATIONS ||--o{ EMPLOYEE_MEMBERSHIPS : "[P]"
    PROJECTS ||--o{ PROJECT_MEMBERS : "[P] rol por proyecto"
    EMPLEADOS ||--o{ PROJECT_MEMBERS : "[E] empleados.id"
    PROSPECT_COMPANIES ||--o{ CONTACTS : "[P]"
    CONTACTS ||--o{ CONTACT_POINTS : "[P] email/telefono"
    PROSPECT_COMPANIES ||--o{ OPPORTUNITIES : "[P]"
    PROJECTS ||--o{ OPPORTUNITIES : "[P]"
    LEADS ||--o| OPPORTUNITIES : "[P] lead_id compat nullable"
    OPPORTUNITIES ||--o{ OPPORTUNITY_CONTACTS : "[P] rol: principal / decisor"
    CONTACTS ||--o{ OPPORTUNITY_CONTACTS : "[P]"
    OPPORTUNITIES ||--o{ OPPORTUNITY_ASSIGNMENTS : "[P] sdr / closer / operativo"
    EMPLEADOS ||--o{ OPPORTUNITY_ASSIGNMENTS : "[E]"
    PROJECTS ||--o{ JOURNEYS : "[P] configurable"
    PRODUCTS ||--o{ JOURNEYS : "[P] opcional"
    JOURNEYS ||--o{ JOURNEY_STAGES : "[P] default_temperature"
    OPPORTUNITIES }o--|| JOURNEY_STAGES : "[P] etapa actual"
    OPPORTUNITIES ||--o{ OPPORTUNITY_STAGE_HISTORY : "[P] append-only"
    OPPORTUNITIES ||--o{ OPPORTUNITY_PRODUCTS : "[P] producto opcional"
    PRODUCTS ||--o{ OPPORTUNITY_PRODUCTS : "[E]"
    OPPORTUNITIES ||--o{ OPPORTUNITY_VALUATIONS : "[P] proyectado / referencia"
    OPPORTUNITIES ||--o{ CONTRACTS : "[P]"
    CONTRACTS ||--o{ CONTRACT_AMOUNTS : "[P] pactado"
    OPPORTUNITIES ||--o{ SALES : "[R] +opportunity_id"
    SALES ||--o{ PAYMENTS : "[P] cobro recibido"
    CONTRACTS ||--o{ PAYMENTS : "[P]"
    OPPORTUNITIES ||--o{ STAND_COMMITMENTS : "[P]"
    OPPORTUNITIES ||--o{ OPPORTUNITY_TOUCHES : "[P] N toques, sin limite"
    OPPORTUNITIES ||--o{ OPPORTUNITY_MILESTONES : "[P] hitos sin toque"
    OPPORTUNITIES ||--o{ OPPORTUNITY_ALERTS : "[P] manuales"
    OPPORTUNITIES ||--o{ INTERACTIONS : "[E] +opportunity_id nullable"
    OPPORTUNITIES ||--o{ APPOINTMENTS : "[E] +opportunity_id nullable"
    OPPORTUNITIES ||--o{ TICKETS : "[E] +opportunity_id nullable"
    ORGANIZATIONS ||--o{ CHANNEL_ACCOUNTS : "[E] +organization_id/project_id"
    CHANNEL_ACCOUNTS ||--o{ CONVERSATIONS : "[E]"
    CONVERSATIONS }o--o| OPPORTUNITIES : "[P] opcional"
    CONVERSATIONS ||--o{ MESSAGES : "[E] +handled_by"
    CONVERSATIONS ||--o{ CONVERSATION_CONTROL : "[P] quien responde: humano/IA"
    ORGANIZATIONS ||--o{ INTEGRATION_CONNECTIONS : "[P]"
    INTEGRATION_CONNECTIONS ||--o{ EXTERNAL_IDENTITIES : "[P] sustituye ampliando lead_external_identities"
    INTEGRATION_CONNECTIONS ||--o{ EXTERNAL_EVENTS : "[E] +connection_id, org"
    ORGANIZATIONS ||--o{ IMPORT_PROFILES : "[P]"
    IMPORT_PROFILES ||--o{ IMPORT_BATCHES : "[P]"
    IMPORT_BATCHES ||--o{ IMPORT_ROWS : "[P] staging restringido"
    IMPORT_ROWS ||--o{ IMPORT_ISSUES : "[P]"
    IMPORT_BATCHES ||--o{ IMPORT_ROW_RESULTS : "[P] reconciliacion"
    ORGANIZATIONS ||--o{ AUDIT_LOG : "[P] append-only"
```

### 2.3 Decisión por entidad solicitada

| Entidad | Decisión | Detalle |
|---|---|---|
| Organizaciones contratantes | **Nueva** `organizations` | Tenant. Todas las filas de negocio la llevan (directa o por herencia). |
| Proyectos / unidades de negocio | **Nueva** `projects` | Ej.: Foro ESG. Pertenece a una organización. |
| Empresas prospecto | **Nueva** `prospect_companies` | `(organization_id, normalized_name)` NO único: la coincidencia es candidata. Campos: nombre, sector, notas. |
| Contactos / tomadores de decisión | **Nueva** `contacts` + `contact_points` + `opportunity_contacts` | N contactos por empresa; rol por oportunidad (principal, decisor). Varios correos/teléfonos en `contact_points`. |
| Identidades externas | **Ampliar** `lead_external_identities` (+`organization_id`, `connection_id`, `contact_id`) | Cambiar la UNIQUE global a `(organization_id, provider, external_id)` requiere migración cuidadosa [?]. |
| Empleados | **Reutilizar** `empleados` | Sin cambios; la pertenencia va en `project_members`. |
| Roles y acceso por proyecto | **Nueva** `project_members` (rol por proyecto) | `user_roles` queda como rol global heredado (admin de plataforma). |
| SDR / closer / responsable operativo | **Nueva** `opportunity_assignments` | Ver §3. |
| Productos y servicios | **Reutilizar y ampliar** `products` (+`organization_id`) y **nueva** `opportunity_products` | Producto **opcional**; reemplaza la PK compuesta de `lead_products`. |
| Oportunidades | **Nueva** `opportunities` | Ver §4. |
| Journeys configurables | **Nuevas** `journeys`, `journey_stages` | El journey del Foro ESG (15 etapas) es un registro más. |
| Historial de etapas | **Nueva** `opportunity_stage_history` (append-only) | Reemplaza la inferencia desde `interactions.classification_change`. |
| Clasificaciones y temperatura | `lead_classifications` **se conserva** (4 valores de llamada); temperatura = **derivada** de `journey_stages.default_temperature` + `opportunities.temperature_override` | Ver 06. |
| Canales y cuentas | **Reutilizar** `channels`, `channel_accounts` (+org/proyecto); ampliar CHECK de `channels.code` [?] | El *medio de un toque* es un catálogo distinto (`touch_media`) para no mezclarlo con canales con cuenta. |
| Conversaciones y mensajes | **Reutilizar** `conversations`, `messages` (+`opportunity_id` nullable, `handled_by` en messages) | |
| Quién responde (humano/IA) | **Nueva** `conversation_control` | Exclusión mutua Vambe/n8n/humano (ver 08). |
| Interacciones humanas/automatizadas | **Reutilizar** `interactions` (`origin` ya distingue `manual/ai_agent/external_integration`) | Requiere relajar `empleado_id NOT NULL` [?] o usar `opportunity_touches` para históricos. |
| Seguimientos | Campos en `opportunities` (`next_action_text`, `next_action_at`) + historial en `interactions` | No tabla aparte. |
| Alertas | **Automática = derivada**; **manual = nueva** `opportunity_alerts` | |
| Citas y tickets | **Reutilizar** `appointments`, `tickets` (+`opportunity_id`) | `appointments.status` no tiene "por agendar" [?]. |
| Contratos | **Nueva** `contracts` | |
| Ventas | **Reutilizar** `sales` [R] (+`opportunity_id`, `contract_id`) | Solo ventas confirmadas/canceladas. |
| Pagos | **Nueva** `payments` | Hoy inexistente (dato del propio repo). |
| Stands y módulos | **Nueva** `stand_commitments` | |
| Importaciones | **Nuevas** `import_profiles`, `import_batches`, `import_rows`, `import_issues`, `import_row_results` | |
| Integraciones | **Nuevas** `integration_connections`; **ampliar** `external_events` | Sin secretos (solo referencia a vault/secret externo). |
| Eventos de sincronización | **Reutilizar** `external_events` (+`organization_id`, `connection_id`, `lease_until`) | Corrige D-5. |
| Bitácora de auditoría | **Nueva** `audit_log` (append-only) | `interactions` es historial comercial, no de seguridad. |

### 2.4 Qué es campo derivado (no se almacena)

| Derivado | Fuente |
|---|---|
| Temperatura efectiva | `coalesce(temperature_override, journey_stage.default_temperature)` |
| Alerta automática y vigente | `next_action_at`, etapa, `opportunity_alerts` pendientes, fecha de hoy |
| Toques completos / fecha último toque / última vía / última respuesta | `opportunity_touches` (completo = `channel_code` y `response_outcome` no nulos) |
| Última interacción real | `leads.last_interaction_at` ya existente (trigger) |
| Estado agregado de pago | `payments` vs `contract_amounts` |

## 3. Responsable por oportunidad sin romper `empleado_id`

**Propuesta:** `opportunity_assignments(opportunity_id, role, empleado_id, assignee_label, source, is_current, valid_from, valid_to, assigned_by)` con índice único parcial `(opportunity_id, role) WHERE is_current`.

- `role ∈ {sdr, closer, operations}`; la etiqueta de texto (`assignee_label`) se usa cuando la identidad no es inequívoca (no se crea usuario, `empleado_id` NULL).
- **Compatibilidad:** `leads.empleado_id` sigue siendo el **responsable de cartera** que respetan RLS, `crm_assign_lead` y filtros actuales. Regla propuesta [?]: `leads.empleado_id` = responsable de la oportunidad vigente más relevante (closer si existe, si no SDR), actualizado solo por RPC. Mientras exista un lead sin oportunidad, nada cambia.
- Ventaja: la reasignación de cartera y el cambio de SDR/closer son eventos distintos y auditables.
- Alternativa descartada: columnas `sdr_id/closer_id` en `opportunities` (no guardan historial ni caben "responsable operativo" futuro).

## 4. Oportunidades y dinero

`opportunities`: `id`, `organization_id`, `project_id`, `prospect_company_id`, `lead_id` (nullable, compat), `journey_stage_id`, `temperature_override`, `next_action_text`, `next_action_at`, `decision_status`, `lost_reason_id`, `entered_crm_at`, `data_origin` (`real|demo|import`), `source_batch_id`, `source_record_id`.

| Concepto | Tabla | Significado |
|---|---|---|
| Proyectado / referencia | `opportunity_valuations(kind: projected \| catalog_reference)` | Estimación; nunca suma como venta |
| Pactado | `contract_amounts` (ligado a `contracts`) | Importe acordado, con impuestos y moneda explícitos |
| Venta confirmada | `sales` [R] | Hecho comercial confirmado/cancelado |
| Pago recibido | `payments` | Dinero recibido (fecha, medio, importe) |

Regla de importación Excel: `AB = Importe pactado → contrato/pactado`; `Referencia de catálogo → referencia`; `Sin valorar → sin registro`. `Estado pago` del Excel **no** crea pagos; se conserva como `payment_status` informado.

## 5. Interacciones y toques

`opportunity_touches`: `id`, `opportunity_id`, `seq`, `occurred_at` (nulable), `date_only`, `media_code`, `response_outcome`, `handled_by_kind (human|ai|automation|unknown)`, `actor_empleado_id` (nulable), `stage_after`, `note`, `source_batch_id`, `source_record_id`, `source_block`.

- **Sin límite de toques**: `seq` entero abierto; el Excel solo limita la importación a 7 por fila.
- Distinciones solicitadas: *intento de contacto* (`media_code` presente), *respuesta recibida* (`response_outcome in (interest, unqualified)`), *atención por IA* (`handled_by_kind='ai'`), *contacto humano efectivo* (`handled_by_kind='human'` y respuesta recibida). **Toque completo** se mantiene como `media_code` y `response_outcome` no nulos.
- Vista `v_opportunity_timeline` = unión de `opportunity_touches`, `interactions`, `appointments`, `tickets`, `opportunity_stage_history` para el expediente.
- Alternativa: ampliar `interactions` (nuevo tipo `touch`, `opportunity_id`, `actor` nulable). Se descarta como primera opción por exigir alterar CHECK y NOT NULL de una tabla con trigger de inmutabilidad [?].

## 6. Comparación AS-IS vs TO-BE por objeto

| Objeto AS-IS | Acción | Riesgo |
|---|---|---|
| `leads` | Conservar; +3 columnas nulables | Bajo |
| `empleados` | Conservar | Ninguno |
| `lead_products` | Conservar → vista/sync | Medio (PK compuesta) |
| `lead_external_identities` | Ampliar; cambiar UNIQUE | Medio |
| `interactions` | Conservar; +`opportunity_id`; evaluar NULL en `empleado_id` | Medio (trigger inmutable) |
| `sales` [R] | +`opportunity_id` | Bajo |
| `appointments`, `tickets` | +`opportunity_id` | Bajo |
| `channels` | Ampliar CHECK | Bajo |
| `external_events` | +org, conexión, lease | Bajo |
| `user_roles` | Conservar | Bajo |
| 25 tablas nuevas | Crear | — |

## 7. Pendientes de este documento
Tipos reales de `leads`/`empleados`; si `sales`/`lead_products` remotas coinciden con lo inferido; política de zona horaria para fechas sin hora; si la unicidad de `normalized_name` por organización es deseable; destino definitivo de `leads.empleado_id`.
