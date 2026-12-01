# ESCAPPARATE CRM — propuesta backend no ejecutada

Proyecto exclusivo: **escapparate**, `desetcjpcqpgmdenqmxh`. No se ejecutó SQL modificador, migración, DB write, RLS change, `DROP`, `DELETE`, `TRUNCATE`, `DISABLE RLS`, `REVOKE`, despliegue ni Docker. No se exponen secretos. **Detener y solicitar aprobación antes de ejecutar.**

## A. Esquema confirmado

### Confirmado directamente en código actual

- Supabase Auth; `@supabase/supabase-js@2.119.2`; `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY`; sin `service_role`.
- `public.leads`, seleccionada/insertada/actualizada. Usos: `id`,`name`,`company`,`email`,`last_contact`,`source`,`classification`,`call_notes`,`last_spoken_by`,`sale_closed_by`,`notes`,`created_at`,`empleado_id`. No hay `phone`, `external_*`, `last_interaction*`, `campaign`,`product`,`classification_id` verificado.
- `leads.created_at` usado para orden; `leads.id` para `.single/.eq`; `leads.source` `new|referred`; `classification` `Buzón de voz|Propuesta enviada|Ocupado|Fuera de servicio`, nulo posible; no `updated_at` verificado.
- `contacts-form` INSERT `name`,`company`,`email`,`last_contact`,`source`,`classification`,`notes`,`empleado_id`; UPDATE `name`,`company`,`email`,`last_contact`,`source`,`classification`,`notes`; `empleado_id=auth.users.id`.
- Clasificación UPDATE `classification`,`call_notes`,`last_spoken_by`,`sale_closed_by`,`last_contact`. `last_contact` no es historial ni “última interacción real”.
- `public.empleados`, seleccionada/insertada; `id`,`nombre`,`correo`,`numero_empleado`; `id=auth.users.id`. No hay `rol`,`role`,`permiso`,`activo`,`organizacion`,`empresa`,`vendedor` verificado.
- `auth-guard` SELECT `nombre,correo,numero_empleado`, `.eq('id',auth.uid)`. Registro INSERT `id`,`nombre`,`numero_empleado`,`correo`.
- No hay `rpc`, función, trigger, view, migration o policy local; no se pueden listar los reales.
- UI Citas usa `Booked`,`Confirmed`,`Cancelled`; no tabla verificada. Tickets solo propuesta UI `Abierto`,`En seguimiento`,`Cerrado`. Chat no tiene Supabase.
- `deals*` existente, no verificado DB; no se convierte en Tickets.

### Real no inspeccionado por acceso

No hay sesión admin/read-only ni CLI/MCP; anterior `GET /rest/v1/` con clave pública sin sesión devolvió **401**. No se repite intento. Faltan verificar `information_schema`, tipos, PK/FK, `CHECK`,`NOT NULL`,`UNIQUE`, índices, triggers, funciones `SECURITY DEFINER`, privilegios, `pg_policies`, `storage`, `auth` y si `leads`/`empleados` tienen policies Pabbly. **Nada adicional se declara existente.**

### Pabbly (verificado en repo vs no verificado)

- `git grep -i pabbly`, webhook/external event/idempotencia: no adaptador, secreto ni endpoint Pabbly.
- No hay `.env` Pabbly. No se puede inspeccionar cuenta Pabbly ni su webhook.
- Conservado sin alterar `leads`,`empleados`, Auth ni policies. La propuesta **añade** columnas/tablas, no renombra ni borra.
- Campos actuales usados por la app no se eliminan; no se cambia `source`,`classification`,`last_contact`,`call_notes`,`empleado_id`,`created_at`,`name`,`company`,`email`,`notes`. No se añade NOT NULL a los existentes.
- Pabbly externo no se conecta; no se construye n8n/Meta/WhatsApp/Messenger/Instagram/correo.

## B. Estructuras faltantes (propuestas, no confirmadas)

