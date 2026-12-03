# 01 · Inventario Supabase actual (AS-IS)

> Estado: **análisis de solo lectura**. No se ejecutó SQL ni se accedió al esquema remoto.

## 0. Nivel de evidencia

| Etiqueta | Significado |
|---|---|
| **[REPO-SQL]** | Aparece en un `.sql` del repositorio. Describe lo *propuesto*, no el estado remoto. |
| **[REPO-JS]** | El frontend (`assets/js/*.js`, HTML del Rapport) lo invoca. Indica una *expectativa* del cliente. |
| **[REMOTO-NO-VERIFICADO]** | Se infiere que existe en remoto (el JS lo usa) pero no hay definición local. |
| **[PENDIENTE]** | No se puede afirmar nada. |

## 1. Acceso al esquema remoto

- No hay conexión de solo lectura disponible en esta sesión (sin herramienta Supabase/MCP; el proyecto está vinculado en `supabase/.temp/` pero eso es solo metadato de CLI). No se usó ninguna credencial.
- `docs/supabase-mvp-proposal.md` documenta que un `GET /rest/v1/` con clave pública devolvió **401**; no se repitió.
- **Consecuencia:** nada de lo que sigue puede darse por *comprobado en producción*. Para cerrar la brecha se entrega `11-inspeccion-supabase-readonly.sql` (un único script solo-SELECT para ejecución manual).
- Los archivos `002`/`003` indican "NO EJECUTADO". Pero el frontend usa objetos que **no están en ningún `.sql` local** (ver §5), lo que prueba que el remoto contiene o espera estructuras fuera del repo. **El repo no representa el estado de producción.**

## 2. Tablas

### 2.1 Existentes antes de la migración 002 (referidas por código) — [REPO-JS] / [REPO-SQL]

| Tabla | Columnas con evidencia | Notas |
|---|---|---|
| `public.leads` | `id` (uuid, según 002), `name`, `company`, `email`, `last_contact`, `source` (CHECK `new\|referred`), `classification`, `call_notes`, `last_spoken_by`, `sale_closed_by`, `notes`, `created_at`, `empleado_id` | PK/FK/tipos no verificados. `empleado_id` se filtra con `is null` (la UI espera "sin asignar") → nulabilidad asumida, **no verificada**. |
| `public.empleados` | `id` (= `auth.users.id`), `nombre`, `correo`, `numero_empleado` | No hay `rol`, `activo`, `organizacion`. El registro (`main.js`) inserta aquí desde el navegador. |
| `auth.users` | — | Supabase Auth. |

Pabbly: **no hay rastro en el repo** (sin adaptador, secreto ni endpoint). Cómo escribe (¿`service_role`? ¿JWT de empleado?) es **[PENDIENTE]**.

### 2.2 Propuestas por `002-crm-migration.sql` [REPO-SQL] (17 tablas nuevas, 1 transacción, aditivo)

`user_roles`, `seller_identities`, `lead_classifications`, `campaigns`, `products`, `lead_campaigns`, `lead_products`, `channels`, `channel_accounts`, `lead_external_identities`, `appointments`, `tickets`, `interactions`, `conversations`, `messages`, `message_attachments`, `external_events`; más columnas `leads.phone` y `leads.last_interaction_at`.

Detalle relevante (tal como está escrito en 002):

