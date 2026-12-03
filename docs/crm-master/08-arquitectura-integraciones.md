# 08 · Arquitectura de integraciones

Principio de honestidad: **no se declara disponible ninguna operación de un proveedor que no esté comprobada.** Esta fase no consultó documentación en línea ni cuentas de proveedores; todo lo que depende de capacidades del proveedor figura como **[A VERIFICAR]**.

## 1. Evidencia local
- Existe contrato n8n ↔ Supabase en `CONTRATO_INTEGRACION_N8N.md` y funciones `crm_agent_*` en `002` (**no ejecutadas**): `find_leads`, `register`, `ingest_lead`, `ingest_message`, con idempotencia en `external_events`.
- Pabbly: sin rastro en el repo; escribe en `leads` por un mecanismo desconocido [PENDIENTE].
- Vambe, TRAZ, WhatsApp, Messenger, Instagram, correo: sin adaptadores ni credenciales en el repo. Los canales aparecen solo como catálogo (`channels.code`).

## 2. Modelo común

```mermaid
flowchart LR
  P[Proveedor externo] -->|webhook / API| G[Gateway n8n]
  G -->|RPC con idempotency_key| DB[(Supabase)]
  DB -->|Realtime RLS| UI[CRM]
  DB -->|eventos salientes| G
  G -->|API| P
  R[Conciliacion periodica] --> G
```

Elementos por conexión (`integration_connections`, sin secretos — solo referencia al vault externo):
`organization_id`, `project_id`, `provider`, `channel_account_id`, `source_owner_label/empleado_id`, `status`, `sync_cursor`, `last_event_at`, `coordination_mode`.

## 3. Contrato por integración

Columnas: **Org/Proyecto** · **Cuenta de origen** · **IDs externos** · **Campos sincronizados** · **Fuente de verdad** · **Deduplicación** · **Carga histórica** · **Incremental** · **Webhooks** · **Conciliación** · **Errores** · **Responsables**.

### 3.1 Vambe
| Ítem | Definición propuesta |
|---|---|
| Org/Proyecto | Una conexión por (organización, proyecto). Caso inicial: *Vambe – Foro ESG* |
| Cuenta de origen | `channel_accounts` por número/canal conectado a Vambe |
| IDs externos | id de contacto y de conversación de Vambe → `external_identities` / `conversations.external_conversation_id` |
| Campos | contacto (nombre, teléfono/correo), conversación, mensajes (cuerpo, dirección, hora), etiquetas/etapa [A VERIFICAR], responsable en Vambe [A VERIFICAR] |
| Fuente de verdad | Mensajes y estado de conversación: **Vambe** (lectura). Etapa comercial, responsables CRM, importes: **CRM** |
| Dedup | `(connection, id contacto externo)`; teléfono normalizado como candidato |
| Histórico | Carga por lotes con cursor [A VERIFICAR si la API expone historial] |
| Incremental | Webhook de mensaje/conversación [A VERIFICAR] → `crm_agent_ingest_message` (idempotente por `external_message_id`) |
| Conciliación | Job periódico compara contadores y últimos `external_message_id` por conversación |
| Errores | `external_events.status='failed'` + reintento con backoff; dead-letter tras N intentos; alerta al operador de integraciones |
| Responsables | **Responsable de origen** (regla comercial: **Hannia** para Foro ESG) se guarda como `assignee_label`/`source_owner`; **no** se crea usuario ni se modifica asignación externa. El **responsable operativo** CRM es independiente |

### 3.2 CRM externos
Fuente de verdad por campo (matriz por proyecto): identidad y datos básicos → CRM origen en la carga inicial, CRM ESCAPPARATE después; etapa → CRM ESCAPPARATE. Dedup por ID externo + correo verificado. Histórico por importación (07). Incremental y webhooks [A VERIFICAR por proveedor]. Conciliación semanal.

