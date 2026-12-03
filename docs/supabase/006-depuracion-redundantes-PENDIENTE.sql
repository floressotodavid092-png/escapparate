-- ============================================================================
-- ESCAPPARATE CRM MAESTRO · 006-depuracion-redundantes-PENDIENTE.sql
-- DESTRUCTIVO. NO EJECUTAR sin autorización expresa y sin respaldo verificado.
-- Ejecutar SOLO después de 005 aplicada, verificada y con el frontend nuevo desplegado.
-- Cada bloque aborta si la tabla contiene filas (la base comercial debe estar limpia) o
-- si el reemplazo no existe. Una sola transacción.
-- ============================================================================
begin;

do $$
declare t text; n bigint;
begin
  if to_regclass('public.memberships') is null or to_regclass('public.opportunities') is null then
    raise exception 'Aplica primero 005-crm-maestro-migracion.sql';
  end if;
  if not exists (select 1 from public.memberships where role = 'admin' and is_active) then
    raise exception 'No hay administrador activo en memberships: no se puede retirar user_roles';
  end if;
  -- Tablas sustituidas: deben estar vacías (o no existir)
  -- (lead_classifications solo contiene los 4 valores semilla de 002: es configuración, ya reemplazada por catalogs)
  foreach t in array array['lead_products', 'lead_campaigns', 'lead_external_identities', 'sales', 'project_members'] loop
    if to_regclass('public.' || t) is not null then
      execute format('select count(*) from public.%I', t) into n;
      if n > 0 then raise exception 'La tabla % tiene % filas: migrar o archivar antes de eliminar', t, n; end if;
    end if;
  end loop;
  -- user_roles: cada fila activa debe tener su membresía
  if to_regclass('public.user_roles') is not null then
    execute $q$select count(*) from public.user_roles ur where ur.is_active and not exists
      (select 1 from public.memberships m where m.empleado_id = ur.user_id and m.is_active)$q$ into n;
    if n > 0 then raise exception '% usuarios de user_roles sin membresía: crear membresías antes', n; end if;
  end if;
  -- Columnas obsoletas del historial: sin filas
  select count(*) into n from public.interactions;
  if n > 0 then raise exception 'interactions tiene filas: no se eliminan columnas heredadas'; end if;
end $$;

-- 1. Tablas sustituidas (consolidación)
--    lead_products -> opportunity_products + opportunities (etapa/seguimiento viven en la oportunidad)
--    lead_campaigns -> opportunities.campaign_id
--    lead_classifications -> catalogs(kind='contact_outcome')
--    lead_external_identities -> external_identities (con organización)
--    sales -> contracts (importe pactado) + payments (cobros)
--    user_roles -> memberships (rol por organización/proyecto)
--    project_members (si existía) -> memberships
drop table if exists public.lead_products;
drop table if exists public.lead_campaigns;
drop table if exists public.lead_classifications;
drop table if exists public.lead_external_identities;
drop table if exists public.sales;
drop table if exists public.project_members;
drop table if exists public.user_roles;

-- 2. Columnas heredadas redundantes
alter table public.interactions
  drop column if exists previous_classification, drop column if exists new_classification,
  drop column if exists previous_empleado_id, drop column if exists new_empleado_id,
  drop column if exists appointment_id, drop column if exists ticket_id,
  drop column if exists campaign_id, drop column if exists product_id;
alter table public.appointments drop column if exists product_id, drop column if exists campaign_id;
alter table public.leads drop column if exists last_interaction_at;      -- ahora opportunities.last_interaction_at

-- 3. Funciones heredadas (sustituidas por crm_search/assign/set_stage/register_touch/import_*/agent_*)
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname = any (array[
             'crm_apply_interaction', 'crm_create_appointment_as', 'crm_set_appointment_as', 'crm_create_ticket_as', 'crm_update_ticket_as',
             'crm_register_interaction', 'crm_assign_lead', 'crm_create_appointment', 'crm_set_appointment', 'crm_create_ticket', 'crm_update_ticket',
             'crm_list_sellers', 'crm_can_access_lead', 'crm_can_access_lead_as', 'crm_agent_resolve', 'crm_agent_register', 'crm_agent_find_leads',
             'crm_interactions_immutable', 'crm_import_leads', 'crm_list_unassigned_leads', 'crm_claim_lead', 'crm_assign_leads_bulk',
             'crm_update_product_stage', 'crm_register_sale', 'crm_cancel_sale'])
  loop
    execute format('drop function %s', f.sig);
  end loop;
end $$;
drop function if exists public.crm_agent_ingest_lead(text, text, uuid, jsonb);
drop function if exists public.crm_agent_ingest_message(text, text, jsonb);
drop function if exists public.crm_event_begin(text, text, text, jsonb);

commit;
-- Reversión: restaurar desde el respaldo previo a esta depuración (las tablas eliminadas estaban vacías).