| Tabla | PK | FK / UNIQUE / CHECK destacados |
|---|---|---|
| `user_roles` | `user_id` | FK `auth.users` ON DELETE CASCADE; CHECK `role in (admin,supervisor,vendedor)`; `is_active` |
| `seller_identities` | `id` | FK `empleados` RESTRICT; UNIQUE `(provider, external_id)` |
| `lead_classifications` | `id` | UNIQUE `name`; sembrada con 4 valores |
| `campaigns`, `products` | `id` | UNIQUE `name`; `products.kind` CHECK `producto\|servicio` |
| `lead_campaigns`, `lead_products` | `(lead_id, campaign_id/product_id)` | FK RESTRICT. **Sin `id`, sin etapa en 002** |
| `channels` | `id` | CHECK `code in (whatsapp, messenger, instagram, email)` |
| `channel_accounts` | `id` | UNIQUE `(channel_id, external_account_id)` |
| `lead_external_identities` | `id` | UNIQUE `(provider, external_id)` **global, sin organización** |
| `appointments` | `id` | `empleado_id` NOT NULL; status CHECK `scheduled/confirmed/completed/cancelled`; `ends_at > starts_at`; idempotency parcial único |
| `tickets` | `id` | `empleado_id` NOT NULL; status `open/in_progress/closed` |
| `interactions` | `id` | **`empleado_id` NOT NULL**; CHECK de 10 tipos; origin `manual/ai_agent/external_integration`; `correction_of`; trigger de inmutabilidad |
| `conversations` | `id` | UNIQUE `(channel_account_id, external_conversation_id)`; `lead_id` nullable |
| `messages` | `id` | UNIQUE `(conversation_id, external_message_id)`; direction `inbound/outbound` |
| `message_attachments` | `id` | `bucket` default `chat-attachments`, `storage_path` |
| `external_events` | `id` | UNIQUE `(provider, idempotency_key)`; status `received/processed/failed`; `payload jsonb` |

## 3. Funciones / RPC

### 3.1 Definidas en el repo (002) — [REPO-SQL]
Todas `SECURITY DEFINER` con `set search_path = public, pg_temp`, salvo `crm_touch_updated_at`, `crm_interactions_immutable`, y las `*_as` también DEFINER.

| Grupo | Funciones | EXECUTE según 002 |
|---|---|---|
| Autorización | `crm_user_role(uuid)`, `crm_role()`, `crm_is_staff()`, `crm_is_manager()`, `crm_can_access_lead_as(uuid,uuid)`, `crm_can_access_lead(uuid)` | `crm_role`, `crm_is_staff`, `crm_is_manager`, `crm_can_access_lead` → authenticated; `crm_user_role`, `crm_can_access_lead_as` → nadie |
| Directorio | `crm_list_sellers()` | authenticated |
| Núcleo interno | `crm_apply_interaction`, `crm_create_appointment_as`, `crm_set_appointment_as`, `crm_create_ticket_as`, `crm_update_ticket_as`, `crm_event_begin`, `crm_event_finish` | nadie |
| App | `crm_register_interaction`, `crm_assign_lead`, `crm_create_appointment`, `crm_set_appointment`, `crm_create_ticket`, `crm_update_ticket` | authenticated |
| Agente/n8n | `crm_agent_resolve`, `crm_agent_find_leads`, `crm_agent_register`, `crm_agent_ingest_lead`, `crm_agent_ingest_message` | service_role (`crm_agent_resolve` sin grant) |
| Triggers | `crm_bump_from_interaction`, `crm_bump_from_message`, `crm_log_classification_change`, `crm_touch_updated_at`, `crm_interactions_immutable` | — |

### 3.2 Invocadas por el frontend pero **sin definición local** — [REPO-JS] / [REMOTO-NO-VERIFICADO]

`crm_import_leads(p_rows, p_batch_id)`, `crm_list_unassigned_leads(p_limit, p_offset)`, `crm_claim_lead(p_lead_id)`, `crm_assign_leads_bulk(p_lead_ids, p_new_empleado_id, p_reason)`, `crm_update_product_stage(...)`, `crm_register_sale(...)`, `crm_cancel_sale(...)`.

Códigos de error que el JS espera (`lead_not_available`, `import_batch_already_processed`, `invalid_idempotency_key`, `invalid_campaign_product`, `sale_required_to_mark_won`, `confirmed_sale_prevents_stage_change`…) confirman que existen versiones remotas con lógica que **este repo no contiene**.

## 4. Objetos usados por el frontend sin definición local — [REMOTO-NO-VERIFICADO]

