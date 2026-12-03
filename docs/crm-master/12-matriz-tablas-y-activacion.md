# 12 · Matriz de tablas, verificación y activación (CRM Maestro)

Migraciones: `docs/supabase/005-crm-maestro-migracion.sql` (aditiva, 1 transacción, idempotente) · `006-depuracion-redundantes-PENDIENTE.sql` (destructiva, con guardas) · `007-reversion-005.sql`.
**Nada se ejecutó en Supabase.** Verificado solo en un PostgreSQL local en memoria (PGlite): 005 sobre esquema nuevo, 005 sobre 002, re-ejecución, 006, y 80 comprobaciones funcionales (permisos, asignación, importación del Excel real, Pabbly, integraciones). Sin datos persistentes.

## 1. Consolidaciones (justificación)

| Concepto | Tabla(s) final | Por qué no es una tabla aparte |
|---|---|---|
| Organización y empresa contratante | `organizations` | Un tenant puede ser ESCAPPARATE o una contratante (p. ej. Lucerna); mismo ciclo de vida |
| Proyecto comercial | `projects` (+`journeys`, `journey_stages`) | Foro ESG, EQUIO, TRAZ… cada uno con su journey |
| Empresa prospecto / contacto | `prospect_companies`, `contacts`, `contact_points` | N contactos por empresa; varios correos/teléfonos |
| Oportunidad | `opportunities` | Fila del Excel; producto opcional (`opportunity_products`) |
| Responsables (origen, SDR, closer, operativo) | `opportunity_assignments` + `opportunities.origin_owner_*` (inmutable) | Historial de asignaciones; el origen nunca cambia |
| Historial comercial (toques, hitos, notas, cambios, citas, contratos, pagos) | **`interactions` (única, append-only)** | Sustituye los 7 bloques de toques y semanas del Excel |
| Etapa / temperatura / alerta / contacto / contrato / pago | etapa=`opportunities.journey_stage_id`; temperatura=derivada (+override); alertas auto=derivadas, manuales=`opportunity_alerts`; resultado=`interactions.response_outcome`; contrato=`contracts`; pago=`payments` | Cada estado tiene su fuente; nada duplicado |
| Dinero | `opportunity_valuations` (proyectado / referencia), `contracts` (pactado), `payments` (recibido) | Cuatro conceptos separados; el catálogo no cuenta como venta |
| Chat | `conversations` (+control humano/bot, responsable), `messages` (+`handled_by`, borradores) | Sin tabla de “control” aparte |
| Catálogos | `catalogs` (medios, resultados, estados de decisión, tamaños de stand, motivos) | Una tabla en vez de N tablas pequeñas |
| Importación | `import_profiles`, `import_batches`, `import_rows` (crudo restringido + resultado por fila), `import_issues` | Staging, reintento y conciliación |
| Integraciones | `integration_connections`, `external_identities`, `external_events` (+lease), `channel_accounts` | Sin secretos (solo referencia) |

## 2. Matriz de tablas

| Estado | Tablas | Dependencias / notas |
|---|---|---|
| **Conservadas sin cambio** | `empleados`, `auth.users`, `products` (9 oficiales) | Productos: +`organization_id`, `kind`; datos intactos |
| **Conservadas y ampliadas** | `leads` (bandeja Pabbly; +`opportunity_id`; trigger seguro), `interactions`, `appointments`, `tickets`, `conversations`, `messages`, `message_attachments`, `channels`, `channel_accounts`, `campaigns`, `campaign_products`, `seller_identities`, `external_events` | NOT NULL relajados (`lead_id`, `empleado_id`, `occurred_at`); CHECK de `interactions` reemplazados; **todas sus políticas RLS se reemplazan** |
| **Nuevas (27)** | `organizations`, `projects`, `memberships`, `catalogs`, `journeys`, `journey_stages`, `prospect_companies`, `contacts`, `contact_points`, `opportunities`, `opportunity_contacts`, `opportunity_assignments`, `opportunity_stage_history`, `opportunity_alerts`, `opportunity_products`, `opportunity_valuations`, `contracts`, `payments`, `stand_commitments`, `integration_connections`, `external_identities`, `import_profiles`, `import_batches`, `import_rows`, `import_issues`, `audit_log` + vista `v_opportunities` | Sin dependencias circulares; FK `restrict` |
| **Sustituidas / a eliminar (006)** | `lead_products`→`opportunity_products`; `lead_campaigns`→`opportunities.campaign_id`; `lead_classifications`→`catalogs`; `lead_external_identities`→`external_identities`; `sales`→`contracts`+`payments`; `user_roles`→`memberships`; `project_members` (si existe)→`memberships` | 006 aborta si tienen filas, si no hay admin en `memberships` o si falta alguna membresía |
| **Columnas a eliminar (006)** | `interactions.previous_*/new_*/appointment_id/ticket_id/campaign_id/product_id`, `appointments.product_id/campaign_id`, `leads.last_interaction_at` | Solo con `interactions` vacía |
| **Funciones heredadas a eliminar (006)** | 25 RPC `crm_*` de 002 y las remotas (`crm_import_leads`, `crm_claim_lead`, `crm_assign_leads_bulk`, `crm_update_product_stage`, `crm_register_sale`…) | Reemplazadas por `crm_search/assign/claim/set_stage/register_touch/import_*/agent_*` |
| **Páginas eliminadas** | 25 plantillas Rapport sin función (actividad, tareas, empresas, deals, equipo, ajustes, reportes estáticos, etc.) y `crm-api.js`, `crm-leads-tools.js`, `crm-opportunities.js`, `crm-interaction-modal.js` | Recuperables con git |

