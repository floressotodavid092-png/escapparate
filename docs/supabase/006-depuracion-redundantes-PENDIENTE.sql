-- ============================================================================
-- ESCAPPARATE CRM MAESTRO · 006-depuracion-redundantes-PENDIENTE.sql
-- DESTRUCTIVO. NO EJECUTAR sin autorización expresa y sin respaldo verificado.
-- Requisito: 005 aplicada y verificada, frontend nuevo desplegado.
-- Una sola transacción. Sin DROP ... CASCADE: si algo depende de un objeto, el script ABORTA
-- y lista la dependencia para resolverla explícitamente.
-- ============================================================================
begin;

do $$
declare t text; n bigint; d record; targets text[] := array['lead_products', 'lead_campaigns', 'lead_classifications', 'lead_external_identities', 'sales', 'project_members', 'user_roles'];
begin
  if to_regclass('public.memberships') is null or to_regclass('public.opportunities') is null then raise exception 'Aplica primero 005-crm-maestro-migracion.sql'; end if;
  if not exists (select 1 from public.memberships where role = 'admin' and is_active) then raise exception 'No hay administrador activo en memberships'; end if;

  -- 1. Tablas sustituidas: vacías (lead_classifications solo contiene configuración y se consolida abajo)
  foreach t in array array['lead_products', 'lead_campaigns', 'lead_external_identities', 'sales', 'project_members'] loop
    if to_regclass('public.' || t) is not null then
      execute format('select count(*) from public.%I', t) into n;
      if n > 0 then raise exception 'La tabla % tiene % filas: migrar o archivar antes de eliminar', t, n; end if;
    end if;
  end loop;
  if to_regclass('public.user_roles') is not null then
    execute $q$select count(*) from public.user_roles ur where ur.is_active and not exists
      (select 1 from public.memberships m where m.empleado_id = ur.user_id and m.is_active)$q$ into n;
    if n > 0 then raise exception '% usuarios de user_roles sin membresía: crear membresías antes', n; end if;
  end if;
  select count(*) into n from public.interactions;
  if n > 0 then raise exception 'interactions tiene filas: no se eliminan columnas heredadas'; end if;

  -- 2. Dependencias externas a las tablas objetivo (FK, vistas, vistas materializadas): se listan y se aborta
  for d in
    select format('FK %s.%s -> %s', c.conrelid::regclass, c.conname, c.confrelid::regclass) as dep
    from pg_constraint c
    where c.contype = 'f' and replace(c.confrelid::regclass::text, 'public.', '') = any (targets)
      and not (replace(c.conrelid::regclass::text, 'public.', '') = any (targets))
    union all
    select format('vista %s depende de %s', v.oid::regclass, dep.refobjid::regclass)
    from pg_depend dep join pg_rewrite r on r.oid = dep.objid join pg_class v on v.oid = r.ev_class
    where replace(dep.refobjid::regclass::text, 'public.', '') = any (targets) and v.oid <> dep.refobjid
  loop
    raise exception 'Dependencia sin resolver: %', d.dep;
  end loop;
end $$;

-- 3. Consolidar clasificaciones originales ANTES de eliminar lead_classifications:
--    cada valor no presente en catalogs(contact_outcome) se conserva como resultado heredado (meta.legacy = true).
do $$
begin
  if to_regclass('public.lead_classifications') is not null then
    insert into public.catalogs (organization_id, kind, code, name, sort_order, is_active, meta)
    select null, 'contact_outcome',
           'legacy_' || regexp_replace(public.crm_norm(lc.name), '[^a-z0-9]+', '_', 'g'), lc.name, 100 + coalesce(lc.sort_order, 0), lc.is_active,
           '{"reached":false,"legacy":true}'::jsonb
    from public.lead_classifications lc
    where not exists (select 1 from public.catalogs c where c.kind = 'contact_outcome' and public.crm_norm(c.name) = public.crm_norm(lc.name))
    on conflict do nothing;
    -- verificación: ningún valor original queda sin equivalente
    if exists (select 1 from public.lead_classifications lc where not exists
        (select 1 from public.catalogs c where c.kind = 'contact_outcome' and public.crm_norm(c.name) = public.crm_norm(lc.name))) then
      raise exception 'No se pudieron consolidar todas las clasificaciones';
    end if;
  end if;
end $$;
--    leads.classification (texto libre de Pabbly) NO se modifica.

-- 4. Eliminación de tablas sustituidas (sin CASCADE; sus políticas y triggers propios se eliminan con ellas)
drop table if exists public.lead_products;
drop table if exists public.lead_campaigns;
drop table if exists public.lead_classifications;
drop table if exists public.lead_external_identities;
drop table if exists public.sales;
drop table if exists public.project_members;
drop table if exists public.user_roles;

-- 5. Columnas heredadas (sin CASCADE: abortan si una vista/política las usa)
alter table public.interactions
  drop column if exists previous_classification, drop column if exists new_classification,
  drop column if exists previous_empleado_id, drop column if exists new_empleado_id,
  drop column if exists appointment_id, drop column if exists ticket_id,
  drop column if exists campaign_id, drop column if exists product_id;
alter table public.appointments drop column if exists product_id, drop column if exists campaign_id;
alter table public.leads drop column if exists last_interaction_at;

-- 6. Funciones heredadas: solo las que NO son del CRM Maestro, por firma exacta; si un trigger/política las usa, DROP falla y aborta
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname = any (array[
             'crm_apply_interaction', 'crm_create_appointment_as', 'crm_set_appointment_as', 'crm_create_ticket_as', 'crm_update_ticket_as',
             'crm_register_interaction', 'crm_assign_lead', 'crm_create_appointment', 'crm_set_appointment', 'crm_create_ticket', 'crm_update_ticket',
             'crm_list_sellers', 'crm_can_access_lead', 'crm_can_access_lead_as', 'crm_agent_resolve', 'crm_agent_register', 'crm_agent_find_leads',
             'crm_interactions_immutable', 'crm_import_leads', 'crm_list_unassigned_leads', 'crm_claim_lead', 'crm_assign_leads_bulk',
             'crm_update_product_stage', 'crm_register_sale', 'crm_cancel_sale', 'crm_user_role_legacy'])
  loop execute format('drop function %s', f.sig); end loop;
end $$;
drop function if exists public.crm_agent_ingest_lead(text, text, uuid, jsonb);
drop function if exists public.crm_agent_ingest_message(text, text, jsonb);
drop function if exists public.crm_event_begin(text, text, text, jsonb);

commit;
-- Reversión: solo mediante restauración del respaldo previo a este script (se eliminan tablas y funciones).
