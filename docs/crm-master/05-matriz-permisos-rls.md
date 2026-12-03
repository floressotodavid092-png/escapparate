# 05 · Matriz de permisos, RLS y revisión de seguridad

> Documento de diseño. **No se amplía ningún permiso existente.** Todo lo marcado [P] es propuesta y requiere aprobación posterior (ver 10).

## 1. Roles

| Rol | Origen | Alcance |
|---|---|---|
| **Administrador** | `user_roles.role='admin'` [E-SQL] | Por organización (propuesto: `project_members`/membership). Hoy: global. |
| **Supervisor** | `supervisor` [E-SQL] | Proyectos autorizados |
| **Vendedor multiskill** | `vendedor` (rol por defecto si existe en `empleados`) [E-SQL] | Su cartera + prospectos disponibles con información limitada; puede actuar como SDR, closer u operativo según `opportunity_assignments` |
| **Practicante** | [P] nuevo | Solo cartera asignada, sin exportar, sin cambiar etapa a ganada/perdida, sin ver importes |
| **Operador de integraciones** | [P] nuevo | Gestiona conexiones, reintentos y conciliación; **sin acceso a datos de clientes** salvo identificadores técnicos |
| **Agente n8n** | `service_role` solo desde backend [E-SQL] | Hoy: acceso total omitiendo RLS. [P]: rol Postgres dedicado, solo RPC |

Anónimo (`anon`): sin acceso a ninguna tabla ni RPC del CRM.

## 2. Alcances de datos

| Alcance | Regla |
|---|---|
| Organización | Toda fila de negocio lleva `organization_id` (directo o por padre). Un usuario solo opera si es miembro. |
| Proyecto | Supervisor y vendedor acceden solo a proyectos donde son miembros. |
| Cartera | Vendedor: `assignments.empleado_id = auth.uid()` en cualquiera de sus roles. |
| Prospectos disponibles | Vendedor ve oportunidades sin responsable **en sus proyectos**, solo vía vista/RPC con columnas mínimas (empresa, sector, etapa; **sin correo/teléfono/notas**). Al reclamar (`crm_claim_lead`) obtiene el acceso completo. |
| Cruce entre organizaciones | Prohibido: ninguna política usa `OR` con una cláusula que ignore `organization_id`. |

## 3. Matriz CRUD por tabla y rol

C = crear · R = leer · U = actualizar · D = eliminar · — = sin acceso · (p) = propias/en su alcance · (m) = columnas mínimas · RPC = solo mediante función.
Ningún rol de aplicación tiene **D** sobre tablas históricas (se usa estado/baja lógica).

