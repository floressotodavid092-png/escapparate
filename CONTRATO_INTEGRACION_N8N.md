# CONTRATO_INTEGRACION_N8N — ESCAPPARATE

**Estado: IMPLEMENTADO EN SQL (`docs/supabase/002-crm-migration.sql`), AÚN NO EJECUTADO en Supabase ni probado.**
Hasta que se aplique 002 y se ejecute `004-post-migration-verification.sql`, nada de este contrato debe considerarse operativo. No se incluye ningún workflow de n8n ni conexión a Meta/WhatsApp/correo.

## Arquitectura
- n8n llama a **PostgREST RPC** de Supabase: `POST https://desetcjpcqpgmdenqmxh.supabase.co/rest/v1/rpc/<función>` con `Content-Type: application/json`.
- Las funciones `crm_agent_*` son ejecutables **solo por `service_role`**. La clave `service_role` vive únicamente en n8n/backend (credencial privada); **nunca** en el frontend ni en `.env` con prefijo `VITE_`.
  Cabeceras: `apikey: <service_role>` y `Authorization: Bearer <service_role>`.
- Las funciones no ejecutan SQL arbitrario: aceptan campos permitidos, validan y son transaccionales.
- **Identidad del vendedor**: nunca se toma del texto. Se resuelve con `(p_seller_provider, p_seller_external_id)` contra `public.seller_identities` (tabla administrada por un admin, p. ej. `whatsapp` + número en dígitos sin `+`). Un vendedor desconocido o inactivo devuelve `unknown_seller`. El alcance de lectura/escritura es el de ese empleado (sus leads; supervisores/admin, todos).
- **Idempotencia**: cada llamada exige `p_idempotency_key`. Se guarda en `public.external_events` (única por `provider + key`). Reintentar con la misma clave devuelve el resultado original con `"replayed": true`; mientras otro intento sigue en curso devuelve `{"status":"in_progress"}`; si falló, el reintento se vuelve a ejecutar. Usa claves estables (p. ej. el `message.id` del mensaje de WhatsApp recibido).
- **Consistencia**: `crm_agent_register` ejecuta interacción + clasificación + producto/campaña + cita/ticket en **una sola transacción**: si algo falla no se aplica nada y se devuelve `status:"error"`.

## Respuesta de error común
```json
{ "status": "error", "code": "42501", "message": "forbidden" }
```
Códigos de `message`: `unknown_seller`, `forbidden`, `lead_not_found`, `invalid_classification`, `reason_required`, `product_not_found`, `campaign_not_found`, `invalid_interaction_type`, `occurred_at_in_future`, `empty_payload`, `invalid_timezone`, `title_required`, `starts_required`, `invalid_range`, `appointment_closed`, `appointment_not_found`, `subject_required`, `name_required`, `invalid_owner`, `invalid_source`, `channel_account_not_found`, `invalid_direction`, `external_*_required`, `idempotency_key_required`.

## 1. `crm_agent_find_leads` — localizar cliente (solo lectura)
| Parámetro | Req. | Descripción |
|---|---|---|
| `p_seller_provider`, `p_seller_external_id` | sí | Identidad verificada del vendedor |
| `p_name` | no | Coincidencia parcial, sin distinguir mayúsculas |
| `p_phone` | no | Mín. 7 dígitos; compara los últimos 10 dígitos |
| `p_email` | no | Coincidencia exacta (minúsculas) |
| `p_campaign` | no | Coincidencia parcial en campañas del lead |
Al menos un criterio. Entrada:
```json
{ "p_seller_provider": "whatsapp", "p_seller_external_id": "5215512345678", "p_name": "Pérez", "p_campaign": "Otoño" }
```
Salida (`status`: `unique` | `ambiguous` | `not_found`). **Si es `ambiguous`, el agente debe pedir aclaración y NO modificar nada.**
```json
{ "status": "ambiguous", "truncated": false,
  "candidates": [ { "id": "uuid", "name": "Ana Pérez", "company": "ACME", "classification": "Ocupado", "phone_last4": "5678" } ] }
```

## 2. `crm_agent_register` — registrar interacción/clasificación/cita/ticket
Parámetros: `p_seller_provider`, `p_seller_external_id`, `p_idempotency_key`, `p_lead_id` (uuid obtenido de `find_leads`), `p_payload` (jsonb).

