# 07 · Contrato interfaz ↔ datos e importación inteligente

**La interfaz V1.0 aprobada no se rediseña ni se modifica.** Este documento solo declara qué datos necesita cada componente. No se tocó ningún HTML, CSS ni JS.

Etiquetas: **[HOY]** el código actual ya lo usa · **[REQ]** requiere objeto nuevo/ampliado (propuesto) · **[?]** no verificable en el repo.

> Observación de evidencia: en el repo, `inbox.html` es un chat de **dos** paneles (lista + conversación) y su envío está deshabilitado ("envío externo pendiente de integración"). La línea base V1.0 que describe el encargo (tres paneles con filtros, asignación por cantidad abierta, importación sin mapeo, asistente de IA) **no está completa en el repo**; se documentan los requisitos de datos y se marca lo que no se pudo contrastar con código.

## 1. Componentes y dependencias

| Componente V1.0 | Tablas / campos | Vistas / RPC | Estado |
|---|---|---|---|
| **Chat omnicanal de tres paneles** (filtros · contactos · conversación) | `conversations` (`last_message_at`, `last_message_preview`, `lead_id`, `channel_account_id`), `messages`, `channel_accounts`, `channels`; [REQ] `conversation_control`, `messages.handled_by` | [REQ] `v_chat_contacts(org, proyecto, canal, responsable, clasificación, no leídos)`; Realtime sobre `messages` | Dos paneles [HOY]; filtros del panel 1 [REQ] |
| **Botón Chat del cliente** | `conversations.lead_id` | enlace `inbox.html?lead=<id>` (el listado ya consulta `conversations` embebida) | [HOY parcial] |
| **Expediente cronológico (Ver)** | `interactions`, `appointments`, `tickets`, `lead_products`, `lead_campaigns`, `conversations`, `sales`; [REQ] `opportunity_touches`, `opportunity_stage_history`, `contracts`, `payments` | [REQ] `v_opportunity_timeline`; hoy se arma en JS con 200 filas | [HOY] |
| **Asignación manual** | `leads.empleado_id`; [REQ] `opportunity_assignments` | `crm_assign_lead` [HOY, repo]; `crm_assign_leads_bulk` [HOY, remoto, no visto] | [HOY] |
| **Asignación por cantidad abierta** | conjunto filtrado | [REQ] `crm_assign_by_filter(p_filter jsonb, p_limit int \| null, p_to uuid, p_reason text, p_batch_key text)`: el `LIMIT` se aplica **en servidor** sobre el filtro (no sobre la página visible) con bloqueo `SKIP LOCKED`; devuelve asignados/omitidos | [?] la RPC remota actual recibe una lista de ids |
| **Asignación a todos los filtrados** | idem | misma RPC con `p_limit = null` y límite de seguridad configurable | [REQ] |
| **Cantidades abiertas independientes de la paginación** | idem | `count(*)` del filtro (el listado ya usa `count: 'exact'`) | [HOY] |
| **Selector de vendedores y supervisores autorizados** | `empleados`, `user_roles`, `project_members` | `crm_list_sellers` (hoy solo rol vendedor, **sin supervisores ni proyecto**) → [REQ] `crm_list_assignable(p_project)` | [REQ] |
| **Importación inteligente sin mapeo manual obligatorio** | `import_*` (ver §3) | [REQ] `crm_import_analyze`, `crm_import_preview`, `crm_import_commit`; hoy: parsing en navegador (`read-excel-file`) + `crm_import_leads` (≤ 500 filas) | Parcial |
| **Vista previa completa y paginada** | `import_rows`, `import_issues` | [REQ] `crm_import_preview(p_batch, p_page, p_size, p_filter)` | [REQ] |
| **Filtros compactos + botón Buscar que cierra el panel y conserva la selección** | estado de UI | ninguna (solo cliente) | [HOY] ids `f-*` en `contacts.html` |
| Filtro **responsable** | `leads.empleado_id` (`f-owners`, `f-owner-q`); [REQ] por rol SDR/closer | `crm_list_sellers` | [HOY] |
| Filtro **canales** | `conversations.channel_account_id` (`!inner`) | — | [HOY] |
| Filtro **clasificación** | `leads.classification` (valores de `lead_classifications`); [REQ] etapa y temperatura | — | [HOY] |
| Filtro **ventas** | `sales.status` (`!inner`) | — | [HOY] (`f-sale`) |
| Filtro **fechas** (creación) | `leads.created_at` | — | [HOY] (`f-cfrom/cto`) |
| Filtro **última interacción** | `leads.last_interaction_at` (indexado) | — | [HOY] (`f-ifrom/ito`) |
| Filtro **organización y proyecto** | [REQ] `organization_id`, `project_id` | — | [REQ] "cuando corresponda" |
| **Eliminar filtro de oportunidad comercial del listado** | hoy `f-line`, `f-prod`, `f-stage`, `f-camp`, `f-ffrom/fto`, `f-overdue` filtran por `lead_products` / `lead_campaigns` | Las oportunidades **permanecen en el expediente**; en una fase de implementación se retirarían del listado `f-prod`, `f-stage`, `f-line`, `f-ffrom/to`, `f-overdue` (pendiente de aprobación: `f-camp` no se ha pedido eliminar) | [?] cambio futuro, **no hecho** |
| **Dashboard comercial** | `leads`, `sales`, `lead_products` (KPI en cliente, tope 5 000) | [REQ] `crm_dashboard_sales_summary`, `crm_dashboard_funnel`, `crm_dashboard_followups` (`SECURITY INVOKER`, ya descritas en `docs/dashboard-rpc-requirements.md`); cobros requieren `payments` | [HOY] cliente / [REQ] servidor |
| **Vendedores multiskill** | `opportunity_assignments.role` | vistas por rol | [REQ] |
| **Asistente de IA vía n8n** | `crm_agent_*` | [HOY, repo] `crm_agent_find_leads`, `crm_agent_register`, `crm_agent_ingest_lead`, `crm_agent_ingest_message`, `seller_identities`, `external_events` | [HOY en SQL, no ejecutado] |
| **Responsive y modos claro/oscuro** | ninguna | ninguna | No cambia |

