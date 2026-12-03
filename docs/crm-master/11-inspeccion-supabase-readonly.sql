-- ============================================================================
-- ESCAPPARATE CRM · 11-inspeccion-supabase-readonly.sql
-- EXCLUSIVAMENTE LECTURA. Para ejecución MANUAL en Supabase SQL Editor (proyecto escapparate).
-- No contiene INSERT/UPDATE/DELETE/DDL. No devuelve datos de clientes (solo estructura y conteos).
-- No devuelve secretos. Guardar el resultado FUERA de Git.
-- Ejecutar cada bloque por separado (cada SELECT produce una hoja de resultados).
-- Complementa y reemplaza para esta fase a docs/supabase/000-read-only-inspection.sql.
-- ============================================================================
-- Nota: no se abre transacción a propósito; si un SELECT falla (p. ej. una tabla inexistente en 20/21),
-- los demás bloques siguen siendo ejecutables por separado. Si el editor lo permite, conéctate con un rol de solo lectura.

-- 00. Contexto (versión y rol; sin secretos)
select current_database() as db, current_user as rol, version() as version, now() as ahora;

-- 01. Tablas, vistas y vistas materializadas por esquema relevante
select n.nspname as schema, c.relname as objeto,
       case c.relkind when 'r' then 'table' when 'v' then 'view' when 'm' then 'matview'
                      when 'p' then 'partitioned' when 'f' then 'foreign' end as tipo,
       c.relrowsecurity as rls_activo, c.relforcerowsecurity as rls_forzado,
       c.reltuples::bigint as filas_estimadas
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where c.relkind in ('r','v','m','p','f')
  and n.nspname in ('public','storage','auth')
order by 1, 2;

-- 02. Columnas, tipos, nulabilidad, valores predeterminados
select table_schema, table_name, ordinal_position, column_name, data_type, udt_name,
       character_maximum_length, numeric_precision, numeric_scale, is_nullable, column_default,
       is_generated, generation_expression, is_identity
from information_schema.columns
where table_schema in ('public','storage') or (table_schema = 'auth' and table_name = 'users')
order by table_schema, table_name, ordinal_position;

-- 03. Restricciones: PK, FK, UNIQUE, CHECK, EXCLUDE (con definición)
select n.nspname as schema, c.relname as tabla, k.conname as restriccion,
       case k.contype when 'p' then 'PRIMARY KEY' when 'f' then 'FOREIGN KEY' when 'u' then 'UNIQUE'
                      when 'c' then 'CHECK' when 'x' then 'EXCLUDE' end as tipo,
       pg_get_constraintdef(k.oid, true) as definicion, k.convalidated as validada
from pg_constraint k
join pg_class c on c.oid = k.conrelid
join pg_namespace n on n.oid = c.relnamespace
where n.nspname in ('public','storage')
order by 1, 2, 4, 3;

-- 04. Índices
select schemaname, tablename, indexname, indexdef
from pg_indexes
where schemaname in ('public','storage')
order by 1, 2, 3;

-- 05. Triggers (no internos), con función y habilitación
select n.nspname as schema, c.relname as tabla, t.tgname as trigger,
       case t.tgenabled when 'O' then 'enabled' when 'D' then 'disabled' when 'R' then 'replica' when 'A' then 'always' end as estado,
       pg_get_triggerdef(t.oid, true) as definicion
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where not t.tgisinternal and n.nspname in ('public','storage','auth')
order by 1, 2, 3;

-- 06. Funciones del esquema public: firma, seguridad, search_path, propietario, ACL
select p.oid::regprocedure as firma,
       pg_get_function_result(p.oid) as retorna,
       l.lanname as lenguaje,
       p.prosecdef as security_definer,
       p.provolatile as volatilidad,
       p.proconfig as config_funcion,            -- aquí aparece search_path si está fijado
       pg_get_userbyid(p.proowner) as propietario,
       p.proacl as acl_execute
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
join pg_language l on l.oid = p.prolang
where n.nspname = 'public' and p.prokind = 'f'
order by 1;

-- 07. SECURITY DEFINER sin search_path fijo (riesgo)
select p.oid::regprocedure as firma, pg_get_userbyid(p.proowner) as propietario
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.prosecdef
  and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) cfg where cfg like 'search_path=%')
