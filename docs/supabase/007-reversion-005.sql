-- ============================================================================
-- ESCAPPARATE CRM MAESTRO · 007-reversion-005.sql
-- NO EJECUTAR sin autorización expresa. Una sola transacción. Sin DROP ... CASCADE.
--
-- REVERSIBLE con este script (objetos creados por 005):
--   vistas, funciones, triggers y tablas NUEVAS; columnas añadidas a tablas existentes;
--   políticas RLS creadas por 005 (en tablas reutilizadas quedan SIN políticas = acceso denegado).
-- NO REVERSIBLE sin restaurar el respaldo previo a 005:
--   * políticas RLS originales reemplazadas (leads SELECT/UPDATE, empleados SELECT, interactions, appointments, tickets, conversations, messages,
--     products, campaigns, channel_accounts, external_events, seller_identities y tablas heredadas),
--   * NOT NULL y CHECK relajados/reemplazados en interactions/appointments/tickets,
--   * privilegios (GRANT/REVOKE) y privilegios por defecto, RLS activado en empleados/tablas heredadas, triggers de inmutabilidad de interactions (se retiran),
--   * redefinición de funciones con nombre heredado (crm_is_manager, crm_is_staff, crm_user_role, crm_role, crm_bump_*, crm_log_classification_change,
--     crm_event_finish, crm_touch_updated_at) y datos de products/campaigns/seller_identities con organization_id rellenado.
-- Para volver al estado anterior completo: restaurar el respaldo (preferido) o re-aplicar 002/003 tras este script.
-- Si existen datos comerciales nuevos, el script ABORTA (no borra información de negocio).
-- ============================================================================
begin;

do $$
declare n bigint;
begin
  select (select count(*) from public.opportunities) + (select count(*) from public.prospect_companies) + (select count(*) from public.contacts)
       + (select count(*) from public.contracts) + (select count(*) from public.payments) into n;
  if n > 0 then raise exception 'Hay % registros comerciales nuevos: exportar/archivar antes (no se borran datos de negocio).', n; end if;
end $$;

drop trigger if exists trg_leads_intake on public.leads;
drop trigger if exists trg_interactions_immutable on public.interactions;
drop trigger if exists trg_interactions_notruncate on public.interactions;
drop view if exists public.v_opportunities;

-- Funciones con nombre heredado que 005 redefinió y que referencian columnas que se van a retirar:
-- se dejan como NO-OP seguro (nunca fallan ni bloquean a Pabbly). El comportamiento original de 002 solo se recupera con el respaldo.
create or replace function public.crm_log_classification_change() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$ begin return null; end $$;
create or replace function public.crm_bump_from_interaction() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$ begin return null; end $$;
create or replace function public.crm_bump_from_message() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$ begin return null; end $$;

-- Políticas de todas las tablas que se van a modificar o eliminar (explícito, tabla por tabla)
do $$
declare t text; pol record;
begin
  foreach t in array array['interactions', 'appointments', 'tickets', 'conversations', 'messages', 'message_attachments', 'products', 'campaigns',
      'campaign_products', 'channels', 'channel_accounts', 'external_events', 'seller_identities', 'organizations', 'projects', 'memberships', 'catalogs',
      'journeys', 'journey_stages', 'prospect_companies', 'contacts', 'contact_points', 'opportunities', 'opportunity_contacts', 'opportunity_assignments',
      'opportunity_stage_history', 'opportunity_alerts', 'opportunity_products', 'opportunity_valuations', 'contracts', 'payments', 'stand_commitments',
      'integration_connections', 'external_identities', 'import_profiles', 'import_batches', 'import_rows', 'import_issues', 'audit_log'] loop
    for pol in select policyname from pg_policies where schemaname = 'public' and tablename = t loop
      execute format('drop policy %I on public.%I', pol.policyname, t);
    end loop;
  end loop;
  for pol in select policyname from pg_policies where schemaname = 'public' and tablename = 'leads' and policyname like 'crm\_%' loop
    execute format('drop policy %I on public.leads', pol.policyname);
  end loop;
  for pol in select policyname from pg_policies where schemaname = 'public' and tablename = 'empleados' and policyname like 'crm\_%' loop
    execute format('drop policy %I on public.empleados', pol.policyname);
  end loop;
end $$;