1. **Cliente:** `leads.phone`, `lead_external_identities`.
2. **Vendedor:** `empleados` conservado; `user_roles` + `crm_is_admin`; `empleado_id=auth.uid`, sin roles editables.
3. **Campañas:** `campaigns`,`lead_campaigns`.
4. **Productos/servicios:** `products`,`lead_products`.
5. **Clasificaciones:** `commercial_classifications`,`leads.classification_id`; conservar `leads.classification`.
6. **Bitácora:** `interactions`, append-only, `correction_of`, no `UPDATE/DELETE` policies, no overwrite.
7. **Citas:** `appointments`, no confundir con `meetings` UI; no calendario externo.
8. **Tickets:** `tickets`, no usar `deals`; no confundir comercial.
9. **Canales:** `channels` (tipo) + `channel_accounts` (cuenta corporativa específica), sin secretos en tabla pública.
10. **Conversaciones/mensajes:** `conversations`,`messages`.
11. **Eventos externos/idempotencia:** `external_events`, `UNIQUE`, `interactions`,`messages`,`external_events` partial unique.
12. **No seguimiento:** no crear `followups`,`last_interaction`,`n8n`,`Meta`,`email` nuevo.

## C. SQL propuesto

- `docs/supabase/000-read-only-inspection.sql` — **solo SELECT**.
- `docs/supabase/001-proposed-not-approved.sql` — propuesta incremental **no ejecutada, no lista todavía**.

**Requisito bloqueante:** ejecutar `000`, confirmar `leads.id`,`empleados.id`,`auth.users.id`, columnas existentes, policies y consumidores Pabbly; ajustar tipos/constraints/nombres. La propuesta `001` contiene `uuid` como **supuesto explícito a sustituir por tipo verificado**, no dato real. Si `leads.id` no es UUID, no ejecutar. No `CREATE OR REPLACE` sobre funciones existentes; usar nombres verificados libres. No `GRANT`,`REVOKE`,`DROP`,`ALTER ... DROP`,`ALTER ... DISABLE RLS`,`ALTER POLICY` ni `FORCE RLS`.

## D. Relaciones y permisos

- `leads.empleado_id → empleados.id` (código; FK no verificada; no añadir `NOT NULL` ni `ON DELETE`).
- `empleados.id → auth.users.id` (código; no `ON DELETE CASCADE` propuesto).
- `auth.users.id=auth.uid`; `user_roles.user_id → auth.users.id`, rol server-side no editable.
- `leads.classification_id`,`campaign_id`,`classification`; `lead_campaigns.lead_id/campaign_id`; `lead_products.lead_id/product_id`.
- `lead_external_identities.lead_id`,`provider`,`external_id`,`channel_account_id`; `UNIQUE(provider,external_id)`, no `email` único inventado.
- `interactions.lead_id`,`empleado_id`,`correction_of`; `appointments.lead_id`,`responsable_empleado_id`; `tickets.lead_id`,`responsable_empleado_id`.
- `channel_accounts.channel_id`,`empleado_id`,`external_account_id`; `conversations.channel_account_id`,`lead_id`,`responsable_empleado_id`,`external_conversation_id`; `messages.conversation_id`,`external_message_id`,`external_event_id`.
- `external_events.channel_account_id`,`conversation_id`,`lead_id`,`provider`,`external_event_id`,`external_reference`,`idempotency_key`.
- `appointments.status`,`tickets.status`,`conversations`,`messages`,`interactions` no `CHECK` nuevo hasta conocer valores existentes.
- RLS siempre; no `anon`, no metadata `role/admin`, no `app_metadata` editable, no `raw_user_meta_data`, no `service_role` navegador, no privilegio por `empleados.nombre`. `crm_is_admin` `SECURITY DEFINER`,`search_path`, lee `user_roles`, solo `authenticated`.
- Vendedor ve solo `empleado_id=auth.uid`, responsable, conversación/ticket/cita propia, cliente accesible; admin solo `user_roles`. No ampliar permisos con filtros UI. `external_events` solo backend/admin. `service_role` externo no browser; webhooks futuros no `anon`.
- Políticas son `OR`; inspeccionar policies existentes para no **ampliar** acceso accidentalmente; no borrar policy Pabbly. Preservar policies de inserción actual y `service_role`. No `REVOKE`.
- No secretos en `channel_accounts`,`external_events`,`messages`,`metadata`; secretos de proveedor en backend externo, no en Supabase pública/browser.

## E. Riesgos para integraciones existentes

