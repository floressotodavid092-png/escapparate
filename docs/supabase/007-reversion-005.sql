-- ============================================================================
-- ESCAPPARATE CRM MAESTRO · 007-reversion-005.sql
-- PROCEDIMIENTO DE REVERSIÓN de 005. NO EJECUTAR sin autorización expresa.
-- Prerrequisito: respaldo previo a 005 (restauración completa es la vía preferida).
-- Esta reversión parcial elimina SOLO objetos creados por 005 (tablas nuevas, vistas, funciones).
-- NO restaura: políticas RLS reemplazadas en tablas reutilizadas, NOT NULL/CHECK relajados,
-- columnas añadidas (quedan inertes y NULL). Para esos puntos usar el respaldo o 002/003.
-- ============================================================================
begin;

do $$
declare n bigint;
begin
  select count(*) into n from public.opportunities where data_origin in ('real', 'import', 'integration', 'pabbly');
  if n > 0 then raise exception 'Hay % oportunidades: archiva/exporta antes de revertir (no se borran datos comerciales).', n; end if;
end $$;

drop trigger if exists trg_leads_intake on public.leads;
drop view if exists public.v_opportunities;
drop table if exists public.audit_log, public.import_issues, public.import_rows, public.import_batches, public.import_profiles,
  public.external_identities, public.stand_commitments, public.payments, public.contracts, public.opportunity_valuations,
  public.opportunity_products, public.opportunity_alerts, public.opportunity_stage_history, public.opportunity_assignments,
  public.opportunity_contacts cascade;
alter table public.leads drop column if exists opportunity_id;
alter table public.interactions drop column if exists opportunity_id cascade;
alter table public.appointments drop column if exists opportunity_id cascade;
alter table public.tickets drop column if exists opportunity_id cascade;
alter table public.conversations drop column if exists opportunity_id cascade;
drop table if exists public.opportunities, public.contact_points, public.contacts, public.prospect_companies cascade;
drop table if exists public.integration_connections, public.journey_stages, public.journeys, public.catalogs, public.memberships, public.projects, public.organizations cascade;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname = any (array[
             'crm_norm', 'crm_immutable', 'crm_is_member', 'crm_has_role', 'crm_schema_version', 'crm_project_org', 'crm_opp_access', 'crm_opp_can_write',
             'crm_member_eligible', 'crm_audit', 'crm_log', 'crm_resolve_member', 'crm_my_context', 'crm_list_assignable', 'crm_filter_ids',
             'crm_search_opportunities', 'crm_list_available', 'crm_assign_opportunities', 'crm_claim_opportunity', 'crm_reassign_opportunity', 'crm_set_stage',
             'crm_register_touch', 'crm_set_next_action', 'crm_set_temperature', 'crm_alert_create', 'crm_alert_resolve', 'crm_set_products',
             'crm_save_valuation', 'crm_save_contract', 'crm_register_payment', 'crm_cancel_payment', 'crm_confirm_payment', 'crm_save_stand',
             'crm_create_client', 'crm_save_appointment', 'crm_save_ticket', 'crm_conv_access', 'crm_conversation_action', 'crm_queue_message',
             'crm_review_draft', 'crm_report_summary', 'crm_list_team', 'crm_save_membership', 'crm_save_alias', 'crm_import_stage', 'crm_import_validate',
             'crm_import_preview', 'crm_import_issues', 'crm_import_cancel', 'crm_import_retry', 'crm_import_commit_row', 'crm_import_commit',
             'crm_agent_find', 'crm_agent_register_touch', 'crm_agent_ingest_lead', 'crm_agent_ingest_message', 'crm_agent_acquire', 'crm_agent_release',
             'crm_agent_draft_reply', 'crm_leads_intake', 'crm_keep_origin_owner'])
  loop
    execute format('drop function if exists %s cascade', f.sig);
  end loop;
end $$;
-- Tras revertir: re-aplicar 002/003 desde respaldo si se requiere el esquema anterior.
commit;