## 2. Cambios de contrato sin impacto visual (compatibilidad)
- Todas las columnas nuevas de tablas existentes son **nullables**; el frontend actual (con modo `legacy`: `isMissing` → consulta reducida) sigue funcionando.
- `crm-api.js` selecciona columnas explícitas de `leads`; añadir columnas no lo afecta.
- El listado usa `lead_products!inner` embebido cuando hay filtro de oportunidad: si `lead_products` se convierte en vista, debe conservar `lead_id, product_id, stage, next_followup_at`.
- Las RPC existentes mantienen firma; versiones nuevas con otro nombre (`*_v2`) en lugar de `CREATE OR REPLACE`.

## 3. Importación inteligente (Fase E)

### 3.1 Flujo

```mermaid
flowchart TD
  A[Subir archivo .xlsx/.csv] --> B[Hash SHA-256 + registrar import_batches estado=uploaded]
  B --> C[Analisis: hojas, fila de encabezado, tipos, fechas]
  C --> D[Seleccion de perfil: coincidencia por huella de encabezados]
  D -->|perfil conocido| E
  D -->|desconocido| D2[Homologacion automatica por sinonimos + muestra de valores] --> E
  E[Normalizacion y resolucion de responsables] --> F[Staging import_rows jsonb crudo restringido]
  F --> G[Validacion: reglas, catalogos, duplicados, inconsistencias]
  G --> H[Vista previa paginada + reporte de inconsistencias]
  H --> I{Aprobacion del admin/supervisor}
  I -->|si| J[Commit por tandas idempotente]
  I -->|no| X[Descartar lote]
  J --> K[Conciliacion: contadores y diferencias]
  K -->|parcial/fallido| L[Reintento de filas fallidas]
  L --> K
```

### 3.2 Reglas