## 3. Seguridad aplicada en 005
- Sin membresía explícita = sin acceso (se elimina el rol `vendedor` implícito). Solo se migran roles existentes de `user_roles`.
- RLS en todas las tablas; políticas de tablas reutilizadas reemplazadas (antes usaban roles globales sin organización). `seller_identities` y `external_events` no accesibles para vendedores.
- Vendedor: solo su cartera y prospectos disponibles con datos limitados (sin correo, teléfono ni notas). Practicante: sin importes.
- `SECURITY DEFINER` con `search_path` fijo; `REVOKE` explícito; agente (`crm_agent_*`) solo `service_role`; privilegios por defecto revocados para objetos futuros.
- Historial inmutable (UPDATE/DELETE/TRUNCATE); responsable de origen inmutable; asignación con bloqueo `SKIP LOCKED`, idempotente y por cantidad abierta independiente de la paginación.
- Pabbly: `leads` conserva INSERT; el trigger crea empresa/contacto/oportunidad **sin poder fallar** el alta (solo si existe una conexión `pabbly` habilitada).
- Storage: política de SELECT para `chat-attachments` (si el rol lo permite); ruta recomendada `org/{org}/proj/{proj}/conv/{conv}/{uuid}`.

## 4. Activación (en este orden)
1. Respaldo verificado + ensayo en staging restaurado desde el respaldo.
2. Ejecutar `11-inspeccion-supabase-readonly.sql`; revisar que `organizations`/`projects`/`project_members` no existan con otra estructura (005 aborta si es incompatible).
3. Editar `v_bootstrap_admin` en 005 solo si no hay admin activo en `user_roles`. Ejecutar **005**.
4. En Administración → Equipo: autorizar a Alma, Hannia, Ezaú, Leslie y Rubí con rol y habilidades; registrar alias del Excel (nombre → persona). Solo se asignan personas con identidad verificada.
5. Administración → Integraciones: crear conexión **Pabbly** (habilitada) para el proyecto Foro ESG; probar un alta de lead; crear conexión **Vambe – Foro ESG** (borrador) con responsable de origen “Hannia”, que se vincula al usuario cuando exista.
6. Desplegar el frontend (`npm run build`). Hasta aplicar 005, las páginas muestran “Migración pendiente” (no consultan tablas).
7. Importar el Excel desde Clientes → Importar (vista previa, incidencias, confirmación). 
8. Cuando el CRM nuevo esté verificado y sin necesidad de reversión: autorizar y ejecutar **006**.

## 5. Bloqueos reales
- Sin acceso al esquema remoto: no se verificó qué tablas/funciones/políticas existen realmente (21 tablas originales; si ya existen `organizations`/`projects`/`project_members`).
- Se desconoce con qué credencial escribe Pabbly. Si usa un JWT de empleado, las políticas de lectura/edición de `leads` pasan a “solo filas propias”; probar en staging.
- Vambe, TRAZ, WhatsApp/Meta, correo y n8n **no están conectados**: no hay endpoints, credenciales ni workflows en el repo; el chat solo muestra conversaciones que la integración ingiera mediante `crm_agent_ingest_message`. El envío al canal está en cola hasta que exista el flujo.
- Capacidades reales de la API de Vambe (historial, webhooks, límites) por verificar con su documentación.
- Fecha de `Hannia` como usuario: no existe cuenta; queda como etiqueta de origen.
- El Excel “(1)” mencionado no se encontró; se usó `Downloads/Nuevo CRM_Maestro_ESG_Consolidado.xlsm`.
- Metas por proyecto: se guardan en `projects.goals` (JSON simple); falta definir metas de negocio.
- Las 12 filas del Excel sin empresa y el ID `CRM-0604` repetido se reportan como incidencias, no se importan.