- Pabbly puede operar con `service_role`, campos `source`,`classification`,`last_contact`,`call_notes`,`notes`,`empleado_id`,`created_at`,`id`; no verificado. Cualquier trigger/policy añadido puede fallar Pabbly. No exigir sesión `empleado_id`, no policy nueva `authenticated`, no `NOT NULL`, no `UNIQUE`, no default incompatible, no cambiar `classification`/`source`.
- `leads.classification` puede recibir texto de Pabbly; no crear enum ni sincronizar silenciosamente. `classification_id` opcional; `commercial_classifications` no sustituye el campo.
- `last_contact` no sustituir por evento; `interactions` no actualiza `leads.last_contact`, `last_spoken_by`,`sale_closed_by` sin compatibilidad; no `updated_at` confirmado.
- `empleados` puede tener inserts de registro `main.js`; no exigir roles existentes. Registro no atómico auth+empleado no corregido.
- `contacts-form` `.select().single` exige `RETURNING` permitido; RLS nueva podría ocultar resultado. No cambiar `empleado_id`.
- `contacts` paginación `count=exact`,`or`,`source`,`classification`,`empleado_id`,`created_at` depende índices/RLS. `classification.eq.""` y `is.null` revisar.
- `storage`, Realtime, Chat no activos. No `rename`,`drop`,`alter type`,`delete`,`truncate`,`disable RLS`. `UNIQUE`/`CHECK`/`NOT NULL` pueden fallar con datos existentes.
- `external_events`/`messages` dedupe no elimina duplicados preexistentes; insertar `WHERE NOT EXISTS`; no purgar. `Pabbly`,`n8n`,`Meta`,`WhatsApp`,`Messenger`,`Instagram`,`email` no conectados.

## F. Orden de ejecución

0. Backup DB + `pg_dump` schema; read-only `000`; snapshot policies; inventario Pabbly (solo nombres/campos no secretos); revisar `leads.id`,`empleados.id`,`auth.users.id`,nulos,duplicados,`CHECK`,`UNIQUE`,triggers; staging no prod; dry-run transaccional + `ROLLBACK`.
1. Añadir tablas referencia + `leads.phone`,`classification_id`, nullable, sin NOT NULL/UNIQUE/check. Preservar `classification`.
2. `user_roles`,`empleados`,`leads` compatibilidad; `crm_is_admin`; no tocar roles/policies existentes; no asignar privilegios automáticos.
3. `interactions` append-only + historial + dedupe; no `UPDATE`/`DELETE`; no trigger silencioso; no convertir `last_contact`.
4. `appointments`,`tickets`, campañas/productos, identidades externas; no `CHECK` hasta valores existentes; `appointments.status` `Booked/Confirmed/Cancelled`,`tickets` proposal `Abierto/En seguimiento/Cerrado`, no forzar.
5. `channels`,`channel_accounts`,`conversations`,`messages`,`external_events`, sin secretos/Storage; sin integración externa.
6. Índices no destructivos + RLS policies nuevas con nombres únicos; **no `DROP`; no `DISABLE`; no `REVOKE`; no `FORCE`**. Activar RLS nuevas solo si policies aplicadas; verificar `000`.
7. Pabbly sandbox + read/write comparison antes de prod. Prod solo autorización separada. Rollback sin `DROP`: policy new disable feature app; `DROP` newly created objects solo en ventana autorizada, nunca `leads`,`empleados`,Auth,policies Pabbly,datos; columnas no se quitan en rollback rápido; no `down` automático. Backup restore separado.

## G. Pruebas necesarias

- Re-ejecutar read-only `000`, `npm run build`,`git diff --check`; no tests inventados; no prod.
- Staging `auth.users`,`empleados`,`leads`,RLS; `authenticated` vendedor/admin no autorizado; `anon`; `service_role` no browser; owner; no `user_metadata` escalation; no NULL leads; no `RETURNING`.
- Pabbly sandbox INSERT actual `leads`, clasificación UPDATE, Pabbly policy, no romper, no `empleado_id`, no duplicate `UNIQUE`.
- `leads.phone`,`external`,`campaign`,`product`,`classification`,`classification_id`; no overwrite `classification`.
- `interactions` `lead`,`empleado`,`type`,`occurred_at`,`recorded_at`,`previous`,`new`,`notes`,`origin`,`external_reference`, no overwrite, corrections `correction_of`, idempotency; no `last_contact` sustitution.
- `appointments` create/read/update,nullable,`start/end`,timezone,`Booked/Confirmed/Cancelled`,owner,`lead`,no external calendar,RLS; `tickets` no `deals`,no `ticket` commercial,RLS; no operation nonexistent.
- `channels/accounts`, multi-account,`conversations`,`messages`, real history, no secrets, no external send,`external_events` duplicate retry `UNIQUE`,`message`,`event`,`external_reference`, no n8n/Meta/email/Storage changes.
- UI no claims; empty/error/loading; pagination; no fake; no `service_role`.