order by 1;

-- 08. Funciones ejecutables por PUBLIC / anon / authenticated / service_role
select p.oid::regprocedure as firma,
       has_function_privilege('anon', p.oid, 'EXECUTE')          as anon,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated,
       has_function_privilege('service_role', p.oid, 'EXECUTE')  as service_role
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.prokind = 'f'
order by 1;

-- 09. Código fuente de las funciones crm_* y de las que usa el frontend (para contrastar con docs/supabase/002)
--     (código de funciones, no datos)
select p.oid::regprocedure as firma, pg_get_functiondef(p.oid) as definicion
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and (p.proname like 'crm\_%' escape '\' or p.proname in ('handle_new_user'))
order by 1;

-- 10. Políticas RLS (USING y WITH CHECK)
select schemaname, tablename, policyname, permissive, roles, cmd, qual as using_expr, with_check as with_check_expr
from pg_policies
where schemaname in ('public','storage')
order by schemaname, tablename, cmd, policyname;

-- 11. Tablas de public SIN RLS o con RLS sin políticas
select c.relname as tabla, c.relrowsecurity as rls_activo,
       (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname) as n_politicas
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind in ('r','p')
  and (not c.relrowsecurity
       or not exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname))
order by 1;

-- 12. Privilegios de tabla por rol (efectivos, desde information_schema)
select table_schema, table_name, grantee, string_agg(privilege_type, ', ' order by privilege_type) as privilegios
from information_schema.role_table_grants
where table_schema in ('public','storage')
  and grantee in ('anon','authenticated','service_role','PUBLIC')
group by 1, 2, 3
order by 1, 2, 3;

-- 13. Privilegios por columna (si existen)
select table_schema, table_name, column_name, grantee, privilege_type
from information_schema.role_column_grants
where table_schema = 'public' and grantee in ('anon','authenticated','service_role','PUBLIC')
  and column_name not in ('id')
order by 1, 2, 3, 4;

-- 14. Privilegios por defecto (afectan objetos futuros)
select pg_get_userbyid(d.defaclrole) as rol_creador, n.nspname as schema,
       d.defaclobjtype as tipo_objeto, d.defaclacl as acl
from pg_default_acl d left join pg_namespace n on n.oid = d.defaclnamespace
order by 1, 2, 3;

-- 15. Roles y membresías relevantes (sin contraseñas)
select r.rolname, r.rolsuper, r.rolcreaterole, r.rolcreatedb, r.rolcanlogin, r.rolbypassrls
from pg_roles r
where r.rolname in ('anon','authenticated','service_role','authenticator','postgres','supabase_admin','dashboard_user')
   or r.rolname !~ '^(pg_|supabase_|pgbouncer|cli_login)'
order by 1;

-- 16. Storage: buckets (sin URL firmadas ni secretos) y sus políticas
select id, name, public as es_publico, file_size_limit, allowed_mime_types, created_at
from storage.buckets order by name;
select policyname, cmd, roles, qual as using_expr, with_check as with_check_expr
from pg_policies where schemaname = 'storage' order by tablename, policyname;
-- Conteo de objetos por bucket (solo números)
select bucket_id, count(*) as objetos from storage.objects group by 1 order by 1;

-- 17. Realtime: tablas publicadas
select pubname, schemaname, tablename from pg_publication_tables order by 1, 2, 3;

-- 18. Extensiones instaladas
select extname, extversion from pg_extension order by 1;

-- 19. Dependencias de vistas y funciones sobre tablas del CRM
select distinct cl.relname as objeto_dependiente, cl.relkind, ref.relname as depende_de
from pg_depend d
join pg_rewrite rw on rw.oid = d.objid
join pg_class cl on cl.oid = rw.ev_class
join pg_class ref on ref.oid = d.refobjid
join pg_namespace n on n.oid = cl.relnamespace
where n.nspname = 'public' and cl.oid <> ref.oid and ref.relkind in ('r','v','m')
order by 1, 3;

