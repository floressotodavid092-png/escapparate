# Ejecución manual — NO EJECUTADO

Proyecto exclusivo `escapparate`, `desetcjpcqpgmdenqmxh`. No otro proyecto. No copiar secretos. No `service_role`. No `DROP`,`DELETE`,`TRUNCATE`,`ALTER...DROP`,`DISABLE RLS`,`REVOKE`,`ALTER POLICY`,`FORCE RLS`, no migración automática, no producción sin aprobación, no Docker, no deploy.

## 1. Read-only primero

1. Backup recuperable + verificar restauración; `pg_dump` schema/data externo, no imprimir valores. Verificar permisos admin SQL Editor. No `pg_dump` público en navegador.
2. En **escapparate → SQL Editor**, copiar y ejecutar solo `docs/supabase/000-read-only-inspection.sql`. No editar policies. No ejecutar `001` en esta fase.
3. Guardar salida fuera de Git/no imprimir secretos. Revisar `leads`,`empleados`,`auth.users`,`storage`,`public`,`extensions`; `table_schema/table_name`,`column`,`data_type`,`udt`,`is_nullable`,`column_default`,`identity`,`generated`,PK/FK/`CHECK`/`UNIQUE`/`EXCLUDE`,`NOT NULL`,`index`,`trigger`,`function`,`SECURITY DEFINER`,`proacl`,`pg_policies`,`USING`,`WITH CHECK`,`cmd`,`roles`,`pg_roles`,`pg_auth_members`,`role_table_grants`,`role_column_grants`,`routine_privileges`,`pg_default_acl`,`rowsecurity`,`forcerowsecurity`.
4. `leads.id`,`empleados.id`,`auth.users.id` real type: reemplazar `uuid` propuesto. FK referenced type exact. `empleado_id` real. `created_at`,`last_contact`,`classification`,`source`,`call_notes`,`notes`,`last_spoken_by`,`sale_closed_by`,`numero_empleado`,`nombre`,`correo`,`name`,`company`,`email`.
5. Verificar `CHECK`,`UNIQUE`,`NOT NULL`,`DEFAULT`,`FK`,`INDEX`, trigger names `leads_classification_id_fkey`,`interactions_appointment_fkey`,`interactions_*`,`crm_is_admin`,`crm_*`,`leads_classification`,`leads_*`,`appointments`,`tickets`,`channels`,`conversations`,`messages`,`external_events`,`user_roles`,`empleados`,`auth`,`storage`. Si colisión no ejecutar.
6. **Pabbly**: inspección no accesible. No proporcionar tokens. Listar nombres campos que Pabbly envía hoy `leads`, operación INSERT/UPDATE, `service_role` o policy externa, `source`,`classification`,`empleado_id`,`last_contact`,`call_notes`,`notes`,`name`,`company`,`email`,`last_spoken_by`,`sale_closed_by`,`created_at`,`id`. No cambiar contrato. No `NOT NULL`,`UNIQUE`,`CHECK`, trigger incompatible. Sandbox Pabbly prueba.
7. RLS/policies existentes preservadas. Policies son `OR`; policy nueva no restringe accidentalmente existente, policy permisiva existente puede ampliar. `service_role`/external no se infiere. No `REVOKE`; no policy `anon`.
8. No `user_metadata`,`raw_user_meta_data`,`raw_app_meta_data`,`app_metadata`,`role`,`rol`,`admin`,`empleados.role`,`empleados.rol`,`numero_empleado` como privilegio. `user_roles` server-side + `crm_is_admin`, no autoasignación.
9. Verificar `RETURNING`, `INSERT`,`UPDATE`,`SELECT`, `service_role`, `empleado`, `authenticated`, RLS `WITH CHECK`. `contacts-form .select.single` exige `RETURNING`. No policy nueva romper `Pabbly`. No `CREATE OR REPLACE` existente sin revisar.
10. Storage real + policies + signed URL no publica. no n8n/Meta/correo.

## 2. `001` staging

Copiar `docs/supabase/001-proposed-not-approved.sql`. **No lista ejecutable lista**: comentario `NOT FOR EXECUTION`, supuesto `uuid`, comentarios no SQL conditional para todos. Ejecutar por secciones solo tras ajuste + revisión, no `supabase db push`, no `supabase migration up`, no `psql` automático.

Supabase SQL Editor staging/local; transacción dry-run `BEGIN; ...ROLLBACK;`, revisar `NOTICE`,`ERROR`; no `COMMIT`. No `DROP`. `CREATE TABLE IF NOT EXISTS`,`ADD COLUMN IF NOT EXISTS`,`CREATE INDEX IF NOT EXISTS`,`CREATE UNIQUE INDEX IF NOT EXISTS`,`DO` policy checks no implica schema actual. No `GRANT`/`REVOKE` no. No datos no verificados. Crear `user_roles` admin manual externo, no registro real.
Orden `leads`,`empleados`,`commercial_classifications`,`campaigns`,`products`,`interactions`,`appointments`,`tickets`,`channels`,`channel_accounts`,`conversations`,`messages`,`external_events`, FK hijas, índices, `crm_is_admin`, RLS. Re-ejecutar `000`, no probar producción. No `INSERT` comercial.

## 3. Producción autorizada

Solo tras read-only + backup + staging + aprobación específica + proyecto id + diff. Ventana, no cambiar proyecto. No ejecutar `000` con datos privados mostrando valores. Re-run `000`,`npm run build`,`git diff --check`, Pabbly sandbox, tests `docs/supabase-mvp-proposal.md`. No n8n conexión, no `CONTRATO` endpoint.

## Reversión

No `DROP` automático. `pg_policies` backup; no `DROP POLICY`,`REVOKE`,`DISABLE RLS`. Deshabilitar uso app. `DROP` nueva tabla/columna solo autorización separada + no consumidores + backup + `DROP POLICY` nueva + función nueva + FK + índice; no `leads`,`empleados`,Auth,Pabbly. No restaurar schema sin respaldo. No borrar historial. No producción rollback `DROP` rápido. `COMMENT` no rollback. `CHECK`/`UNIQUE`/`NOT NULL` solo validar; no `ALTER TYPE`. `DROP CONSTRAINT` nuevo no existente. No `service`.
