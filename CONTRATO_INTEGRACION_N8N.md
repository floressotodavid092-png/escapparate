# Contrato de integración n8n ↔ CRM Maestro

**Estado: preparado en SQL (`docs/supabase/005-crm-maestro-migracion.sql`), NO ejecutado ni probado contra Supabase. Ningún workflow de n8n ni conexión con Vambe/Meta/correo existe todavía.** No se declara operativa ninguna integración hasta recibir eventos reales.

## Seguridad
- n8n llama a `POST {SUPABASE_URL}/rest/v1/rpc/<función>` con la clave `service_role` guardada **solo** en el almacén de credenciales de n8n (nunca en el navegador ni en `VITE_*`). Recomendado: rol Postgres dedicado con EXECUTE solo en estas funciones.
- Cada llamada incluye `p_connection` (uuid de `integration_connections`, estado `active`): define organización y proyecto; ninguna función cruza organizaciones.
- La identidad del vendedor se resuelve en `seller_identities` (`provider`, `external_id`, verificada y de la misma organización); nunca por texto libre.
- Idempotencia: `p_key` único por evento (`external_events`). Repetir devuelve el resultado original (`replayed:true`); un evento colgado se reintenta al vencer su lease de 2 min.

## Funciones (solo `service_role`)
| Función | Uso | Reglas |
|---|---|---|
| `crm_agent_ingest_lead(p_connection, p_key, p_payload)` | Alta de prospecto (p. ej. Vambe). `payload`: `name, company, email, phone, external_id, notes, allow_duplicate?` | Devuelve `created`, `existing` (no modifica nada, conserva asignaciones) o `duplicate_candidates`. Responsable de origen = el de la conexión (p. ej. “Hannia”); asignación operativa solo si hay persona vinculada y elegible |
| `crm_agent_ingest_message(p_connection, p_key, p_payload)` | Mensaje entrante/saliente. `channel_account_id, external_conversation_id, external_message_id, direction, body, sent_at, contact_external_id, handled_by (contact/human/ai/automation), delivery_status?` | Vincula con el cliente solo si el contacto es único; si no, queda “sin vincular”. Mensaje repetido = `duplicate_message` |
| `crm_agent_find(p_connection, p_seller_provider, p_seller_external_id, p_q)` | Buscar clientes del vendedor (datos mínimos) | Máx. 10; teléfono solo últimos 4 dígitos |
| `crm_agent_register_touch(p_connection, p_seller_provider, p_seller_external_id, p_key, p_opp, p_payload)` | Registrar un toque (`media`, `outcome`, `notes`, `occurred_at`) como IA | No cambia etapa, responsables ni importes |
| `crm_agent_acquire(p_conv, p_controller, p_lease_seconds)` | Tomar el control de la conversación (`vambe_bot` o `n8n_agent`) | Devuelve `false` si otro agente o un humano la controla: **un solo agente por conversación** |
| `crm_agent_release(p_conv, p_controller)` | Liberar | — |
| `crm_agent_draft_reply(p_conv, p_body, p_controller)` | Guardar respuesta de IA como **borrador** | Requiere haber adquirido el control. Un humano la revisa en Chat (aprobar/editar/rechazar). Solo los mensajes `approved` deben enviarse; el envío lo realiza el flujo y marca el resultado |

## Flujo recomendado de respuesta con IA
1. Llega mensaje → `crm_agent_ingest_message`.
2. n8n llama `crm_agent_acquire`; si `false`, no responde.
3. Genera propuesta → `crm_agent_draft_reply` (estado `draft`).
4. Humano aprueba → `delivery_status = approved`. n8n (o Vambe) consulta mensajes `approved`, envía por el canal verificado y confirma con `crm_agent_ingest_message` (`direction: outbound`, `queued_message_id: <id del mensaje aprobado>`, `delivery_status: sent` o `failed`): actualiza el mismo mensaje sin duplicarlo.
5. `crm_agent_release`.

## Pabbly
Sigue escribiendo en `leads`. Con una conexión `pabbly` habilitada, un trigger crea empresa, contacto y oportunidad en el primer estado del journey; si falla, el alta de Pabbly **no** se bloquea. Los cambios de `classification` se registran como notas.