| Tabla | Admin | Supervisor | Vendedor | Practicante [P] | Op. integr. [P] | Agente n8n [P] |
|---|---|---|---|---|---|---|
| `organizations` | R,U | R (p) | R (p) | R (p) | R (p) | — |
| `projects` | C,R,U | R (p) | R (p) | R (p) | R (p) | R (p) RPC |
| `project_members` | C,R,U | R (p) | R (propio) | R (propio) | — | — |
| `user_roles` | R (RPC admin) | R propio | R propio | R propio | R propio | — |
| `empleados` | R (p) | R (p) | R propio + directorio (m) | R propio | — | — |
| `leads` | C,R,U (p) | C,R,U (p) | C, R,U (p) | R,U (p) | — | RPC |
| `prospect_companies` | C,R,U | C,R,U (p) | C, R,U (p) | R (p) | — | RPC |
| `contacts`, `contact_points` | C,R,U | C,R,U (p) | C,R,U (p) | R (p) | — | RPC |
| `opportunities` | C,R,U | C,R,U (p) | C,R,U (p) | R,U (p, sin ganada/perdida) | — | RPC |
| `opportunity_assignments` | RPC | RPC (p) | RPC (reclamar/traspasar propias) | — | — | — |
| `opportunity_touches` | C,R | C,R (p) | C,R (p) | C,R (p) | — | RPC (C) |
| `opportunity_stage_history` | R | R (p) | R (p) | R (p) | — | — |
| `opportunity_alerts` | C,R,U | C,R,U (p) | C,R,U (p) | C,R (p) | — | RPC |
| `journeys`, `journey_stages` | C,R,U | R | R | R | — | R |
| `products`, `campaigns`, `lead_classifications` | C,R,U | C,R,U | R | R | — | R |
| `opportunity_products`, `lead_products` | RPC | RPC (p) | RPC (p) | R (p) | — | RPC |
| `opportunity_valuations` | C,R,U | C,R,U (p) | R (p) | — | — | — |
| `contracts`, `contract_amounts` | C,R,U | C,R,U (p) | R (p) / RPC C | — | — | — |
| `sales` | RPC | RPC (p) | RPC (p) | — | — | — |
| `payments` | RPC | RPC (p) | R (p) | — | — | — |
| `stand_commitments` | C,R,U | C,R,U (p) | R,U (p) | R (p) | — | — |
| `interactions` | R (**sin U/D**, RPC C) | R,(RPC C) (p) | R, RPC C (p) | R, RPC C (p) | — | RPC C |
| `appointments`, `tickets` | RPC | RPC (p) | RPC (p) | RPC (p) | — | RPC |
| `channels` | R | R | R | R | R | R |
| `channel_accounts` | C,R,U | R | R (m) | — | C,R,U | — |
| `conversations`, `messages` | R (p) | R (p) | R (cartera) | R (cartera) | R metadatos | RPC (C) |
| `conversation_control` | RPC | RPC | RPC (tomar/liberar) | — | RPC | RPC (liberar/tomar) |
| `message_attachments` + Storage | R (URL firmada) | R (firmada, p) | R (firmada, cartera) | — | — | RPC (C) |
| `integration_connections` | C,R,U (sin secretos) | R | — | — | C,R,U | — |
| `external_identities` / `lead_external_identities` | R | R (p) | R (cartera) | — | R metadatos | RPC |
| `external_events` | R (resumen) | — | — | — | R,(reintento RPC) | RPC |
| `import_profiles` | C,R,U | C,R,U (p) | — | — | — | — |
| `import_batches`, `import_issues`, `import_row_results` | C,R | C,R (p) | — | — | — | — |
| `import_rows` (staging crudo) | R (restringido) | R (restringido, p) | — | — | — | — |
| `audit_log` | R | R (p, resumen) | — | — | R (técnico) | — |

## 4. Reglas de visibilidad por rol (resumen)

- **Vendedor:** consulta sus clientes completos y los prospectos disponibles con información limitada. Puede reclamar uno (con bloqueo de fila) y traspasar propios solo con motivo.
- **Admin/Supervisor:** distribuyen prospectos **dentro de proyectos autorizados**: asignación individual, por cantidad abierta (el `LIMIT` se aplica en servidor sobre el conjunto filtrado, independiente de la paginación visual) o a todos los filtrados; la RPC devuelve cuántos se asignaron y cuántos fueron omitidos por conflicto.
- **Importes y pagos:** solo admin/supervisor y el responsable de la oportunidad; practicante no los ve.
- **Datos personales de contacto:** columna enmascarada para prospectos disponibles.

## 5. Revisión de seguridad (hallazgos sobre el SQL local; el remoto no pudo verificarse)