| Objeto | Evidencia | Qué se sabe |
|---|---|---|
| `public.sales` | `crm-api.js` (select `*, products(name), campaigns(name)`; `saleView`) | Columnas usadas: `id, lead_id, status (confirmed/cancelled), total_amount, currency, quantity, unit_price, notes, sold_at, seller_id, recorded_by, cancelled_at, cancelled_by, cancellation_reason, product_id, campaign_id` |
| `public.campaign_products` | `crm-api.js` | `campaign_id`, `product_id` |
| `lead_products` ampliada | `listOpportunities` | `stage`, `next_followup_at`, `estimated_value`, `currency`, `lost_reason`, `created_at`, `updated_at` (002 **no** las crea) |
| `products` ampliada | `listSellableProducts` | `code`, `price`, `currency`, `business_line`, `commercial_status` (`available/pending_validation/in_development/discontinued`), `description` |
| `campaigns` | `listCampaignsFull` | Columnas adicionales sin identificar |
| Etapas | `STAGES` | `new, contacted, interested, followup, proposal_sent, negotiation, won, lost` |
| Pagos | `docs/dashboard-rpc-requirements.md` | **No existe tabla de pagos** (declarado por el propio repo) |

## 5. Políticas RLS

- **[REPO-SQL] 002:** RLS habilitado en las 17 tablas nuevas; políticas SELECT para `authenticated`; INSERT/UPDATE solo gestores en catálogos y `channel_accounts`; `seller_identities` y `external_events` con RLS **sin políticas** (solo service_role). Las escrituras de negocio van por RPC DEFINER.
- **[REPO-SQL] 003 (NO ejecutado según docs):** elimina `"Empleados pueden consultar todos los leads"` y `"Empleados pueden editar todos los leads"` (ambas `auth.uid() IS NOT NULL`) y crea `crm_leads_select_scoped` / `crm_leads_update_scoped`. El encabezado afirma que la inspección JSON confirmó esas políticas, pero **ese JSON no está en el repo**.
- **[PENDIENTE]** Políticas reales de `leads`, `empleados`, INSERT de `leads` (003 dice que exige `empleado_id = auth.uid()`), y de `sales`, `campaign_products` y extensiones.

**Riesgo vigente si 003 no se aplicó:** cualquier usuario autenticado (incluido uno que se auto-registre vía `main.js`) lee y edita todos los leads, incluido `empleado_id`.

## 6. Triggers

| Trigger | Tabla | Estado |
|---|---|---|
| `trg_interactions_immutable` (BEFORE UPDATE/DELETE → excepción `42501`) | interactions | [REPO-SQL]. No bloquea TRUNCATE (mitigado solo por REVOKE a roles de app). |
| `trg_interactions_bump` / `trg_messages_bump` | interactions / messages | actualizan `leads.last_interaction_at` (DEFINER) |
| `trg_leads_classification_log` (AFTER UPDATE OF classification) | **leads (tabla existente)** | Único objeto que 002 añade sobre una tabla ya existente. Ver defecto D-1. |
| `trg_appointments_updated_at`, `trg_tickets_updated_at`, `trg_conversations_updated_at` | — | `updated_at` |
| Triggers previos en `leads`/`empleados` | — | **[PENDIENTE]** |

## 7. Permisos / grants

- 002 hace `REVOKE ALL … FROM public, anon, authenticated` y `REVOKE TRUNCATE, REFERENCES, TRIGGER … FROM service_role` en las 17 tablas, y otorga SELECT a `authenticated`, más INSERT/UPDATE en 4 catálogos. Para funciones `crm_%` revoca todo y concede lo listado en §3.1.
- **No** hay `ALTER DEFAULT PRIVILEGES`: las funciones futuras creadas en `public` heredarían EXECUTE a PUBLIC (default de PostgreSQL) hasta que alguien las revoque. [REPO-SQL]
- Permisos efectivos reales: **[PENDIENTE]** (ver script 11, secciones de grants).

## 8. Storage

- Bucket `chat-attachments`: **no se crea por SQL**; README pide crearlo manualmente (privado) y "añadir una política SELECT para authenticated en storage.objects acorde a tu convención de rutas". La convención **no está definida**. [REPO-SQL / PENDIENTE]
- Existencia real del bucket y sus políticas: **[PENDIENTE]**.

## 9. Realtime

002 añade `messages` y `conversations` a `supabase_realtime`; `inbox.html` se suscribe a INSERT de `messages` [REPO-JS]. Efectivo solo si 002 se aplicó.

## 10. Dependencias interfaz → datos