-- Tablas nuevas, hijas primero (sin CASCADE)
drop table public.import_issues, public.import_rows, public.import_batches, public.import_profiles;
drop table public.external_identities, public.audit_log, public.stand_commitments, public.payments, public.contracts, public.opportunity_valuations,
  public.opportunity_products, public.opportunity_alerts, public.opportunity_stage_history, public.opportunity_assignments, public.opportunity_contacts;

-- Columnas añadidas que referencian tablas nuevas (se eliminan para poder retirar las tablas)
do $$
declare c record;
begin
  for c in
    select distinct k.conrelid::regclass as tbl, a.attname as col
    from pg_constraint k join pg_attribute a on a.attrelid = k.conrelid and a.attnum = any (k.conkey)
    where k.contype = 'f' and replace(k.confrelid::regclass::text, 'public.', '') in ('opportunities', 'contacts', 'prospect_companies', 'integration_connections',
          'journey_stages', 'journeys', 'projects', 'organizations', 'memberships')
      and replace(k.conrelid::regclass::text, 'public.', '') in ('interactions', 'appointments', 'tickets', 'conversations', 'messages', 'channel_accounts',
          'seller_identities', 'external_events', 'products', 'campaigns', 'leads')
  loop execute format('alter table %s drop column %I', c.tbl, c.col); end loop;
end $$;
alter table public.campaigns drop column if exists starts_on, drop column if exists ends_on, drop column if exists description;
alter table public.conversations drop column if exists assigned_to, drop column if exists controller, drop column if exists controller_lease_until, drop column if exists origin;
alter table public.messages drop column if exists handled_by, drop column if exists delivery_status, drop column if exists sender_empleado_id;
alter table public.external_events drop column if exists attempts, drop column if exists lease_until;
alter table public.interactions drop column if exists seq, drop column if exists date_only, drop column if exists media_code, drop column if exists response_outcome,
  drop column if exists handled_by_kind, drop column if exists payload, drop column if exists source_batch_id, drop column if exists source_ref;

drop table public.opportunities, public.contact_points, public.contacts, public.prospect_companies;
drop table public.integration_connections, public.journey_stages, public.journeys, public.catalogs, public.memberships, public.projects, public.organizations;

-- Funciones propias de 005 por firma exacta (las heredadas redefinidas NO se tocan: requieren el respaldo)
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname = any (array[
             'crm_norm', 'crm_immutable', 'crm_is_member', 'crm_has_role', 'crm_shares_org', 'crm_schema_version', 'crm_project_org', 'crm_opp_access', 'crm_opp_can_write',
             'crm_member_eligible', 'crm_audit', 'crm_log', 'crm_resolve_member', 'crm_my_context', 'crm_list_assignable', 'crm_filter_ids',
             'crm_search_opportunities', 'crm_list_available', 'crm_assign_opportunities', 'crm_claim_opportunity', 'crm_reassign_opportunity', 'crm_set_stage',
             'crm_register_touch', 'crm_set_next_action', 'crm_set_temperature', 'crm_alert_create', 'crm_alert_resolve', 'crm_set_products',
             'crm_save_valuation', 'crm_save_contract', 'crm_register_payment', 'crm_cancel_payment', 'crm_confirm_payment', 'crm_save_stand',
             'crm_create_client', 'crm_save_appointment', 'crm_save_ticket', 'crm_conv_access', 'crm_conversation_action', 'crm_queue_message',
             'crm_review_draft', 'crm_report_summary', 'crm_list_team', 'crm_save_membership', 'crm_save_alias', 'crm_import_stage', 'crm_import_validate',
             'crm_import_preview', 'crm_import_issues', 'crm_import_cancel', 'crm_import_retry', 'crm_import_commit_row', 'crm_import_commit',
             'crm_agent_find', 'crm_agent_register_touch', 'crm_agent_ingest_lead', 'crm_agent_ingest_message', 'crm_agent_acquire', 'crm_agent_release',
             'crm_agent_draft_reply', 'crm_leads_intake', 'crm_intake_lead', 'crm_reprocess_pabbly_leads', 'crm_keep_origin_owner', 'crm_event_begin'])
      and not (p.proname in ('crm_agent_ingest_lead', 'crm_agent_ingest_message') and p.pronargs <> 3)
      and not (p.proname = 'crm_event_begin' and p.pronargs <> 6)
  loop execute format('drop function %s', f.sig); end loop;
end $$;
commit;