### 3.3 TRAZ
Capacidades **no documentadas en el repo** [A VERIFICAR]. Contrato mínimo: ID externo de cliente/pedido, estado, importes pactados/pagos si TRAZ es sistema de facturación. **No** se asume que TRAZ sea fuente de pagos; si lo fuera, `payments.source='traz'` con ID externo y conciliación diaria.

### 3.4 WhatsApp / Messenger / Instagram
- Cuentas en `channel_accounts` (WhatsApp: `phone_number_id`; Messenger/Instagram: página/cuenta). `channels.code` ya los admite.
- Identificadores: teléfono (E.164), PSID, IGSID → `external_identities` (provider = canal).
- Ventanas de mensajería, plantillas y límites de cada plataforma: [A VERIFICAR] antes de definir respuestas automáticas.
- Si la entrada es vía Vambe, la conexión del canal es Vambe, no Meta directa (evitar doble ingestión del mismo mensaje).

### 3.5 Correo electrónico
Cuenta (buzón) en `channel_accounts.email_address`. ID de hilo/mensaje (`Message-ID`) como `external_message_id`. Dedup por `Message-ID`. Histórico por IMAP/API [A VERIFICAR]. Adjuntos a Storage privado.

### 3.6 Pabbly existente
- **Preservar**: seguir escribiendo en `leads` sin cambios de contrato (no añadir NOT NULL, UNIQUE ni CHECK sobre `leads`).
- Documentar en una sesión de solo lectura: credencial que usa, campos que envía (`name, company, email, source, classification, empleado_id, last_contact, call_notes, notes…`), operaciones (INSERT/UPDATE), frecuencia.
- El trigger `trg_leads_classification_log` (002) puede **romper** su UPDATE si el lead no tiene `empleado_id` (D-1): verificar antes.
- Evolución: nuevos flujos pasan por `crm_agent_ingest_lead`; Pabbly se retira solo con aprobación.

### 3.7 n8n
- Hoy el contrato es: n8n → RPC `crm_agent_*` con `service_role` (clave en el credential store de n8n, nunca en navegador).
- [P] Mejora: rol Postgres dedicado `crm_agent` con EXECUTE solo en esas RPC; `organization_id` obligatorio en cada llamada y validado contra la conexión.
- n8n actúa como **gateway/orquestador**, no como fuente de verdad.

## 4. Coordinación Vambe / n8n (una sola voz por conversación)

Riesgo: ambos responden a la vez. Propuesta `conversation_control(conversation_id, controller ∈ {human, vambe_bot, n8n_agent, none}, lease_until, set_by, reason)`:

1. Toda respuesta automática debe **adquirir** el control con una RPC atómica (`UPDATE … WHERE controller IN ('none', mi_id) OR lease_until < now()`).
2. Si un humano escribe, el control pasa a `human` y los bots se silencian hasta liberar o vencer el lease.
3. El mensaje saliente se registra con `handled_by` (`human|ai|automation`) y `external_message_id` para deduplicar el eco del proveedor.
4. Regla de arranque: **solo un bot activo por conversación**; Vambe o n8n, configurado por conexión (`coordination_mode`).
5. Prueba de aceptación: dos disparos simultáneos ⇒ una sola respuesta.

## 5. Eventos y conciliación
- `external_events` (UNIQUE `(provider, idempotency_key)`) + [P] `lease_until` y `attempts` para resolver eventos colgados (D-5).
- Conciliación periódica por conexión: contar mensajes/conversaciones en origen vs CRM, reportar diferencias en `import_issues`-like (`sync_issues`).
- Webhooks: verificación de firma del proveedor en n8n **antes** de llamar a la RPC; la RPC no confía en el origen.

## 6. Datos que nunca se almacenan
Tokens, secretos y claves de proveedores (en tablas, payloads ni `external_events`); `service_role` en el navegador.

## 7. Pendientes [A VERIFICAR]
Capacidades reales de API de Vambe, TRAZ y plataformas Meta (historial, webhooks, límites, plantillas); si Pabbly usa `service_role`; si Vambe expone responsable por conversación; política de retención de payloads.