-- 20. Conteos (solo números; sin datos personales)
--     Si alguna tabla no existe, ese SELECT fallará: ejecutarlo por separado o ignorar el error.
select 'leads' as tabla, count(*) as filas from public.leads
union all select 'empleados', count(*) from public.empleados;

-- 21. Perfil del posible lote DEMO: distribución de leads por fecha de creación y responsable nulo/no nulo
--     (sin nombres, correos ni teléfonos). Sirve para decidir un criterio de marcado del lote DEMO.
select date_trunc('day', created_at)::date as dia, count(*) as filas,
       count(*) filter (where empleado_id is null) as sin_responsable,
       count(distinct empleado_id) as responsables_distintos
from public.leads group by 1 order by 1 desc limit 60;

-- 22. Existencia de columnas que el frontend espera (devuelve las que FALTAN)
with esperado(tabla, columna) as (values
  ('leads','phone'),('leads','last_interaction_at'),('leads','classification'),('leads','empleado_id'),
  ('lead_products','stage'),('lead_products','next_followup_at'),('lead_products','estimated_value'),
  ('lead_products','currency'),('lead_products','lost_reason'),('lead_products','updated_at'),
  ('products','code'),('products','price'),('products','currency'),('products','business_line'),('products','commercial_status'),
  ('sales','lead_id'),('sales','product_id'),('sales','campaign_id'),('sales','status'),('sales','total_amount'),
  ('sales','currency'),('sales','quantity'),('sales','unit_price'),('sales','seller_id'),('sales','recorded_by'),
  ('sales','sold_at'),('sales','cancelled_at'),('sales','cancellation_reason'),
  ('campaign_products','campaign_id'),('campaign_products','product_id'))
select e.tabla, e.columna
from esperado e
left join information_schema.columns c
  on c.table_schema = 'public' and c.table_name = e.tabla and c.column_name = e.columna
where c.column_name is null
order by 1, 2;

-- 23. RPC que el frontend invoca y que NO existen (devuelve las que FALTAN)
with esperado(nombre) as (values
  ('crm_role'),('crm_list_sellers'),('crm_register_interaction'),('crm_assign_lead'),('crm_create_appointment'),
  ('crm_set_appointment'),('crm_create_ticket'),('crm_update_ticket'),('crm_import_leads'),
  ('crm_list_unassigned_leads'),('crm_claim_lead'),('crm_assign_leads_bulk'),('crm_update_product_stage'),
  ('crm_register_sale'),('crm_cancel_sale'),
  ('crm_agent_find_leads'),('crm_agent_register'),('crm_agent_ingest_lead'),('crm_agent_ingest_message'))
select e.nombre as rpc_faltante
from esperado e
where not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = e.nombre)
order by 1;

-- 24. Tablas del repo (002) que NO existen (devuelve las que FALTAN)
with esperado(nombre) as (values
  ('user_roles'),('seller_identities'),('lead_classifications'),('campaigns'),('products'),('lead_campaigns'),
  ('lead_products'),('channels'),('channel_accounts'),('lead_external_identities'),('appointments'),('tickets'),
  ('interactions'),('conversations'),('messages'),('message_attachments'),('external_events'),('sales'),('campaign_products'))
select e.nombre as tabla_faltante
from esperado e
where to_regclass('public.' || e.nombre) is null
order by 1;

-- 25. Objetos del TO-BE propuestos que ya existirían (detección de colisión de nombres antes de cualquier migración)
with propuesto(nombre) as (values
  ('organizations'),('projects'),('project_members'),('prospect_companies'),('contacts'),('contact_points'),
  ('opportunity_contacts'),('opportunities'),('opportunity_assignments'),('opportunity_touches'),
  ('opportunity_stage_history'),('opportunity_alerts'),('opportunity_products'),('opportunity_valuations'),
  ('opportunity_milestones'),('journeys'),('journey_stages'),('contracts'),('contract_amounts'),('payments'),
  ('stand_commitments'),('conversation_control'),('integration_connections'),('external_identities'),
  ('import_profiles'),('import_batches'),('import_rows'),('import_issues'),('import_row_results'),('audit_log'))
select p.nombre as colision_existente
from propuesto p where to_regclass('public.' || p.nombre) is not null
order by 1;
-- FIN. Ningún bloque modifica datos ni estructura.