| # | Regla | Mecanismo |
|---|---|---|
| 1 | **Detección automática de encabezados y formatos** | Buscar la fila con mayor densidad de texto no vacío y no repetido en las 30 primeras filas; detectar tablas con nombre (`Tabla_1`); tipo por muestra (fecha serial vs texto, número flotante de teléfono, correo) |
| 2 | **Perfiles reutilizables** | `import_profiles(organization_id, name, header_fingerprint, mapping jsonb, version)`; la huella es un hash de los encabezados normalizados. El perfil se sugiere automáticamente; el usuario solo confirma. Un perfil "CRM Maestro ESG" nace del 03 |
| 3 | **Sin mapeo manual obligatorio** | Sinónimos y heurísticas (nombre normalizado, tipo, valores) proponen el mapeo; los campos no resueltos pasan a staging sin bloquear |
| 4 | **Responsables existentes** | Coincidencia exacta por `numero_empleado` o correo del empleado; coincidencia por nombre solo si es **única y autorizada** en el proyecto |
| 5 | **SDR / closer / operativo distintos** | Columnas mapeadas a `opportunity_assignments.role`; nunca se unifican |
| 6 | **Asignación automática** | Solo con identidad inequívoca + miembro del proyecto + sin responsable previo |
| 7 | **Sin coincidencia segura** | Se importa sin asignar y se guarda `assignee_label` (texto original) |
| 8 | **No crear usuarios** | Prohibido desde importación |
| 9 | **Producto no obligatorio** | "Por definir"/vacío ⇒ sin `opportunity_products`; producto desconocido no se crea |
| 10 | **Campos no reconocidos** | Conservados en `import_rows.raw` (jsonb) con acceso restringido a admin/supervisor del lote; no se mezclan con tablas de negocio |
| 11 | **Historial** | Cada toque ⇒ un `opportunity_touches`; fechas y notas conservadas; N toques sin límite |
| 12 | **Humano vs IA** | `handled_by_kind` por defecto `unknown` en importaciones; solo `ai` si el perfil/archivo lo declara explícitamente |
| 13 | **Detección de duplicados** | Claves en orden: identidad externa (provider+id) → correo verificado → teléfono normalizado → (empresa normalizada + contacto) → nombre de empresa. Siempre **dentro de la misma organización y proyecto**. Nombre de empresa solo = *candidato* |
| 14 | **No sobrescribir responsables** | Si ya existe responsable vigente, se registra conflicto; cambia solo con regla de prioridad aprobada [?] |
| 15 | **Trazabilidad e idempotencia** | `batch_id` + `source_record_id` + `row_hash`; el commit usa `INSERT … ON CONFLICT (organization_id, source_key) DO NOTHING/UPDATE controlado` y reporta resultado por fila |
| 16 | **Vista previa completa paginada** | `crm_import_preview` pagina en servidor; ninguna fila se oculta |
| 17 | **Reporte de inconsistencias** | `import_issues(batch_id, row_ref, severity, code, field, message, suggestion)`; exportable |
| 18 | **No mezclar organizaciones** | El lote se vincula a **una** organización/proyecto elegidos por el usuario; el commit verifica pertenencia; una fila con ID o identidad que ya pertenece a otra organización se bloquea; mezcla solo con autorización explícita de un administrador de plataforma |
| 19 | **Datos faltantes** | Nunca se inventan fechas, importes, productos, responsables ni contactos |

### 3.3 Estados de un lote y reintentos
`uploaded → analyzed → staged → validated → approved → committing → committed | partial | failed | cancelled`

- Cada fila tiene `import_row_results(batch_id, row_ref, status: pending|created|updated|skipped|conflict|error, target_ids, error_code)`.
- **Reintento:** la RPC `crm_import_commit(p_batch, p_chunk)` procesa tandas (≤ 200 filas) y es reentrante: solo toma filas `pending|error`; claves únicas hacen inocuo el doble envío; el contador es la suma de resultados.
- **Conciliación de parciales:** informe `staging vs destino` (filas leídas = creadas + actualizadas + omitidas + conflictos + errores), diferencias por clave de origen, y re-ejecución selectiva. Un lote `partial` no puede cerrarse sin decisión explícita sobre las filas en `error`/`conflict`.
- **Lease:** `import_batches.locked_until` evita dos commits simultáneos del mismo lote.
- **Reversión:** un lote `committed` puede *deshacerse lógicamente* marcando sus registros con `import_batch_id` como `archived` (no `DELETE`) y revirtiendo asignaciones creadas por el lote; requiere aprobación.

### 3.4 Qué hace hoy el repo (evidencia)
`crm-leads-tools.js` lee el `.xlsx` **en el navegador** (librería `read-excel-file`), envía hasta 500 filas a `crm_import_leads` con `p_batch_id` (código `import_batch_already_processed` ⇒ idempotencia a nivel lote). No hay staging ni informe persistente, y la definición de la RPC no está en el repo. El mapeo del Excel maestro (83 columnas, siete toques) **no cabe** en ese formato de fila plana.