| Pantalla (Rapport) | Lee / escribe |
|---|---|
| `contacts.html` (listado) | `leads` (+ embeds `conversations`, `lead_products`, `lead_campaigns`, `sales`), RPC `crm_list_sellers`, `crm_role`, `crm_assign_lead(s)`, `crm_claim_lead`, `crm_import_leads` |
| `contacts-detail.html` (expediente) | `interactions`, `appointments`, `tickets`, `lead_products`, `lead_campaigns`, `conversations`, `sales` |
| `inbox.html` (Chat) | `conversations`, `messages`, `channel_accounts`, `channels`; Realtime |
| `index.html` (dashboard) | `leads`, `sales`, `lead_products`; KPI en navegador, tope 5 000 filas |
| `products.html`, `campaigns.html` | `products`, `campaigns`, `campaign_products` |
| `meetings*.html`, `tickets.html` | `appointments`, `tickets` |
| `main.js`, `auth-guard.js` | `auth`, `empleados` |

## 11. Defectos y riesgos detectados en el SQL local (aplican si 002/003 se ejecutan tal cual)

| ID | Hallazgo | Severidad |
|---|---|---|
| **D-1** | `interactions.empleado_id` es **NOT NULL**, pero la UI trabaja con leads **sin asignar** (`empleado_id IS NULL`). `crm_log_classification_change` (trigger sobre `leads`) y `crm_apply_interaction` insertan `empleado_id = leads.empleado_id` → un cambio de clasificación (incluido el de Pabbly) sobre un lead sin responsable **fallaría** y revertiría el UPDATE. | Alta |
| **D-2** | `crm_user_role`: un usuario sin fila en `user_roles` pero con fila en `empleados` es **'vendedor'**. Como el registro público inserta en `empleados` desde el navegador, el rol por defecto es "auto-concedido" al registrarse (si el alta de Auth está abierta). | Alta |
| **D-3** | Sin dimensión organización/proyecto: admin/supervisor ven **todos** los leads; `crm_list_sellers` lista todos los vendedores; `lead_external_identities` y `seller_identities` son únicos globalmente. Inviable para multiempresa. | Alta |
| **D-4** | `crm_assign_lead`: un vendedor dueño del lead puede reasignarlo a cualquier vendedor/supervisor. ¿Es regla deseada? | Media |
| **D-5** | `crm_event_begin`: eventos en `received` que quedan colgados (caída del proceso) devuelven `in_progress` para siempre; no hay lease/timeout. | Media |
| **D-6** | Convención de rutas y políticas de Storage sin definir; una política SELECT genérica para `authenticated` expondría adjuntos de cualquier conversación. | Alta |
| **D-7** | `external_events.payload` conserva payloads completos (PII, cuerpos de mensaje) sin política de retención. | Media |
| **D-8** | `lead_external_identities`: UNIQUE `(provider, external_id)` global: dos organizaciones con el mismo teléfono colisionan. | Media |
| **D-9** | `crm_agent_find_leads` con identidad de gestor devuelve **todos** los leads (sin acotar proyecto). | Media |
| **D-10** | `.env` (con clave `sb_publishable_…`) está **versionado en git** pese a existir `.gitignore`. Es clave pública, pero debería ignorarse. No se imprimieron valores. | Baja |
| **D-11** | La verificación 003 asume que el JSON de inspección existió; no hay evidencia reproducible local. | Info |
| **D-12** | `crm_apply_interaction` y similares usan idempotency key única global: una clave repetida en otro lead devuelve el id de la interacción ajena. | Baja |

## 12. Lo que NO pudo verificarse

Tipos y nulabilidad reales de `leads`/`empleados`; políticas vigentes; triggers/funciones previos; RPC y tablas de §3.2 y §4; grants efectivos; buckets y políticas de Storage; el rol con el que escribe Pabbly; si el alta de Auth está abierta; cantidad y marcado del lote DEMO (el repo no contiene ningún marcador "demo" de datos); si 002/003 están aplicados total o parcialmente.

**Siguiente paso:** ejecutar manualmente `11-inspeccion-supabase-readonly.sql` y volver con el resultado antes de la Fase de migración.
