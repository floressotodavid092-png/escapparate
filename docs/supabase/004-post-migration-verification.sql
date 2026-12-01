-- ============================================================================
-- ESCAPPARATE CRM · 004-post-migration-verification.sql
-- Parte A: SOLO LECTURA. Ejecutar tras 002 (y de nuevo tras 003).
-- Parte B: prueba funcional que SIEMPRE termina en excepción => no persiste nada.
-- ============================================================================

-- A1. Tablas esperadas (las 17 nuevas + 2 existentes). Debe devolver 19 filas.
select table_name from information_schema.tables
where table_schema = 'public' and table_name in
 ('empleados','leads','user_roles','seller_identities','lead_classifications','campaigns','products',
  'lead_campaigns','lead_products','channels','channel_accounts','lead_external_identities','appointments',
  'tickets','interactions','conversations','messages','message_attachments','external_events')
order by 1;

-- A2. Columnas nuevas en leads.
select column_name, data_type from information_schema.columns
where table_schema='public' and table_name='leads' and column_name in ('phone','last_interaction_at');

-- A3. RLS activo en todas (rls_activo debe ser true en todas).
select c.relname as tabla, c.relrowsecurity as rls_activo
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public' and c.relkind='r' order by 1;

-- A4. Políticas.
select tablename, policyname, cmd, roles, qual, with_check from pg_policies
where schemaname='public' order by tablename, policyname;

-- A5. Privilegios sobre tablas para roles de aplicación (NO debe aparecer TRUNCATE/REFERENCES/TRIGGER
--     tras 003; anon no debe tener nada sobre tablas nuevas).
select table_name, grantee, string_agg(privilege_type, ', ' order by privilege_type) as privilegios
from information_schema.role_table_grants
where table_schema='public' and grantee in ('anon','authenticated','service_role')
group by table_name, grantee order by table_name, grantee;

-- A6. EXECUTE sobre funciones crm_*: anon y PUBLIC no deben aparecer; las crm_agent_* solo service_role.
select p.proname, p.prosecdef as security_definer,
       has_function_privilege('anon', p.oid, 'execute') as anon,
       has_function_privilege('authenticated', p.oid, 'execute') as authenticated,
       has_function_privilege('service_role', p.oid, 'execute') as service_role
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.proname like 'crm\_%' order by 1;

-- A7. Triggers (deben existir los nuevos y seguir trg_leads_updated_at).
select event_object_table, trigger_name, action_timing, event_manipulation
from information_schema.triggers where trigger_schema='public' order by 1,2;

-- A8. Datos de configuración sembrados (clasificaciones y canales), sin datos comerciales inventados.
select 'classifications' as t, count(*) from public.lead_classifications
union all select 'channels', count(*) from public.channels
union all select 'leads (intactos)', count(*) from public.leads
union all select 'interactions', count(*) from public.interactions;

-- A9. Políticas amplias de leads (tras 003 NO deben existir).
select policyname from pg_policies where schemaname='public' and tablename='leads';

-- ============================================================================
-- PARTE B — Prueba funcional con ROLLBACK forzado (no deja datos).
-- 1) Sustituye los dos UUID por dos EMPLEADOS DE PRUEBA existentes (no reales).
-- 2) Ejecuta el bloque completo. Resultado esperado: ERROR 'PRUEBA_OK_ROLLBACK ...'
--    (cualquier otro error indica un fallo real; el mensaje dice cuál).
-- ============================================================================
do $$
declare
  v_a uuid := '00000000-0000-0000-0000-00000000000a';  -- << EMPLEADO DE PRUEBA A
  v_b uuid := '00000000-0000-0000-0000-00000000000b';  -- << EMPLEADO DE PRUEBA B
  v_lead uuid; v_int uuid; v_appt uuid; v_n int; v_cls text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  set local role authenticated;

  insert into public.leads (empleado_id, name) values (v_a, 'ZZ PRUEBA rollback') returning id into v_lead;

  v_int := public.crm_register_interaction(v_lead, 'call', now(), 'llamada de prueba',
            'Ocupado', 'prueba de motivo', null, null, 'test-' || v_lead);
  -- idempotencia: misma clave => misma interacción
  if v_int is distinct from public.crm_register_interaction(v_lead, 'call', now(), 'llamada de prueba',
            'Ocupado', 'prueba de motivo', null, null, 'test-' || v_lead) then
    raise exception 'FALLO idempotencia'; end if;

  select classification into v_cls from public.leads where id = v_lead;
  if v_cls <> 'Ocupado' then raise exception 'FALLO clasificación'; end if;
  select count(*) into v_n from public.interactions where lead_id = v_lead and interaction_type = 'call';
  if v_n <> 1 then raise exception 'FALLO bitácora (esperado 1, hay %)', v_n; end if;

  v_appt := public.crm_create_appointment(v_lead, 'Cita de prueba', now()::timestamp + interval '1 day',
            'UTC', null, 'virtual', null, 'https://example.com', null, null, null, null, 'appt-' || v_lead);
  select count(*) into v_n from public.interactions where lead_id = v_lead and appointment_id = v_appt;
  if v_n <> 1 then raise exception 'FALLO bitácora de cita'; end if;

  -- append-only
  begin
    update public.interactions set notes = 'x' where lead_id = v_lead;
    raise exception 'FALLO: la bitácora permitió UPDATE';
  exception when sqlstate '42501' then null; end;

  -- aislamiento (solo tiene sentido tras 003): B no debe ver el lead de A
  perform set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);
  select count(*) into v_n from public.interactions where lead_id = v_lead;
  if v_n <> 0 then raise exception 'FALLO aislamiento: B ve % interacciones de A', v_n; end if;

  raise exception 'PRUEBA_OK_ROLLBACK (todo lo anterior pasó y se revirtió)';
end $$;
