-- ESCAPPARATE / desetcjpcqpgmdenqmxh
-- PROPUESTA DE INSPECCIÓN: EXCLUSIVAMENTE LECTURA. No ejecutar migración.
-- No imprime secretos, no modifica datos, no cambia RLS.

-- 1. Tablas y vistas reales.
SELECT table_schema, table_name, table_type
FROM information_schema.tables
WHERE table_schema IN ('public','auth','storage')
ORDER BY table_schema, table_name;

-- 2. Columnas reales, tipos, nullability, defaults.
SELECT table_schema, table_name, ordinal_position, column_name,
       data_type, udt_schema, udt_name, character_maximum_length,
       numeric_precision, numeric_scale, is_nullable, column_default,
       is_generated, generation_expression, identity_generation
FROM information_schema.columns
WHERE table_schema IN ('public','auth','storage')
ORDER BY table_schema, table_name, ordinal_position;

-- 3. Constraints reales (PK/FK/CHECK/UNIQUE/EXCLUDE/NOT NULL).
SELECT n.nspname AS schema_name, c.relname AS table_name,
       con.conname AS constraint_name, con.contype AS constraint_type,
       pg_get_constraintdef(con.oid, true) AS definition,
       con.convalidated AS validated, con.condeferrable, con.condeferred
FROM pg_constraint con
JOIN pg_class c ON c.oid = con.conrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname IN ('public','auth','storage')
ORDER BY n.nspname, c.relname, con.conname;

-- 4. Foreign keys estructuradas y reglas referential actions.
SELECT tc.table_schema, tc.table_name, tc.constraint_name,
       kcu.column_name, kcu.ordinal_position,
       ccu.table_schema AS referenced_schema,
       ccu.table_name AS referenced_table,
       ccu.column_name AS referenced_column,
       rc.update_rule, rc.delete_rule, rc.match_option
FROM information_schema.table_constraints tc
JOIN information_schema.key_column_usage kcu
  ON kcu.constraint_schema = tc.constraint_schema
 AND kcu.constraint_name = tc.constraint_name
JOIN information_schema.referential_constraints rc
  ON rc.constraint_schema = tc.constraint_schema
 AND rc.constraint_name = tc.constraint_name
JOIN information_schema.constraint_column_usage ccu
  ON ccu.constraint_schema = rc.unique_constraint_schema
 AND ccu.constraint_name = rc.unique_constraint_name
WHERE tc.constraint_type = 'FOREIGN KEY'
  AND tc.table_schema IN ('public','auth','storage')
ORDER BY tc.table_schema, tc.table_name, tc.constraint_name, kcu.ordinal_position;

-- 5. Índices reales, incluidos únicos/partial/index expressions.
SELECT schemaname, tablename, indexname, indexdef
FROM pg_indexes
WHERE schemaname IN ('public','auth','storage')
ORDER BY schemaname, tablename, indexname;

-- 6. Triggers reales (no incluye internal triggers de sistema).
SELECT n.nspname AS schema_name, c.relname AS table_name,
       t.tgname AS trigger_name, pg_get_triggerdef(t.oid, true) AS definition,
       t.tgenabled, p.oid::regprocedure::text AS function_name
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
JOIN pg_proc p ON p.oid = t.tgfoid
WHERE NOT t.tgisinternal AND n.nspname IN ('public','auth','storage')
ORDER BY n.nspname, c.relname, t.tgname;

-- 7. Funciones reales y seguridad (sin imprimir credenciales; revisar `prosrc` manualmente).
SELECT n.nspname AS schema_name, p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_arguments(p.oid) AS arguments,
       pg_get_function_result(p.oid) AS result_type,
       p.prosecdef AS security_definer, p.provolatile, p.proisstrict,
       p.prokind, p.proacl, array_to_string(p.proconfig, ',') AS config,
       pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname IN ('public','auth','storage','extensions')
ORDER BY n.nspname, p.proname, pg_get_function_identity_arguments(p.oid);

-- 8. RLS real y policies completas. No se infiere protección por existencia de RLS.
SELECT schemaname, tablename, policyname, permissive, roles, cmd,
       qual AS using_expression, with_check AS with_check_expression
FROM pg_policies
WHERE schemaname IN ('public','auth','storage')
ORDER BY schemaname, tablename, policyname;