| # | Tema | Hallazgo | Propuesta [P] |
|---|---|---|---|
| S-1 | **RLS en `leads` hoy** | Si 003 no se aplicó, `auth.uid() IS NOT NULL` da lectura y edición de todos los leads a cualquier usuario autenticado | Verificar con script 11; aprobar 003 (o su sucesor con organización) antes de importar datos reales |
| S-2 | **Rol por defecto** (D-2) | Estar en `empleados` ⇒ vendedor; el registro inserta en `empleados` desde el navegador | Alta controlada: rol explícito en `project_members`; sin fila ⇒ sin acceso. Deshabilitar el alta pública en Auth o exigir aprobación. Requiere aprobación (cambia comportamiento) |
| S-3 | **SECURITY DEFINER** | 002 define todas con `search_path = public, pg_temp` y referencias calificadas: patrón correcto. `crm_touch_updated_at` y `crm_interactions_immutable` no son DEFINER (correcto) | Mantener el patrón en funciones nuevas; añadir `ALTER DEFAULT PRIVILEGES … REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC` para esquema `public` |
| S-4 | **Grants** | 002 revoca y concede explícitamente por tabla y función (bien). Sin `ALTER DEFAULT PRIVILEGES`: lo creado después hereda los defaults de Supabase (ALL a anon/authenticated) | Aplicar default privileges + prueba automática "tabla nueva sin RLS = falla" |
| S-5 | **Acceso anónimo** | En 002: `anon` sin grants en tablas nuevas y sin EXECUTE. En `leads`/`empleados`: **[PENDIENTE]** (003 solo revoca TRUNCATE/REFERENCES/TRIGGER) | Verificar `role_table_grants` de `anon` en script 11 |
| S-6 | **service_role** | Omite RLS por diseño. 002 solo le concede EXECUTE sobre `crm_agent_*`, pero un cliente con la clave puede usar PostgREST sobre cualquier tabla con privilegios de tabla | Nunca en navegador (la `.env` actual solo tiene clave publicable). Para n8n: [P] rol dedicado con EXECUTE únicamente en RPC, o `service_role` solo en backend con IP restringida |
| S-7 | **Escalada de privilegios** | (a) `user_roles` sin INSERT/UPDATE para authenticated (correcto). (b) `crm_assign_lead` permite que un vendedor traspase un lead propio a cualquiera (D-4). (c) `crm_agent_ingest_lead` acepta `p_owner_empleado_id` arbitrario (solo service_role) | Limitar traspaso del vendedor a su proyecto; validar pertenencia del destino |
| S-8 | **Concurrencia** | `crm_apply_interaction` hace `SELECT … FOR UPDATE` (correcto). `crm_claim_lead` y `crm_assign_leads_bulk` son remotos y no se vieron | Exigir `FOR UPDATE SKIP LOCKED` y asignación condicional (`WHERE responsable IS NULL`); prueba con dos sesiones |
| S-9 | **Inmutabilidad** | Trigger bloquea UPDATE/DELETE (incluso a roles privilegiados salvo desactivación). TRUNCATE no se bloquea por trigger; se mitiga por REVOKE | Añadir trigger `BEFORE TRUNCATE` y aplicar el patrón a `opportunity_touches`, `opportunity_stage_history`, `audit_log`, `payments` |
| S-10 | **Adjuntos** | Bucket y políticas sin definir; la convención de ruta no existe | Ruta `org/{org_id}/proj/{proj_id}/conv/{conversation_id}/{uuid}`; política Storage que une `storage.objects.name` con `message_attachments` y con RLS de la conversación; URL firmadas de vida corta; tamaño y MIME limitados |
| S-11 | **Exportaciones** | `exportLeads` descarga hasta 5 000 filas en el navegador respetando RLS | Mantener, añadir: solo admin/supervisor, registro en `audit_log`, sin columnas de contacto para practicante, límite configurable |
| S-12 | **Agente IA** | `crm_agent_*` resuelve identidad del vendedor por `seller_identities` y no por texto (correcto). Un gestor ve todo (D-9). No hay límite de tasa ni lista de operaciones por rol | Acotar al proyecto de la conexión; el agente solo ve el último 4 del teléfono; validar que `crm_agent_register` no cambie responsable; registrar `origin='ai_agent'` y `handled_by` |
| S-13 | **Cruce entre organizaciones** | No existe `organization_id` (D-3, D-8) | Añadir y exigirlo en cada política; prueba de aislamiento con dos organizaciones ficticias |
| S-14 | **PII en eventos** | `external_events.payload` guarda el contenido completo (D-7) | Retención (p. ej. 90 días), redacción de PII al marcar `processed` |
| S-15 | **Realtime** | `messages` y `conversations` en `supabase_realtime`; respeta RLS | Validar con usuarios de dos organizaciones |
| S-16 | **Secretos** | `.env` versionado con clave publicable (D-10) | Añadir `.env` a `.gitignore`; si algún día se versionó otra clave, rotarla (no verificado) |

## 6. Plantilla de política (propuesta, no ejecutada)

```
-- SELECT en oportunidades
USING ( is_member(organization_id, project_id)
        AND ( has_project_role(project_id, ARRAY['admin','supervisor'])
              OR EXISTS (SELECT 1 FROM opportunity_assignments a
                         WHERE a.opportunity_id = opportunities.id
                           AND a.is_current AND a.empleado_id = auth.uid()) ) )
```

`is_member` y `has_project_role` serían `SECURITY DEFINER STABLE`, `search_path` fijo y `EXECUTE` solo a `authenticated`. Las políticas de `contacts`, `touches`, `contracts`… se derivan del padre `opportunities` o `prospect_companies`.

## 7. Pruebas de permisos mínimas (se detallan en 09)
Aislamiento entre dos organizaciones; vendedor A no ve cartera de vendedor B; prospecto disponible sin PII; practicante sin importes; anon sin acceso; `service_role` fuera del navegador; claim concurrente; inmutabilidad (UPDATE/DELETE/TRUNCATE) de historial; exportación auditada; URL firmada de adjunto de otra organización denegada.