`p_payload` (todo opcional, pero al menos uno de notas/clasificación/producto/campaña/appointment/ticket):
| Campo | Notas |
|---|---|
| `interaction_type` | `call` `meeting` `message` `note` `followup` `commercial_event` `classification_change` (def. `note`) |
| `occurred_at` | ISO 8601 **con zona** (def. ahora). No puede estar en el futuro |
| `notes` | Observaciones |
| `new_classification` | Debe existir en `lead_classifications` (insensible a mayúsculas). **Exige `reason`** |
| `reason` | Motivo del cambio |
| `product_id` / `product_name` | Nombre exacto de un producto activo; si no existe → `product_not_found` (no se crea) |
| `campaign_id` / `campaign_name` | Ídem para campañas |
| `external_reference` | Referencia del origen (p. ej. id del mensaje) |
| `appointment` | `{action?:"create"|"reschedule"|"confirm"|"complete"|"cancel"|"edit", id? (si no es create), title, starts_local:"2026-12-05T10:00", ends_local?, timezone:"America/Mexico_City", modality?, location?, meeting_url?, notes?, reason?}`. La hora local + zona se convierten en el servidor; la zona es obligatoria y se valida. `cancel` exige `reason` |
| `ticket` | `{subject, description?}` |
Entrada:
```json
{ "p_seller_provider": "whatsapp", "p_seller_external_id": "5215512345678",
  "p_idempotency_key": "wamid.HBgM...", "p_lead_id": "uuid",
  "p_payload": { "interaction_type": "meeting", "occurred_at": "2026-12-01T16:30:00-06:00",
    "notes": "Reunión presencial; interesado en el plan anual.", "new_classification": "Propuesta enviada",
    "reason": "Se envió cotización", "product_name": "Plan anual", "campaign_name": "Otoño 2026",
    "appointment": { "title": "Seguimiento cotización", "starts_local": "2026-12-08T11:00", "timezone": "America/Mexico_City", "modality": "virtual" } } }
```
Salida:
```json
{ "status": "applied", "lead_id": "uuid", "interaction_id": "uuid", "appointment_id": "uuid", "ticket_id": null,
  "classification": { "previous": "Ocupado", "new": "Propuesta enviada" } }
```
Cada cambio queda como evento independiente en `interactions` (`origin = ai_agent`); la bitácora es append-only y el cambio de clasificación se guarda en la misma transacción que su evento.

## 3. `crm_agent_ingest_lead` — recibir un lead externo
Parámetros: `p_provider` (p. ej. `"pabbly"`), `p_idempotency_key`, `p_owner_empleado_id` (uuid; **lo resuelve el backend**, debe ser vendedor/supervisor activo), `p_payload`: `{name*, company?, email?, phone?, source?:"new"|"referred", notes?, external_id?, allow_duplicate?:false}`.
Salida: `created` | `existing` (mismo `external_id`) | `duplicate_candidates` (mismo correo/teléfono; no crea nada salvo `allow_duplicate:true`) | `error`.
> La recepción actual de Pabbly **no se modifica** (sigue escribiendo en `public.leads`). Esta función es para futuras entradas vía n8n.

## 4. `crm_agent_ingest_message` — almacenar conversación/mensaje externo
Parámetros: `p_provider`, `p_idempotency_key`, `p_payload`: `{channel_account_id* (uuid de channel_accounts), external_conversation_id*, external_message_id*, direction*:"inbound"|"outbound", body?, message_type?:"text", sent_at? (ISO), contact_external_id? (p. ej. teléfono), contact_label?, attachments?:[{bucket?, storage_path, file_name?, mime_type?, size_bytes?}]}`.
- Crea la conversación si no existe; la vincula al lead si `contact_external_id` coincide con `lead_external_identities` (proveedor del canal o `phone`). Sin coincidencia queda sin cliente (solo visible para gestores).
- Un mensaje repetido (`external_message_id`) devuelve `duplicate_message` sin duplicar.
- Registra **una** interacción `message` al abrir una conversación nueva de un lead (no una por mensaje).
- Los adjuntos se suben por el backend al bucket **privado** `chat-attachments`; aquí solo se guarda la referencia. La app los muestra con URL firmada de 5 min.
Salida: `{"status":"created|duplicate_message","conversation_id":"uuid","message_id":"uuid|null","lead_id":"uuid|null","lead_linked":true}`.

## Consulta del resultado de una operación
`select status, result, error from public.external_events where provider='agent' and idempotency_key='<clave>'` (solo `service_role`). Reintentar la llamada con la misma clave devuelve el resultado guardado.

## Operaciones que NO existen todavía
Buscar por campaña a nivel catálogo, desvincular producto/campaña, vincular manualmente una conversación huérfana a un lead, envío saliente a Meta/correo, y Edge Function/webhook HTTP propio (hoy se usa RPC directo).

## Pruebas pendientes (tras ejecutar 002)
1. `004` Parte A y B. 2. Insertar un vendedor de prueba en `seller_identities`. 3. `find_leads` → único / ambiguo / no encontrado. 4. `register` con cada combinación; repetir con la misma clave (debe devolver `replayed`). 5. Forzar un error en la cita (zona inválida) y comprobar que **no** quedó la interacción ni el cambio de clasificación. 6. `ingest_message` duplicado. 7. Probar con un vendedor distinto que no puede acceder al lead (`forbidden`).