SELECT n.nspname AS schema_name, c.relname AS table_name,
       c.relrowsecurity AS row_level_security_enabled,
       c.relforcerowsecurity AS force_row_level_security,
       c.relowner::regrole::text AS table_owner
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname IN ('public','auth','storage') AND c.relkind IN ('r','p','v','m')
ORDER BY n.nspname, c.relname;

-- 9. Privilegios por tabla, columna, rutina, esquemas y defaults. No incluye valores secretos.
SELECT table_schema, table_name, grantee, privilege_type, is_grantable
FROM information_schema.role_table_grants
WHERE table_schema IN ('public','auth','storage')
ORDER BY table_schema, table_name, grantee, privilege_type;

SELECT table_schema, table_name, column_name, grantee, privilege_type, is_grantable
FROM information_schema.role_column_grants
WHERE table_schema IN ('public','auth','storage')
ORDER BY table_schema, table_name, column_name, grantee, privilege_type;

SELECT routine_schema, routine_name, grantee, privilege_type, is_grantable
FROM information_schema.routine_privileges
WHERE routine_schema IN ('public','auth','storage','extensions')
ORDER BY routine_schema, routine_name, grantee, privilege_type;

SELECT nspname AS schema_name, nspowner::regrole::text AS owner,
       nspacl AS schema_acl
FROM pg_namespace
WHERE nspname IN ('public','auth','storage','extensions')
ORDER BY nspname;

SELECT role_name, role_type, privilege_type
FROM (
  SELECT 'public'::name AS role_name, 'PUBLIC'::text AS role_type,
         'schema'::text AS privilege_type
  WHERE has_schema_privilege('public', 'USAGE')
) AS schema_check;

SELECT defaclnamespace::regnamespace::text AS schema_name,
       defaclrole::regrole::text AS default_owner,
       defaclobjtype, defaclacl
FROM pg_default_acl
ORDER BY schema_name, default_owner, defaclobjtype;

-- 10. Roles y memberships (solo nombres/atributos, no contraseñas).
SELECT rolname, rolsuper, rolinherit, rolcreaterole, rolcreatedb,
       rolcanlogin, rolreplication, rolbypassrls
FROM pg_roles
ORDER BY rolname;

SELECT r.rolname AS member, g.rolname AS granted_role, am.admin_option
FROM pg_auth_members am
JOIN pg_roles r ON r.oid = am.member
JOIN pg_roles g ON g.oid = am.roleid
ORDER BY r.rolname, g.rolname;

-- 11. Auth.users real (mínimo necesario; no SELECT * ni secretos/tokens).
SELECT id, email, created_at, last_sign_in_at,
       raw_app_meta_data, raw_user_meta_data
FROM auth.users
ORDER BY created_at
LIMIT 100;

-- 12. Storage buckets/policies ya incluidas; no listar objetos/archivos ni credenciales.
SELECT id, name, public, file_size_limit, allowed_mime_types, created_at, updated_at
FROM storage.buckets
ORDER BY name;

-- 13. Calidad/incompatibilidades antes de cualquier ampliación (read-only).
SELECT 'leads' AS table_name, count(*) AS total,
       count(*) FILTER (WHERE id IS NULL) AS null_id,
       count(*) FILTER (WHERE empleado_id IS NULL) AS null_empleado_id,
       count(*) FILTER (WHERE created_at IS NULL) AS null_created_at,
       count(*) FILTER (WHERE email IS NULL OR trim(email) = '') AS empty_email
FROM public.leads;

SELECT 'empleados' AS table_name, count(*) AS total,
       count(*) FILTER (WHERE id IS NULL) AS null_id,
       count(*) FILTER (WHERE nombre IS NULL OR trim(nombre) = '') AS empty_nombre,
       count(*) FILTER (WHERE correo IS NULL OR trim(correo) = '') AS empty_correo
FROM public.empleados;

-- Cuentas de correo duplicadas antes de proponer UNIQUE (no normalizar aquí).
SELECT lower(trim(email)) AS normalized_email, count(*) AS duplicates
FROM public.leads
WHERE email IS NOT NULL AND trim(email) <> ''
GROUP BY lower(trim(email))
HAVING count(*) > 1
ORDER BY duplicates DESC, normalized_email;
