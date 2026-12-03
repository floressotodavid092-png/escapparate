-- ============================================================================
-- ESCAPPARATE CRM MAESTRO · 005-crm-maestro-migracion.sql
-- PENDIENTE DE APROBACIÓN. NO EJECUTADA. Proyecto: escapparate.
--
-- Una sola transacción (todo o nada). Idempotente (se puede reejecutar).
-- ADITIVA: no hace DROP/TRUNCATE/DELETE de tablas, columnas ni datos.
--   * Relaja restricciones (NOT NULL / CHECK) y reemplaza políticas RLS de las
--     tablas reutilizadas -> CAMBIA COMPORTAMIENTO DE ACCESO (ver 12-matriz...).
--   * La depuración de tablas redundantes está en 006-depuracion-redundantes-PENDIENTE.sql
--     (script aparte, con guardas de "tabla vacía").
-- Preserva: auth, empleados, products (9 oficiales), Pabbly (leads + trigger seguro).
-- Requisitos: PostgreSQL 15+ (vistas security_invoker), Supabase.
--
-- ANTES DE EJECUTAR:
--   1) Respaldo verificado (ver 09-plan-migracion-pruebas.md) y ensayo en staging.
--   2) Ejecutar 11-inspeccion-supabase-readonly.sql y revisar el resultado.
--   3) Definir el administrador de arranque (v_bootstrap_admin) si no hay user_roles admin.
-- ============================================================================
begin;

do $$
declare
  v_bootstrap_admin uuid := null;   -- <<< EDITAR si no existen admins activos en public.user_roles: uuid de empleados.id
  v_has_admin boolean := false;
begin
  if to_regclass('public.empleados') is null or to_regclass('public.leads') is null then
    raise exception 'Faltan public.empleados o public.leads: proyecto equivocado. Abortando.';
  end if;
  -- Verificación de estructuras previas con los mismos nombres (instaladas fuera del repositorio)
  if to_regclass('public.organizations') is not null and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'organizations' and column_name = 'slug') then
    raise exception 'public.organizations ya existe con otra estructura (sin slug). Revisar con 11-inspeccion-supabase-readonly.sql antes de continuar.';
  end if;
  if to_regclass('public.projects') is not null and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'projects' and column_name = 'timezone') then
    raise exception 'public.projects ya existe con otra estructura (sin timezone). Revisar con 11-inspeccion-supabase-readonly.sql antes de continuar.';
  end if;
  if to_regclass('public.memberships') is null and to_regclass('public.project_members') is not null then
    raise notice 'Existe public.project_members: no se usa; 006 la elimina si está vacía. Si contiene empleados, crear sus membresías manualmente.';
    if to_regclass('public.user_roles') is null then
      execute $q$select exists(select 1 from public.project_members)$q$ into v_has_admin;   -- evita bloquear: se exigirá bootstrap
      v_has_admin := false;
    end if;
  end if;
  if to_regclass('public.user_roles') is not null then
    execute $q$select exists(select 1 from public.user_roles where role = 'admin' and is_active)$q$ into v_has_admin;
  end if;
  if not v_has_admin and v_bootstrap_admin is null then
    raise exception 'No hay administrador activo. Edita v_bootstrap_admin (uuid de empleados.id) y reintenta.';
  end if;
  perform set_config('crm.bootstrap_admin', coalesce(v_bootstrap_admin::text, ''), true);
end $$;

-- ---------------------------------------------------------------------------
-- 0. Utilidades
-- ---------------------------------------------------------------------------
create or replace function public.crm_touch_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

create or replace function public.crm_immutable()
returns trigger language plpgsql as $$
begin raise exception 'append_only_table' using errcode = '42501'; end $$;

-- Normaliza texto para comparar (minúsculas, sin acentos, espacios colapsados).
create or replace function public.crm_norm(p text)
returns text language sql immutable parallel safe as $$
  select nullif(btrim(regexp_replace(lower(translate(coalesce(p, ''),
    'ÁÀÄÂáàäâÉÈËÊéèëêÍÌÏÎíìïîÓÒÖÔóòöôÚÙÜÛúùüûÑñ', 'AAAAaaaaEEEEeeeeIIIIiiiiOOOOooooUUUUuuuuNn')), '\s+', ' ', 'g')), '')
$$;

-- ---------------------------------------------------------------------------
-- 1. Tenencia: organizaciones, proyectos, membresías (multiskill)
-- ---------------------------------------------------------------------------
create table if not exists public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text not null unique,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.projects (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  name text not null,
  code text not null,
  timezone text not null default 'America/Mexico_City',
  goals jsonb not null default '{}'::jsonb,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (organization_id, code)
);
create table if not exists public.memberships (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  project_id uuid references public.projects (id) on delete restrict,     -- NULL = todos los proyectos de la organización
  empleado_id uuid not null references public.empleados (id) on delete restrict,
  role text not null check (role in ('admin', 'supervisor', 'vendedor', 'practicante', 'integraciones')),
  skills text[] not null default '{}' check (skills <@ array['sdr', 'closer', 'operations']::text[]),
  is_active boolean not null default true,
  created_by uuid,
  created_at timestamptz not null default now()
);
create unique index if not exists uq_memberships_scope on public.memberships
  (empleado_id, organization_id, coalesce(project_id, '00000000-0000-0000-0000-000000000000'::uuid), role);
create index if not exists idx_memberships_emp on public.memberships (empleado_id) where is_active;

-- Catálogos configurables (organization_id NULL = global)
create table if not exists public.catalogs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid references public.organizations (id) on delete restrict,
  kind text not null,
  code text not null,
  name text not null,
  sort_order integer not null default 0,
  is_active boolean not null default true,
  meta jsonb not null default '{}'::jsonb
);
create unique index if not exists uq_catalogs on public.catalogs
  (coalesce(organization_id, '00000000-0000-0000-0000-000000000000'::uuid), kind, code);

-- Journeys configurables y sus etapas
create table if not exists public.journeys (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects (id) on delete restrict,
  name text not null,
  is_default boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index if not exists uq_journeys_default on public.journeys (project_id) where is_default;
create table if not exists public.journey_stages (
  id uuid primary key default gen_random_uuid(),
  journey_id uuid not null references public.journeys (id) on delete restrict,
  code text not null,
  name text not null,
  sort_order integer not null,
  outcome text not null default 'open' check (outcome in ('open', 'won', 'lost')),
  default_temperature text check (default_temperature in ('congelador', 'frio', 'tibio', 'comal')),
  requires_reason boolean not null default false,
  is_active boolean not null default true,
  unique (journey_id, code),
  unique (journey_id, name)
);

-- ---------------------------------------------------------------------------
-- 2. Semillas de configuración (NO son datos comerciales)
-- ---------------------------------------------------------------------------
insert into public.organizations (name, slug) values ('ESCAPPARATE', 'escapparate') on conflict (slug) do nothing;
insert into public.projects (organization_id, name, code)
select o.id, 'Foro ESG', 'foro-esg' from public.organizations o where o.slug = 'escapparate'
on conflict (organization_id, code) do nothing;
insert into public.journeys (project_id, name, is_default)
select p.id, 'Journey Foro ESG', true from public.projects p where p.code = 'foro-esg'
  and not exists (select 1 from public.journeys j where j.project_id = p.id);

insert into public.journey_stages (journey_id, code, name, sort_order, outcome, default_temperature, requires_reason)
select j.id, s.code, s.name, s.ord, s.outcome, s.temp, s.reason
from public.journeys j
join public.projects p on p.id = j.project_id and p.code = 'foro-esg'
cross join (values
  ('new_prospect',          'Prospecto nuevo',           1, 'open', 'congelador', false),
  ('prospecting',           'En prospección',            2, 'open', 'congelador', false),
  ('contacted',             'Contactado',                3, 'open', 'frio',       false),
  ('replied',               'Con respuesta',             4, 'open', 'tibio',      false),
  ('qualified',             'Interesado / calificado',   5, 'open', 'comal',      false),
  ('closer_meeting',        'Reunión closer',            6, 'open', 'comal',      false),
  ('proposal_sent',         'Propuesta enviada',         7, 'open', 'comal',      false),
  ('negotiation',           'Negociación',               8, 'open', 'comal',      false),
  ('accepted',              'Aceptado',                  9, 'open', 'comal',      false),
  ('contract_sent',         'Contrato enviado',         10, 'open', 'comal',      false),
  ('contract_signed',       'Contrato firmado',         11, 'open', 'comal',      false),
  ('payment_partial',       'Pago parcial / pendiente', 12, 'open', 'comal',      false),
  ('paid',                  'Pagado',                   13, 'won',  'comal',      false),
  ('discarded_multiple',    'Desestimado por varios',   14, 'lost', null,         true),
  ('discarded_no_response', 'Desestimado sin respuesta',15, 'lost', null,         true)
) as s(code, name, ord, outcome, temp, reason)
where j.is_default
on conflict (journey_id, code) do nothing;

insert into public.catalogs (kind, code, name, sort_order, meta) values
  ('touch_media', 'email', 'Correo', 1, '{}'), ('touch_media', 'call', 'Llamada', 2, '{}'),
  ('touch_media', 'whatsapp', 'WhatsApp', 3, '{}'), ('touch_media', 'meeting', 'Reunión', 4, '{}'),
  ('touch_media', 'linkedin', 'LinkedIn', 5, '{}'), ('touch_media', 'web_form', 'Formulario web', 6, '{}'),
  ('touch_media', 'other', 'Otro', 7, '{}'), ('touch_media', 'unconfirmed', 'Por confirmar', 8, '{}'),
  ('contact_outcome', 'no_response', 'Sin respuesta registrada', 1, '{"reached":false}'),
  ('contact_outcome', 'interest', 'Interés / conversación', 2, '{"reached":true}'),
  ('contact_outcome', 'unqualified', 'Respuesta sin calificar', 3, '{"reached":true}'),
  ('contact_outcome', 'unconfirmed', 'Por confirmar', 4, '{"reached":false}'),
  ('contact_outcome', 'voicemail', 'Buzón de voz', 5, '{"reached":false}'),
  ('contact_outcome', 'busy', 'Ocupado', 6, '{"reached":false}'),
  ('contact_outcome', 'out_of_service', 'Fuera de servicio', 7, '{"reached":false}'),
  ('decision_status', 'undecided', 'Sin decisión', 1, '{}'), ('decision_status', 'discarded', 'Descartado', 2, '{}'),
  ('decision_status', 'bounced', 'Rebote', 3, '{}'),
  ('stand_size', 'none', 'Sin stand', 0, '{}'), ('stand_size', '3x3', '3x3', 1, '{}'),
  ('stand_size', '6x3', '6x3', 2, '{}'), ('stand_size', '9x3', '9x3', 3, '{}'),
  ('lost_reason', 'multiple', 'Varios motivos', 1, '{}'), ('lost_reason', 'no_response', 'Sin respuesta', 2, '{}')
on conflict do nothing;

-- Membresías de arranque: solo se migran roles explícitos existentes (user_roles) y el admin de arranque.
-- Un empleado sin fila en user_roles NO recibe acceso (corrige el rol 'vendedor' implícito).
do $$
declare v_org uuid; v_boot text := current_setting('crm.bootstrap_admin', true);
begin
  select id into v_org from public.organizations where slug = 'escapparate';
  if to_regclass('public.user_roles') is not null then
    insert into public.memberships (organization_id, project_id, empleado_id, role, skills)
    select v_org, null, ur.user_id, ur.role,
           case when ur.role = 'vendedor' then array['sdr','closer','operations']::text[] else '{}'::text[] end
    from public.user_roles ur
    join public.empleados e on e.id = ur.user_id
    where ur.is_active
    on conflict do nothing;
  end if;
  if coalesce(v_boot, '') <> '' then
    insert into public.memberships (organization_id, project_id, empleado_id, role)
    select v_org, null, e.id, 'admin' from public.empleados e where e.id = v_boot::uuid
    on conflict do nothing;
  end if;
  if not exists (select 1 from public.memberships where role = 'admin' and is_active) then
    raise exception 'No se pudo crear un administrador activo (¿el uuid existe en empleados?).';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Autorización (SECURITY DEFINER, search_path fijo)
-- ---------------------------------------------------------------------------
create or replace function public.crm_is_member(p_org uuid, p_project uuid default null)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and exists (
    select 1 from public.memberships m
    where m.empleado_id = auth.uid() and m.is_active and m.organization_id = p_org
      and (m.project_id is null or p_project is null or m.project_id = p_project));
$$;

-- p_project NULL = autorización ORGANIZACIONAL: solo cuentan membresías de toda la organización (project_id NULL).
-- p_project informado = autorización por proyecto: membresía de toda la organización o de ese proyecto.
create or replace function public.crm_has_role(p_org uuid, p_project uuid, p_roles text[])
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and exists (
    select 1 from public.memberships m
    where m.empleado_id = auth.uid() and m.is_active and m.organization_id = p_org
      and m.role = any (p_roles)
      and (m.project_id is null or (p_project is not null and m.project_id = p_project)));
$$;

create or replace function public.crm_is_manager(p_org uuid, p_project uuid default null)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select public.crm_has_role(p_org, p_project, array['admin', 'supervisor']);
$$;

-- Compatibilidad con código antiguo (sin argumentos): ¿es gestor en alguna parte?
create or replace function public.crm_is_manager()
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and exists (
    select 1 from public.memberships m where m.empleado_id = auth.uid() and m.is_active and m.role in ('admin', 'supervisor'));
$$;
create or replace function public.crm_is_staff()
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and exists (select 1 from public.memberships m where m.empleado_id = auth.uid() and m.is_active);
$$;
create or replace function public.crm_user_role(p_uid uuid)
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select m.role from public.memberships m where m.empleado_id = p_uid and m.is_active
  order by array_position(array['admin','supervisor','vendedor','practicante','integraciones'], m.role) limit 1;
$$;
create or replace function public.crm_role()
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select public.crm_user_role(auth.uid());
$$;
create or replace function public.crm_schema_version()
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select case when auth.uid() is null then null else 'crm-maestro-1' end;
$$;

-- ¿Comparte organización con otra persona? (directorio de empleados)
create or replace function public.crm_shares_org(p_emp uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and exists (
    select 1 from public.memberships a join public.memberships b on b.organization_id = a.organization_id
    where a.empleado_id = auth.uid() and a.is_active and b.empleado_id = p_emp and b.is_active);
$$;

-- Proyecto de una fila (para políticas)
create or replace function public.crm_project_org(p_project uuid)
returns uuid language sql stable security definer set search_path = public, pg_temp as $$
  select organization_id from public.projects where id = p_project;
$$;

-- ---------------------------------------------------------------------------
-- 4. Núcleo comercial
-- ---------------------------------------------------------------------------
create table if not exists public.prospect_companies (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  name text not null,
  normalized_name text generated always as (public.crm_norm(name)) stored,
  sector text,
  website text,
  notes text,
  data_origin text not null default 'real' check (data_origin in ('real', 'demo', 'import', 'pabbly', 'integration')),
  source_batch_id uuid,
  source_ref text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_companies_org_name on public.prospect_companies (organization_id, normalized_name);

create table if not exists public.contacts (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  company_id uuid references public.prospect_companies (id) on delete restrict,
  full_name text,
  job_title text,
  notes text,
  data_origin text not null default 'real' check (data_origin in ('real', 'demo', 'import', 'pabbly', 'integration')),
  source_batch_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_contacts_company on public.contacts (company_id);

create table if not exists public.contact_points (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  contact_id uuid not null references public.contacts (id) on delete cascade,
  kind text not null check (kind in ('email', 'phone', 'whatsapp', 'linkedin', 'other')),
  value text not null,
  normalized_value text not null,
  is_primary boolean not null default false,
  created_at timestamptz not null default now(),
  unique (contact_id, kind, normalized_value)
);
create index if not exists idx_contact_points_lookup on public.contact_points (organization_id, kind, normalized_value);

create table if not exists public.opportunities (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  project_id uuid not null references public.projects (id) on delete restrict,
  company_id uuid not null references public.prospect_companies (id) on delete restrict,
  journey_stage_id uuid not null references public.journey_stages (id) on delete restrict,
  lead_id uuid references public.leads (id) on delete restrict,                 -- enlace Pabbly (leads = bandeja de entrada)
  campaign_id uuid,
  temperature_override text check (temperature_override in ('congelador', 'frio', 'tibio', 'comal')),
  next_action_text text,
  next_action_on date,
  decision_status text not null default 'undecided',
  lost_reason text,
  esg_motivator text,
  origin_lot text,
  origin_kind text check (origin_kind in ('new', 'referred')),
  legacy_control text,
  reported_payment_status text check (reported_payment_status in ('none', 'pending', 'to_confirm', 'advance_received', 'partial', 'paid')),
  reported_meeting_status text,
  origin_owner_id uuid references public.empleados (id) on delete restrict,
  origin_owner_label text,
  entered_crm_on date,
  last_interaction_at timestamptz,
  data_origin text not null default 'real' check (data_origin in ('real', 'demo', 'import', 'pabbly', 'integration')),
  source_batch_id uuid,
  source_record_id text,
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  archived_at timestamptz
);
create unique index if not exists uq_opp_source on public.opportunities (organization_id, project_id, source_record_id) where source_record_id is not null;
create unique index if not exists uq_opp_lead on public.opportunities (lead_id) where lead_id is not null;
create index if not exists idx_opp_project_stage on public.opportunities (project_id, journey_stage_id);
create index if not exists idx_opp_company on public.opportunities (company_id);
create index if not exists idx_opp_next on public.opportunities (next_action_on);
create index if not exists idx_opp_last on public.opportunities (last_interaction_at desc);

create table if not exists public.opportunity_contacts (
  opportunity_id uuid not null references public.opportunities (id) on delete cascade,
  contact_id uuid not null references public.contacts (id) on delete restrict,
  role text not null check (role in ('primary', 'decision_maker', 'other')),
  primary key (opportunity_id, contact_id, role)
);

create table if not exists public.opportunity_assignments (
  id uuid primary key default gen_random_uuid(),
  opportunity_id uuid not null references public.opportunities (id) on delete cascade,
  role text not null check (role in ('sdr', 'closer', 'operations')),
  empleado_id uuid references public.empleados (id) on delete restrict,
  assignee_label text,
  is_current boolean not null default true,
  source text not null default 'manual' check (source in ('manual', 'claim', 'bulk', 'import', 'integration')),
  reason text,
  assigned_by uuid,
  valid_from timestamptz not null default now(),
  valid_to timestamptz,
  check (empleado_id is not null or assignee_label is not null)
);
create unique index if not exists uq_assign_current on public.opportunity_assignments (opportunity_id, role) where is_current;
create index if not exists idx_assign_emp on public.opportunity_assignments (empleado_id) where is_current;

create table if not exists public.opportunity_stage_history (
  id uuid primary key default gen_random_uuid(),
  opportunity_id uuid not null references public.opportunities (id) on delete restrict,
  from_stage_id uuid references public.journey_stages (id),
  to_stage_id uuid not null references public.journey_stages (id),
  reason text,
  source text not null default 'manual',
  changed_by uuid,
  changed_at timestamptz not null default now()
);
create index if not exists idx_stage_hist_opp on public.opportunity_stage_history (opportunity_id, changed_at);

create table if not exists public.opportunity_alerts (
  id uuid primary key default gen_random_uuid(),
  opportunity_id uuid not null references public.opportunities (id) on delete cascade,
  reason text not null,
  due_on date,
  status text not null default 'pending' check (status in ('pending', 'resolved')),
  created_by uuid,
  created_at timestamptz not null default now(),
  resolved_by uuid,
  resolved_at timestamptz
);
create index if not exists idx_alerts_opp on public.opportunity_alerts (opportunity_id) where status = 'pending';

-- Catálogo de productos/servicios (los 9 oficiales se conservan) y campañas
create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  name varchar(180) not null unique,
  kind text check (kind in ('producto', 'servicio')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.products add column if not exists code text;
alter table public.products add column if not exists description text;
alter table public.products add column if not exists price numeric(14,2);
alter table public.products add column if not exists currency text;
alter table public.products add column if not exists business_line text;
alter table public.products add column if not exists commercial_status text;
alter table public.products add column if not exists organization_id uuid references public.organizations (id) on delete restrict;
update public.products set organization_id = (select id from public.organizations where slug = 'escapparate') where organization_id is null;

create table if not exists public.campaigns (
  id uuid primary key default gen_random_uuid(),
  name varchar(180) not null unique,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.campaigns add column if not exists description text;
alter table public.campaigns add column if not exists organization_id uuid references public.organizations (id) on delete restrict;
alter table public.campaigns add column if not exists project_id uuid references public.projects (id) on delete restrict;
alter table public.campaigns add column if not exists starts_on date;
alter table public.campaigns add column if not exists ends_on date;
update public.campaigns set organization_id = (select id from public.organizations where slug = 'escapparate') where organization_id is null;
create table if not exists public.campaign_products (
  campaign_id uuid not null references public.campaigns (id) on delete cascade,
  product_id uuid not null references public.products (id) on delete restrict,
  primary key (campaign_id, product_id)
);
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'opportunities_campaign_fk') then
    alter table public.opportunities add constraint opportunities_campaign_fk foreign key (campaign_id) references public.campaigns (id) on delete restrict;
  end if;
end $$;

-- Producto opcional por oportunidad
create table if not exists public.opportunity_products (
  opportunity_id uuid not null references public.opportunities (id) on delete cascade,
  product_id uuid not null references public.products (id) on delete restrict,
  quantity integer check (quantity is null or quantity > 0),
  created_at timestamptz not null default now(),
  primary key (opportunity_id, product_id)
);

-- Dinero: cuatro conceptos separados
create table if not exists public.opportunity_valuations (       -- proyectado / referencia de catálogo
  id uuid primary key default gen_random_uuid(),
  opportunity_id uuid not null references public.opportunities (id) on delete cascade,
  kind text not null check (kind in ('projected', 'catalog_reference')),
  amount numeric(14,2) not null check (amount >= 0),
  currency text not null default 'USD',
  tax_included boolean,
  note text,
  created_by uuid,
  created_at timestamptz not null default now()
);
create table if not exists public.contracts (                    -- estado contractual + importe PACTADO
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  project_id uuid not null references public.projects (id) on delete restrict,
  opportunity_id uuid not null references public.opportunities (id) on delete restrict,
  status text not null default 'draft' check (status in ('not_sent', 'draft', 'sent', 'signed', 'cancelled', 'confirmed_in_base')),
  agreed_amount numeric(14,2) check (agreed_amount is null or agreed_amount >= 0),
  currency text not null default 'USD',
  tax_included boolean,
  signed_on date,
  notes text,
  source_batch_id uuid,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_contracts_opp on public.contracts (opportunity_id);
create table if not exists public.payments (                     -- pagos RECIBIDOS
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  project_id uuid not null references public.projects (id) on delete restrict,
  opportunity_id uuid not null references public.opportunities (id) on delete restrict,
  contract_id uuid references public.contracts (id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  currency text not null default 'USD',
  paid_on date not null,
  method text,
  reference text,
  status text not null default 'confirmed' check (status in ('confirmed', 'to_confirm', 'cancelled')),
  recorded_by uuid,
  idempotency_key text,
  created_at timestamptz not null default now()
);
alter table public.payments add column if not exists idempotency_key text;
create unique index if not exists uq_payments_idem on public.payments (idempotency_key) where idempotency_key is not null;
create index if not exists idx_payments_opp on public.payments (opportunity_id);
create table if not exists public.stand_commitments (            -- compromisos comerciales (stands/módulos)
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  project_id uuid not null references public.projects (id) on delete restrict,
  opportunity_id uuid not null references public.opportunities (id) on delete cascade,
  size_code text,
  modules_count integer check (modules_count is null or modules_count >= 0),
  stand_numbers text[] not null default '{}',
  notes text,
  created_at timestamptz not null default now()
);
create index if not exists idx_stands_opp on public.stand_commitments (opportunity_id);

-- ---------------------------------------------------------------------------
-- 5. Integraciones, importación, auditoría
-- ---------------------------------------------------------------------------
create table if not exists public.integration_connections (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  project_id uuid references public.projects (id) on delete restrict,
  provider text not null check (provider in ('vambe', 'pabbly', 'n8n', 'traz', 'crm_externo', 'whatsapp', 'messenger', 'instagram', 'email')),
  name text not null,
  status text not null default 'draft' check (status in ('draft', 'active', 'paused', 'error')),
  origin_owner_label text,                                        -- p. ej. responsable de origen de Vambe – Foro ESG
  origin_owner_empleado_id uuid references public.empleados (id) on delete restrict,
  coordination_mode text not null default 'human_first' check (coordination_mode in ('human_first', 'vambe_bot', 'n8n_agent')),
  secret_ref text,                                                -- SOLO referencia al gestor de secretos; nunca el secreto
  config jsonb not null default '{}'::jsonb,
  last_event_at timestamptz,
  created_at timestamptz not null default now(),
  unique (organization_id, provider, name)
);

create unique index if not exists uq_pabbly_active on public.integration_connections (provider) where provider = 'pabbly' and status = 'active';

create table if not exists public.external_identities (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  contact_id uuid not null references public.contacts (id) on delete cascade,
  connection_id uuid references public.integration_connections (id) on delete restrict,
  provider text not null,
  external_id text not null,
  created_at timestamptz not null default now(),
  unique (organization_id, provider, external_id)
);

create table if not exists public.import_profiles (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  name text not null,
  header_fingerprint text,
  mapping jsonb not null default '{}'::jsonb,
  options jsonb not null default '{}'::jsonb,
  version integer not null default 1,
  created_at timestamptz not null default now(),
  unique (organization_id, name)
);
create table if not exists public.import_batches (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete restrict,
  project_id uuid not null references public.projects (id) on delete restrict,
  profile_id uuid references public.import_profiles (id) on delete set null,
  file_name text,
  file_hash text,
  status text not null default 'staged' check (status in ('staged', 'validated', 'approved', 'committing', 'committed', 'partial', 'failed', 'cancelled')),
  total_rows integer not null default 0,
  stats jsonb not null default '{}'::jsonb,
  locked_until timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  closed_at timestamptz
);
create unique index if not exists uq_import_file on public.import_batches (project_id, file_hash) where file_hash is not null and status <> 'cancelled';
create table if not exists public.import_rows (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.import_batches (id) on delete cascade,
  row_no integer not null,
  source_record_id text,
  status text not null default 'staged' check (status in ('staged', 'valid', 'warning', 'error', 'committed', 'skipped', 'conflict')),
  canonical jsonb not null default '{}'::jsonb,
  raw jsonb not null default '{}'::jsonb,                          -- columnas originales (acceso restringido)
  opportunity_id uuid references public.opportunities (id) on delete set null,
  attempts integer not null default 0,
  error_code text,
  updated_at timestamptz not null default now(),
  unique (batch_id, row_no)
);
create index if not exists idx_import_rows_status on public.import_rows (batch_id, status);
create table if not exists public.import_issues (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.import_batches (id) on delete cascade,
  row_no integer,
  severity text not null check (severity in ('info', 'warning', 'error')),
  code text not null,
  field text,
  message text,
  created_at timestamptz not null default now()
);
create index if not exists idx_import_issues_batch on public.import_issues (batch_id, severity);

create table if not exists public.audit_log (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid,
  actor_id uuid,
  action text not null,
  entity text,
  entity_id uuid,
  detail jsonb not null default '{}'::jsonb,
  idempotency_key text,
  created_at timestamptz not null default now()
);
create unique index if not exists uq_audit_idem on public.audit_log (idempotency_key) where idempotency_key is not null;
create index if not exists idx_audit_org on public.audit_log (organization_id, created_at desc);

-- ---------------------------------------------------------------------------
-- 6. Tablas reutilizadas (se crean si no existen; se amplían si existen)
-- ---------------------------------------------------------------------------
create table if not exists public.channels (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code in ('whatsapp', 'messenger', 'instagram', 'email')),
  name text not null
);
insert into public.channels (code, name) values
  ('whatsapp', 'WhatsApp'), ('messenger', 'Messenger'), ('instagram', 'Instagram'), ('email', 'Correo electrónico')
on conflict (code) do nothing;

create table if not exists public.channel_accounts (
  id uuid primary key default gen_random_uuid(),
  channel_id uuid not null references public.channels (id) on delete restrict,
  display_name text not null,
  external_account_id text,
  phone_number text,
  email_address text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (channel_id, external_account_id)
);
alter table public.channel_accounts add column if not exists organization_id uuid references public.organizations (id) on delete restrict;
alter table public.channel_accounts add column if not exists project_id uuid references public.projects (id) on delete restrict;
alter table public.channel_accounts add column if not exists connection_id uuid references public.integration_connections (id) on delete set null;

create table if not exists public.seller_identities (
  id uuid primary key default gen_random_uuid(),
  empleado_id uuid not null references public.empleados (id) on delete restrict,
  provider text not null,
  external_id text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.seller_identities add column if not exists organization_id uuid references public.organizations (id) on delete restrict;
alter table public.seller_identities add column if not exists is_verified boolean not null default true;
update public.seller_identities set organization_id = (select id from public.organizations where slug = 'escapparate') where organization_id is null;
create unique index if not exists uq_seller_identity_scoped on public.seller_identities
  (coalesce(organization_id, '00000000-0000-0000-0000-000000000000'::uuid), provider, external_id);

-- Historial comercial ÚNICO (toques, notas, cambios, citas, tickets, contratos, pagos)
create table if not exists public.interactions (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid references public.leads (id) on delete restrict,
  empleado_id uuid references public.empleados (id) on delete restrict,
  actor_id uuid references public.empleados (id) on delete restrict,
  interaction_type text not null,
  occurred_at timestamptz,
  recorded_at timestamptz not null default now(),
  notes text,
  reason text,
  origin text not null default 'manual',
  external_reference text,
  idempotency_key text,
  correction_of uuid references public.interactions (id)
);
alter table public.interactions add column if not exists organization_id uuid references public.organizations (id) on delete restrict;
alter table public.interactions add column if not exists project_id uuid references public.projects (id) on delete restrict;
alter table public.interactions add column if not exists opportunity_id uuid references public.opportunities (id) on delete restrict;
alter table public.interactions add column if not exists seq integer;
alter table public.interactions add column if not exists date_only boolean not null default false;
alter table public.interactions add column if not exists media_code text;
alter table public.interactions add column if not exists response_outcome text;
alter table public.interactions add column if not exists handled_by_kind text not null default 'unknown';
alter table public.interactions add column if not exists stage_to_id uuid references public.journey_stages (id);
alter table public.interactions add column if not exists payload jsonb;
alter table public.interactions add column if not exists source_batch_id uuid;
alter table public.interactions add column if not exists source_ref text;
do $$
declare r record;
begin
  alter table public.interactions alter column lead_id drop not null;
  alter table public.interactions alter column empleado_id drop not null;
  alter table public.interactions alter column occurred_at drop not null;
  for r in select conname from pg_constraint
           where conrelid = 'public.interactions'::regclass and contype = 'c'
             and pg_get_constraintdef(oid) ~ '(interaction_type|origin)'
             and conname not in ('interactions_type_chk', 'interactions_origin_chk') loop
    execute format('alter table public.interactions drop constraint %I', r.conname);
  end loop;
  if not exists (select 1 from pg_constraint where conname = 'interactions_type_chk') then
    alter table public.interactions add constraint interactions_type_chk check (interaction_type in
      ('call','meeting','message','note','followup','touch','milestone','stage_change','assignment_change',
       'appointment','ticket','alert','contract','payment','commercial_event','classification_change'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'interactions_origin_chk') then
    alter table public.interactions add constraint interactions_origin_chk check (origin in
      ('manual','ai_agent','external_integration','import','system'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'interactions_handled_chk') then
    alter table public.interactions add constraint interactions_handled_chk check (handled_by_kind in ('human','ai','automation','unknown'));
  end if;
end $$;
create unique index if not exists uq_interactions_idem on public.interactions (idempotency_key) where idempotency_key is not null;
create index if not exists idx_interactions_opp on public.interactions (opportunity_id, occurred_at desc nulls last, seq);

create table if not exists public.appointments (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid references public.leads (id) on delete restrict,
  empleado_id uuid not null references public.empleados (id) on delete restrict,
  title text not null,
  starts_at timestamptz not null,
  ends_at timestamptz,
  timezone text not null,
  modality text check (modality in ('presencial', 'virtual', 'telefonica')),
  location text,
  meeting_url text,
  status text not null default 'scheduled' check (status in ('scheduled', 'confirmed', 'completed', 'cancelled')),
  notes text,
  product_id uuid references public.products (id),
  campaign_id uuid references public.campaigns (id),
  idempotency_key text,
  created_by uuid references public.empleados (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at is null or ends_at > starts_at)
);
alter table public.appointments add column if not exists organization_id uuid references public.organizations (id) on delete restrict;
alter table public.appointments add column if not exists project_id uuid references public.projects (id) on delete restrict;
alter table public.appointments add column if not exists opportunity_id uuid references public.opportunities (id) on delete restrict;
alter table public.appointments alter column lead_id drop not null;
create index if not exists idx_appt_opp on public.appointments (opportunity_id);
create index if not exists idx_appt_start on public.appointments (starts_at);

create table if not exists public.tickets (
  id uuid primary key default gen_random_uuid(),
  lead_id uuid references public.leads (id) on delete restrict,
  empleado_id uuid not null references public.empleados (id) on delete restrict,
  subject text not null,
  description text,
  status text not null default 'open' check (status in ('open', 'in_progress', 'closed')),
  idempotency_key text,
  created_by uuid references public.empleados (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  closed_at timestamptz
);
alter table public.tickets add column if not exists organization_id uuid references public.organizations (id) on delete restrict;
alter table public.tickets add column if not exists project_id uuid references public.projects (id) on delete restrict;
alter table public.tickets add column if not exists opportunity_id uuid references public.opportunities (id) on delete restrict;
alter table public.tickets alter column lead_id drop not null;
create index if not exists idx_tickets_opp on public.tickets (opportunity_id);

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  channel_account_id uuid not null references public.channel_accounts (id) on delete restrict,
  lead_id uuid references public.leads (id) on delete restrict,
  external_conversation_id text not null,
  contact_label text,
  last_message_at timestamptz,
  last_message_preview text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (channel_account_id, external_conversation_id)
);
alter table public.conversations add column if not exists organization_id uuid references public.organizations (id) on delete restrict;
alter table public.conversations add column if not exists project_id uuid references public.projects (id) on delete restrict;
alter table public.conversations add column if not exists opportunity_id uuid references public.opportunities (id) on delete set null;
alter table public.conversations add column if not exists contact_id uuid references public.contacts (id) on delete set null;
alter table public.conversations add column if not exists connection_id uuid references public.integration_connections (id) on delete set null;
alter table public.conversations add column if not exists assigned_to uuid references public.empleados (id) on delete set null;
alter table public.conversations add column if not exists controller text not null default 'none';
alter table public.conversations add column if not exists controller_lease_until timestamptz;
alter table public.conversations add column if not exists origin text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'conversations_controller_chk') then
    alter table public.conversations add constraint conversations_controller_chk check (controller in ('none', 'human', 'vambe_bot', 'n8n_agent'));
  end if;
end $$;
create index if not exists idx_conv_opp on public.conversations (opportunity_id);
create index if not exists idx_conv_last on public.conversations (last_message_at desc);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations (id) on delete restrict,
  external_message_id text not null,
  direction text not null check (direction in ('inbound', 'outbound')),
  message_type text not null default 'text',
  body text,
  sent_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (conversation_id, external_message_id)
);
alter table public.messages add column if not exists handled_by text not null default 'contact';
alter table public.messages add column if not exists delivery_status text not null default 'received';
alter table public.messages add column if not exists sender_empleado_id uuid references public.empleados (id) on delete set null;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'messages_handled_chk') then
    alter table public.messages add constraint messages_handled_chk check (handled_by in ('contact', 'human', 'ai', 'automation'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'messages_delivery_chk') then
    alter table public.messages add constraint messages_delivery_chk check (delivery_status in ('received', 'draft', 'approved', 'rejected', 'sent', 'failed'));
  end if;
end $$;
create index if not exists idx_messages_conv_time on public.messages (conversation_id, sent_at);

create table if not exists public.message_attachments (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.messages (id) on delete restrict,
  bucket text not null default 'chat-attachments',
  storage_path text not null,
  file_name text,
  mime_type text,
  size_bytes bigint,
  created_at timestamptz not null default now()
);

create table if not exists public.external_events (
  id uuid primary key default gen_random_uuid(),
  provider text not null,
  event_type text not null,
  idempotency_key text not null,
  payload jsonb not null default '{}'::jsonb,
  status text not null default 'received' check (status in ('received', 'processed', 'failed')),
  result jsonb,
  error text,
  received_at timestamptz not null default now(),
  processed_at timestamptz,
  unique (provider, idempotency_key)
);
alter table public.external_events add column if not exists organization_id uuid references public.organizations (id) on delete restrict;
alter table public.external_events add column if not exists connection_id uuid references public.integration_connections (id) on delete set null;
alter table public.external_events add column if not exists attempts integer not null default 0;
alter table public.external_events add column if not exists lease_until timestamptz;

-- Enlace Pabbly: leads queda como bandeja de entrada (no se lee desde la interfaz)
alter table public.leads add column if not exists opportunity_id uuid references public.opportunities (id) on delete set null;

-- ---------------------------------------------------------------------------
-- 7. Triggers
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['prospect_companies', 'contacts', 'opportunities', 'contracts', 'appointments', 'tickets', 'conversations'] loop
    if not exists (select 1 from pg_trigger where tgname = 'trg_' || t || '_updated_at' and tgrelid = ('public.' || t)::regclass) then
      execute format('create trigger %I before update on public.%I for each row execute function public.crm_touch_updated_at()', 'trg_' || t || '_updated_at', t);
    end if;
  end loop;
  -- Historial inmutable (UPDATE, DELETE y TRUNCATE)
  foreach t in array array['interactions', 'opportunity_stage_history', 'audit_log'] loop
    execute format('drop trigger if exists %I on public.%I', 'trg_' || t || '_immutable', t);
    execute format('drop trigger if exists %I on public.%I', 'trg_' || t || '_notruncate', t);
    execute format('create trigger %I before update or delete on public.%I for each row execute function public.crm_immutable()', 'trg_' || t || '_immutable', t);
    execute format('create trigger %I before truncate on public.%I for each statement execute function public.crm_immutable()', 'trg_' || t || '_notruncate', t);
  end loop;
end $$;

-- El responsable de origen no se pierde tras reasignaciones internas.
create or replace function public.crm_keep_origin_owner()
returns trigger language plpgsql as $$
begin
  if old.origin_owner_id is not null and new.origin_owner_id is distinct from old.origin_owner_id then
    raise exception 'origin_owner_immutable' using errcode = '42501';
  end if;
  if old.origin_owner_label is not null and new.origin_owner_label is distinct from old.origin_owner_label then
    raise exception 'origin_owner_immutable' using errcode = '42501';
  end if;
  return new;
end $$;
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_opp_origin_owner' and tgrelid = 'public.opportunities'::regclass) then
    create trigger trg_opp_origin_owner before update on public.opportunities for each row execute function public.crm_keep_origin_owner();
  end if;
end $$;

-- Última interacción real (reemplaza las funciones de 002; mismos nombres de trigger)
create or replace function public.crm_bump_from_interaction()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.occurred_at is not null and new.interaction_type in ('touch','call','meeting','message','note','followup','milestone','appointment') then
    if new.opportunity_id is not null then
      update public.opportunities set last_interaction_at = new.occurred_at
      where id = new.opportunity_id and (last_interaction_at is null or last_interaction_at < new.occurred_at);
    end if;
    if new.lead_id is not null and exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'leads' and column_name = 'last_interaction_at') then
      execute 'update public.leads set last_interaction_at = $1 where id = $2 and (last_interaction_at is null or last_interaction_at < $1)' using new.occurred_at, new.lead_id;
    end if;
  end if;
  return null;
end $$;
create or replace function public.crm_bump_from_message()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare v_opp uuid;
begin
  select c.opportunity_id into v_opp from public.conversations c where c.id = new.conversation_id;
  if v_opp is not null then
    update public.opportunities set last_interaction_at = new.sent_at
    where id = v_opp and (last_interaction_at is null or last_interaction_at < new.sent_at);
  end if;
  return null;
end $$;
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_interactions_bump' and tgrelid = 'public.interactions'::regclass) then
    create trigger trg_interactions_bump after insert on public.interactions for each row execute function public.crm_bump_from_interaction();
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'trg_messages_bump' and tgrelid = 'public.messages'::regclass) then
    create trigger trg_messages_bump after insert on public.messages for each row execute function public.crm_bump_from_message();
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 8. Vista operativa de oportunidades (security_invoker: respeta RLS del usuario)
-- ---------------------------------------------------------------------------
create or replace view public.v_opportunities with (security_invoker = true) as
select
  o.id, o.organization_id, o.project_id, o.company_id, o.lead_id, o.campaign_id,
  o.next_action_text, o.next_action_on, o.decision_status, o.lost_reason, o.esg_motivator, o.origin_lot, o.origin_kind,
  o.origin_owner_id, o.origin_owner_label, o.entered_crm_on, o.last_interaction_at, o.data_origin,
  o.source_record_id, o.created_at, o.updated_at, o.archived_at, o.notes, o.legacy_control,
  pr.name as project_name, c.name as company_name, c.sector,
  st.id as stage_id, st.code as stage_code, st.name as stage_name, st.sort_order as stage_order, st.outcome as stage_outcome,
  coalesce(o.temperature_override, st.default_temperature) as temperature,
  (o.temperature_override is not null) as temperature_is_manual,
  sdr.empleado_id as sdr_id, sdr.assignee_label as sdr_name,
  cl.empleado_id as closer_id, cl.assignee_label as closer_name,
  ops.empleado_id as ops_id, ops.assignee_label as ops_name,
  (coalesce(sdr.empleado_id, cl.empleado_id, ops.empleado_id) is null) as is_available,
  ((sdr.id is not null and sdr.empleado_id is null) or (cl.id is not null and cl.empleado_id is null) or (ops.id is not null and ops.empleado_id is null)) as needs_review,
  pc.full_name as contact_name, pc.email as contact_email, pc.phone as contact_phone,
  case when st.outcome <> 'open' then null
       when o.next_action_on is null then 'SIN_FECHA'
       when o.next_action_on < (now() at time zone pr.timezone)::date then 'VENCIDA'
       when o.next_action_on = (now() at time zone pr.timezone)::date then 'HOY'
       else 'EN_TIEMPO' end as alert_auto,
  case when st.outcome <> 'open' then null
       when ma.has then case when ma.due_on is null then 'MANUAL_SIN_FECHA'
                             when ma.due_on < (now() at time zone pr.timezone)::date then 'MANUAL_VENCIDA'
                             when ma.due_on = (now() at time zone pr.timezone)::date then 'MANUAL_HOY'
                             else 'MANUAL_PENDIENTE' end
       when o.next_action_on is null then 'SIN_FECHA'
       when o.next_action_on < (now() at time zone pr.timezone)::date then 'VENCIDA'
       when o.next_action_on = (now() at time zone pr.timezone)::date then 'HOY'
       else 'EN_TIEMPO' end as alert_effective,
  coalesce(ma.has, false) as has_manual_alert, ma.reason as manual_alert_reason, ma.due_on as manual_alert_due,
  coalesce(ct.status, 'none') as contract_status,
  mo.agreed_total, mo.projected_total, mo.reference_total, mo.paid_total, mo.pending_total, mo.currency, mo.by_currency,
  case when mo.any_paid then case when mo.all_covered then 'paid' else 'partial' end
       when mo.any_pending then 'to_confirm'
       else coalesce(o.reported_payment_status, 'none') end as payment_status,
  tc.touches_total, tc.touches_completed, tc.last_touch_at, tc.last_media, tc.last_outcome, tc.last_handled_by,
  (select string_agg(p.name, ', ' order by p.name) from public.opportunity_products op join public.products p on p.id = op.product_id where op.opportunity_id = o.id) as product_names
from public.opportunities o
join public.projects pr on pr.id = o.project_id
join public.prospect_companies c on c.id = o.company_id
join public.journey_stages st on st.id = o.journey_stage_id
left join public.opportunity_assignments sdr on sdr.opportunity_id = o.id and sdr.role = 'sdr' and sdr.is_current
left join public.opportunity_assignments cl on cl.opportunity_id = o.id and cl.role = 'closer' and cl.is_current
left join public.opportunity_assignments ops on ops.opportunity_id = o.id and ops.role = 'operations' and ops.is_current
left join lateral (
  select ct2.full_name,
    (select cp.value from public.contact_points cp where cp.contact_id = ct2.id and cp.kind = 'email' order by cp.is_primary desc, cp.created_at limit 1) as email,
    (select cp.value from public.contact_points cp where cp.contact_id = ct2.id and cp.kind in ('phone', 'whatsapp') order by cp.is_primary desc, cp.created_at limit 1) as phone
  from public.opportunity_contacts oc join public.contacts ct2 on ct2.id = oc.contact_id
  where oc.opportunity_id = o.id and oc.role = 'primary' limit 1) pc on true
left join lateral (
  select true as has, a.due_on, a.reason from public.opportunity_alerts a
  where a.opportunity_id = o.id and a.status = 'pending' order by a.due_on nulls first limit 1) ma on true
left join lateral (
  select u.s as status from unnest(array['signed', 'confirmed_in_base', 'sent', 'draft', 'not_sent', 'cancelled']) with ordinality u(s, n)
  where exists (select 1 from public.contracts k where k.opportunity_id = o.id and k.status = u.s) order by u.n limit 1) ct on true
left join lateral (
  -- Los importes se agrupan por moneda: nunca se suman ni se comparan monedas distintas.
  select
    case when count(*) = 0 then null when count(*) = 1 then max(x.cur) else 'MIXTA' end as currency,
    case when count(*) = 1 then sum(x.agreed) end as agreed_total,
    case when count(*) = 1 then sum(x.projected) end as projected_total,
    case when count(*) = 1 then sum(x.reference) end as reference_total,
    case when count(*) = 1 then sum(x.paid) end as paid_total,
    case when count(*) = 1 then sum(x.pending) end as pending_total,
    coalesce(bool_or(x.paid > 0), false) as any_paid,
    coalesce(bool_or(x.pending > 0), false) as any_pending,
    coalesce(bool_or(x.agreed > 0), false) and coalesce(bool_and(x.agreed = 0 or x.paid >= x.agreed), false) as all_covered,
    coalesce(jsonb_object_agg(x.cur, jsonb_build_object('agreed', x.agreed, 'projected', x.projected, 'reference', x.reference, 'paid', x.paid, 'pending', x.pending)), '{}'::jsonb) as by_currency
  from (
    select u.cur, sum(u.agreed) agreed, sum(u.projected) projected, sum(u.reference) reference, sum(u.paid) paid, sum(u.pending) pending
    from (
      select k.currency cur, coalesce(k.agreed_amount, 0) agreed, 0::numeric projected, 0::numeric reference, 0::numeric paid, 0::numeric pending
        from public.contracts k where k.opportunity_id = o.id and k.status <> 'cancelled'
      union all select v.currency, 0, case when v.kind = 'projected' then v.amount else 0 end, case when v.kind = 'catalog_reference' then v.amount else 0 end, 0, 0
        from public.opportunity_valuations v where v.opportunity_id = o.id
      union all select y.currency, 0, 0, 0, case when y.status = 'confirmed' then y.amount else 0 end, case when y.status = 'to_confirm' then y.amount else 0 end
        from public.payments y where y.opportunity_id = o.id and y.status <> 'cancelled') u
    group by u.cur) x) mo on true
left join lateral (
  select
    count(*) as touches_total,
    count(*) filter (where i.media_code is not null and i.response_outcome is not null) as touches_completed,
    (select i2.occurred_at from public.interactions i2 where i2.opportunity_id = o.id and i2.interaction_type = 'touch' and i2.media_code is not null and i2.response_outcome is not null order by i2.occurred_at desc nulls last, i2.seq desc nulls last limit 1) as last_touch_at,
    (select i2.media_code from public.interactions i2 where i2.opportunity_id = o.id and i2.interaction_type = 'touch' and i2.media_code is not null and i2.response_outcome is not null order by i2.occurred_at desc nulls last, i2.seq desc nulls last limit 1) as last_media,
    (select i2.response_outcome from public.interactions i2 where i2.opportunity_id = o.id and i2.interaction_type = 'touch' and i2.media_code is not null and i2.response_outcome is not null order by i2.occurred_at desc nulls last, i2.seq desc nulls last limit 1) as last_outcome,
    (select i2.handled_by_kind from public.interactions i2 where i2.opportunity_id = o.id and i2.interaction_type = 'touch' and i2.media_code is not null and i2.response_outcome is not null order by i2.occurred_at desc nulls last, i2.seq desc nulls last limit 1) as last_handled_by
  from public.interactions i where i.opportunity_id = o.id and i.interaction_type = 'touch') tc on true;

-- ---------------------------------------------------------------------------
-- 9. Funciones auxiliares internas (sin EXECUTE para roles de aplicación)
-- ---------------------------------------------------------------------------
create or replace function public.crm_opp_access(p_opp uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and exists (
    select 1 from public.opportunities o where o.id = p_opp and (
      public.crm_has_role(o.organization_id, o.project_id, array['admin', 'supervisor'])
      or (public.crm_is_member(o.organization_id, o.project_id) and exists (
            select 1 from public.opportunity_assignments a
            where a.opportunity_id = o.id and a.is_current and a.empleado_id = auth.uid()))));
$$;
-- Escritura comercial: admin/supervisor/vendedor con acceso (el practicante solo lee y registra toques)
create or replace function public.crm_opp_can_write(p_opp uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select public.crm_opp_access(p_opp) and exists (
    select 1 from public.opportunities o where o.id = p_opp
      and public.crm_has_role(o.organization_id, o.project_id, array['admin', 'supervisor', 'vendedor']));
$$;
create or replace function public.crm_member_eligible(p_emp uuid, p_org uuid, p_project uuid, p_skill text)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.memberships m
    where m.empleado_id = p_emp and m.is_active and m.organization_id = p_org
      and (m.project_id is null or m.project_id = p_project)
      and (m.role in ('admin', 'supervisor') or (m.role in ('vendedor', 'practicante') and p_skill = any (m.skills))));
$$;
create or replace function public.crm_audit(p_org uuid, p_action text, p_entity text, p_id uuid, p_detail jsonb, p_key text default null)
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.audit_log (organization_id, actor_id, action, entity, entity_id, detail, idempotency_key)
  values (p_org, auth.uid(), p_action, p_entity, p_id, coalesce(p_detail, '{}'::jsonb), p_key)
  on conflict do nothing;
$$;
create or replace function public.crm_log(p_opp uuid, p_type text, p_occurred timestamptz, p_notes text, p_reason text,
  p_origin text, p_payload jsonb default null, p_key text default null, p_media text default null, p_outcome text default null,
  p_handled text default 'human', p_seq integer default null, p_date_only boolean default false, p_stage uuid default null,
  p_actor uuid default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; v_id uuid;
begin
  select * into o from public.opportunities where id = p_opp;
  if not found then raise exception 'opportunity_not_found' using errcode = 'P0002'; end if;
  insert into public.interactions (organization_id, project_id, opportunity_id, lead_id, empleado_id, actor_id, interaction_type,
      occurred_at, notes, reason, origin, payload, idempotency_key, media_code, response_outcome, handled_by_kind, seq, date_only, stage_to_id)
  values (o.organization_id, o.project_id, o.id, o.lead_id, coalesce(p_actor, auth.uid()), coalesce(p_actor, auth.uid()), p_type, p_occurred, p_notes, p_reason, p_origin,
      p_payload, p_key, p_media, p_outcome, coalesce(p_handled, 'unknown'), p_seq, p_date_only, p_stage)
  on conflict (idempotency_key) where idempotency_key is not null do nothing
  returning id into v_id;
  if v_id is null and p_key is not null then select id into v_id from public.interactions where idempotency_key = p_key; end if;
  return v_id;
end $$;
create or replace function public.crm_resolve_member(p_org uuid, p_project uuid, p_label text, p_skill text)
returns uuid language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_n text := public.crm_norm(p_label); v_id uuid; v_cnt int;
begin
  if v_n is null then return null; end if;
  -- 1) Identidad verificada (alias registrado por un administrador)
  select si.empleado_id into v_id from public.seller_identities si
  where si.provider = 'alias' and si.external_id = v_n and si.is_active and si.is_verified
    and (si.organization_id is null or si.organization_id = p_org)
  limit 1;
  if v_id is not null and public.crm_member_eligible(v_id, p_org, p_project, p_skill) then return v_id; end if;
  -- 2) Nombre exacto normalizado, único y autorizado en el proyecto
  select count(*), min(e.id::text)::uuid into v_cnt, v_id from public.empleados e
  where public.crm_norm(e.nombre) = v_n and public.crm_member_eligible(e.id, p_org, p_project, p_skill);
  if v_cnt = 1 then return v_id; end if;
  return null;
end $$;

-- ---------------------------------------------------------------------------
-- 10. Contexto, directorio y filtros
-- ---------------------------------------------------------------------------
create or replace function public.crm_my_context()
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'user_id', auth.uid(),
    'role', public.crm_user_role(auth.uid()),
    'memberships', coalesce((select jsonb_agg(jsonb_build_object(
        'organization_id', m.organization_id, 'organization', o.name, 'project_id', m.project_id,
        'role', m.role, 'skills', m.skills)) from public.memberships m join public.organizations o on o.id = m.organization_id
        where m.empleado_id = auth.uid() and m.is_active), '[]'::jsonb),
    'projects', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'organization_id', p.organization_id,
        'timezone', p.timezone) order by p.name) from public.projects p
        where p.is_active and public.crm_is_member(p.organization_id, p.id)), '[]'::jsonb));
$$;

create or replace function public.crm_list_assignable(p_project uuid, p_role text default null)
returns table (id uuid, nombre text, role text, skills text[])
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_org uuid := public.crm_project_org(p_project);
begin
  if v_org is null or not public.crm_is_member(v_org, p_project) then raise exception 'forbidden' using errcode = '42501'; end if;
  return query
    select e.id, e.nombre::text, min(m.role)::text,
           array(select distinct s from public.memberships m2 cross join lateral unnest(m2.skills) s
                 where m2.empleado_id = e.id and m2.is_active and m2.organization_id = v_org)
    from public.memberships m join public.empleados e on e.id = m.empleado_id
    where m.is_active and m.organization_id = v_org and (m.project_id is null or m.project_id = p_project)
      and m.role in ('admin', 'supervisor', 'vendedor')
      and (p_role is null or m.role in ('admin', 'supervisor') or p_role = any (m.skills))
    group by e.id, e.nombre order by e.nombre;
end $$;

-- Filtro único reutilizado por búsqueda y asignación masiva (la cantidad NO depende de la paginación)
create or replace function public.crm_filter_ids(p jsonb, p_projects uuid[])
returns setof uuid language sql stable set search_path = public, pg_temp as $$
  select v.id from public.v_opportunities v
  where v.project_id = any (p_projects) and v.archived_at is null
    and (nullif(p->>'project_id', '') is null or v.project_id = (p->>'project_id')::uuid)
    and (nullif(p->>'q', '') is null or v.company_name ilike '%' || (p->>'q') || '%' or v.source_record_id ilike '%' || (p->>'q') || '%'
         or exists (select 1 from public.opportunity_contacts oc join public.contacts ct on ct.id = oc.contact_id
                    left join public.contact_points cp on cp.contact_id = ct.id
                    where oc.opportunity_id = v.id
                      and (ct.full_name ilike '%' || (p->>'q') || '%' or cp.value ilike '%' || (p->>'q') || '%'
                           or (length(regexp_replace(p->>'q', '\D', '', 'g')) >= 4
                               and cp.normalized_value like '%' || regexp_replace(p->>'q', '\D', '', 'g') || '%'))))
    and (coalesce(p->>'view', 'all') = 'all'
         or (p->>'view' = 'available' and v.is_available)
         or (p->>'view' = 'review' and v.needs_review)
         or (p->>'view' = 'mine' and auth.uid() in (v.sdr_id, v.closer_id, v.ops_id)))
    and (jsonb_array_length(coalesce(p->'owner_ids', '[]'::jsonb)) = 0 or exists (
           select 1 from jsonb_array_elements_text(p->'owner_ids') x(id)
           where case coalesce(p->>'owner_role', 'any')
                   when 'sdr' then v.sdr_id::text = x.id when 'closer' then v.closer_id::text = x.id
                   when 'operations' then v.ops_id::text = x.id
                   else x.id in (v.sdr_id::text, v.closer_id::text, v.ops_id::text, v.origin_owner_id::text) end))
    and (jsonb_array_length(coalesce(p->'stage_ids', '[]'::jsonb)) = 0 or v.stage_id::text in (select jsonb_array_elements_text(p->'stage_ids')))
    and (jsonb_array_length(coalesce(p->'temperatures', '[]'::jsonb)) = 0 or v.temperature in (select jsonb_array_elements_text(p->'temperatures')))
    and (nullif(p->>'sector', '') is null or v.sector ilike (p->>'sector'))
    and (nullif(p->>'origin_lot', '') is null or v.origin_lot ilike '%' || (p->>'origin_lot') || '%')
    and (nullif(p->>'origin_kind', '') is null or v.origin_kind = p->>'origin_kind')
    and (nullif(p->>'campaign_id', '') is null or v.campaign_id = (p->>'campaign_id')::uuid)
    and (nullif(p->>'product_id', '') is null or exists (select 1 from public.opportunity_products op where op.opportunity_id = v.id and op.product_id = (p->>'product_id')::uuid))
    and (nullif(p->>'outcome', '') is null or v.last_outcome = p->>'outcome')
    and (nullif(p->>'contract_status', '') is null or v.contract_status = p->>'contract_status')
    and (nullif(p->>'payment_status', '') is null or v.payment_status = p->>'payment_status')
    and (nullif(p->>'alert', '') is null or v.alert_effective = p->>'alert' or (p->>'alert' = 'MANUAL' and v.has_manual_alert))
    and (nullif(p->>'sales', '') is null
         or (p->>'sales' = 'confirmed' and v.contract_status in ('signed', 'confirmed_in_base'))
         or (p->>'sales' = 'cancelled' and exists (select 1 from public.contracts k where k.opportunity_id = v.id and k.status = 'cancelled')))
    and (nullif(p->>'contacted', '') is null
         or (p->>'contacted' = 'never' and coalesce(v.touches_total, 0) = 0 and v.last_interaction_at is null)
         or (p->>'contacted' = 'ever' and (coalesce(v.touches_total, 0) > 0 or v.last_interaction_at is not null)))
    and (nullif(p->>'human_from', '') is null and nullif(p->>'human_to', '') is null or (
           select max(i.occurred_at) from public.interactions i where i.opportunity_id = v.id and i.handled_by_kind = 'human' and i.occurred_at is not null
             and i.interaction_type in ('touch', 'call', 'meeting', 'message', 'followup'))
           between coalesce(nullif(p->>'human_from', '')::timestamptz, '-infinity'::timestamptz) and coalesce(nullif(p->>'human_to', '')::timestamptz, 'infinity'::timestamptz))
    and (nullif(p->>'channel_account_ids', '') is null or jsonb_array_length(p->'channel_account_ids') = 0 or exists (
           select 1 from public.conversations cv where cv.opportunity_id = v.id
             and cv.channel_account_id::text in (select jsonb_array_elements_text(p->'channel_account_ids'))))
    and (nullif(p->>'created_from', '') is null or v.created_at::date >= (p->>'created_from')::date)
    and (nullif(p->>'created_to', '') is null or v.created_at::date <= (p->>'created_to')::date)
    and (nullif(p->>'interaction_from', '') is null or v.last_interaction_at >= (p->>'interaction_from')::timestamptz)
    and (nullif(p->>'interaction_to', '') is null or v.last_interaction_at <= (p->>'interaction_to')::timestamptz)
$$;

create or replace function public.crm_search_opportunities(p_filter jsonb default '{}', p_limit integer default 10, p_offset integer default 0)
returns jsonb language plpgsql stable set search_path = public, pg_temp as $$
declare v_scope uuid[]; v_total bigint; v_rows jsonb; v_sort text := coalesce(p_filter->>'sort', 'created');
begin
  select coalesce(array_agg(id), '{}') into v_scope from public.projects;     -- limitado por RLS
  select count(*) into v_total from public.crm_filter_ids(coalesce(p_filter, '{}'), v_scope);
  select coalesce(jsonb_agg(to_jsonb(x) order by x.rn), '[]'::jsonb) into v_rows from (
    select v.*, row_number() over (
      order by (case v_sort when 'last' then v.last_interaction_at end) desc nulls last,
               (case v_sort when 'next' then v.next_action_on end) asc nulls last,
               (case v_sort when 'stage' then v.stage_order end) asc nulls last,
               (case v_sort when 'company' then v.company_name end) asc nulls last,
               v.created_at desc, v.id) as rn
    from public.v_opportunities v
    where v.id in (select public.crm_filter_ids(coalesce(p_filter, '{}'), v_scope))
    order by rn limit least(greatest(p_limit, 1), 200) offset greatest(p_offset, 0)) x;
  return jsonb_build_object('total', v_total, 'rows', v_rows);
end $$;

-- Prospectos disponibles con información LIMITADA (sin contacto ni notas)
create or replace function public.crm_list_available(p_filter jsonb default '{}', p_limit integer default 20, p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_scope uuid[]; v_total bigint; v_rows jsonb;
begin
  select coalesce(array_agg(p.id), '{}') into v_scope from public.projects p
  where p.is_active and public.crm_has_role(p.organization_id, p.id, array['admin', 'supervisor', 'vendedor']);
  select count(*) into v_total from public.v_opportunities v
  where v.project_id = any (v_scope) and v.is_available and v.archived_at is null
    and (nullif(p_filter->>'project_id', '') is null or v.project_id = (p_filter->>'project_id')::uuid)
    and (nullif(p_filter->>'q', '') is null or v.company_name ilike '%' || (p_filter->>'q') || '%');
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_rows from (
    select v.id, v.project_id, v.project_name, v.company_name, v.sector, v.stage_name, v.temperature, v.origin_lot, v.created_at, v.needs_review
    from public.v_opportunities v
    where v.project_id = any (v_scope) and v.is_available and v.archived_at is null
      and (nullif(p_filter->>'project_id', '') is null or v.project_id = (p_filter->>'project_id')::uuid)
      and (nullif(p_filter->>'q', '') is null or v.company_name ilike '%' || (p_filter->>'q') || '%')
    order by v.created_at desc, v.id limit least(greatest(p_limit, 1), 100) offset greatest(p_offset, 0)) x;
  return jsonb_build_object('total', v_total, 'rows', v_rows);
end $$;

-- ---------------------------------------------------------------------------
-- 11. Asignación (transaccional, sin duplicados concurrentes)
-- ---------------------------------------------------------------------------
create or replace function public.crm_assign_opportunities(
  p_filter jsonb, p_ids uuid[], p_limit integer, p_to uuid, p_role text,
  p_reason text default null, p_overwrite boolean default false, p_key text default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_scope uuid[]; v_ids uuid[]; v_ok uuid[]; v_cand bigint; v_n int := 0; v_name text; v_prev jsonb;
  v_cap constant int := 20000;
begin
  if auth.uid() is null then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_role not in ('sdr', 'closer', 'operations') then raise exception 'invalid_role' using errcode = '22023'; end if;
  if p_to is null then raise exception 'invalid_responsible' using errcode = '22023'; end if;
  if p_limit is not null and p_limit < 1 then raise exception 'invalid_limit' using errcode = '22023'; end if;
  if p_overwrite and coalesce(btrim(p_reason), '') = '' then raise exception 'assignment_reason_required' using errcode = '22023'; end if;
  if p_key is not null then
    select detail into v_prev from public.audit_log where idempotency_key = 'assign:' || p_key;
    if found then return v_prev || jsonb_build_object('replayed', true); end if;
  end if;
  select coalesce(array_agg(p.id), '{}') into v_scope from public.projects p
  where public.crm_is_manager(p.organization_id, p.id);
  if coalesce(array_length(v_scope, 1), 0) = 0 then raise exception 'forbidden' using errcode = '42501'; end if;
  select e.nombre into v_name from public.empleados e where e.id = p_to;
  if v_name is null then raise exception 'invalid_responsible' using errcode = '22023'; end if;

  select count(*) into v_cand from public.crm_filter_ids(coalesce(p_filter, '{}'), v_scope) f(id)
  where (p_ids is null or f.id = any (p_ids));

  select coalesce(array_agg(s.id), '{}') into v_ids from (
    select o.id from public.opportunities o
    where o.id in (select f.id from public.crm_filter_ids(coalesce(p_filter, '{}'), v_scope) f(id))
      and (p_ids is null or o.id = any (p_ids))
      and (p_overwrite or not exists (select 1 from public.opportunity_assignments a
            where a.opportunity_id = o.id and a.role = p_role and a.is_current and a.empleado_id is not null))
    order by o.created_at, o.id
    limit least(coalesce(p_limit, v_cap), v_cap)
    for update of o skip locked) s;

  select coalesce(array_agg(o.id), '{}') into v_ok from public.opportunities o
  where o.id = any (v_ids) and public.crm_member_eligible(p_to, o.organization_id, o.project_id, p_role);

  update public.opportunity_assignments set is_current = false, valid_to = now()
  where opportunity_id = any (v_ok) and role = p_role and is_current;
  insert into public.opportunity_assignments (opportunity_id, role, empleado_id, assignee_label, source, reason, assigned_by)
  select u, p_role, p_to, v_name, case when p_ids is not null and array_length(p_ids, 1) = 1 then 'manual' else 'bulk' end, p_reason, auth.uid()
  from unnest(v_ok) u;
  get diagnostics v_n = row_count;
  insert into public.interactions (organization_id, project_id, opportunity_id, empleado_id, actor_id, interaction_type, occurred_at, reason, origin, payload, handled_by_kind)
  select o.organization_id, o.project_id, o.id, auth.uid(), auth.uid(), 'assignment_change', now(), p_reason, 'manual',
         jsonb_build_object('role', p_role, 'to', p_to), 'human'
  from public.opportunities o where o.id = any (v_ok);

  v_prev := jsonb_build_object('candidates', v_cand, 'assigned', v_n, 'ineligible', coalesce(array_length(v_ids, 1), 0) - v_n,
                               'role', p_role, 'to', p_to, 'requested', p_limit);
  perform public.crm_audit((select organization_id from public.projects where id = v_scope[1]), 'assign_opportunities', 'opportunity', null,
                           v_prev, case when p_key is null then null else 'assign:' || p_key end);
  return v_prev;
end $$;

create or replace function public.crm_claim_opportunity(p_id uuid, p_role text default 'sdr')
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; v_name text;
begin
  if auth.uid() is null or p_role not in ('sdr', 'closer', 'operations') then raise exception 'forbidden' using errcode = '42501'; end if;
  select * into o from public.opportunities where id = p_id and archived_at is null for update skip locked;
  if not found then raise exception 'lead_not_available' using errcode = 'P0002'; end if;
  if not public.crm_has_role(o.organization_id, o.project_id, array['admin', 'supervisor', 'vendedor'])
     or not public.crm_member_eligible(auth.uid(), o.organization_id, o.project_id, p_role) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if exists (select 1 from public.opportunity_assignments a where a.opportunity_id = o.id and a.is_current
             and a.role in ('sdr', 'closer', 'operations') and a.empleado_id is not null) then
    raise exception 'lead_not_available' using errcode = 'P0002';
  end if;
  select nombre into v_name from public.empleados where id = auth.uid();
  update public.opportunity_assignments set is_current = false, valid_to = now() where opportunity_id = o.id and role = p_role and is_current;
  insert into public.opportunity_assignments (opportunity_id, role, empleado_id, assignee_label, source, assigned_by)
  values (o.id, p_role, auth.uid(), v_name, 'claim', auth.uid());
  perform public.crm_log(o.id, 'assignment_change', now(), null, 'Autoasignación', 'manual', jsonb_build_object('role', p_role, 'to', auth.uid()));
  return jsonb_build_object('status', 'claimed', 'opportunity_id', o.id);
end $$;

-- Reasignación controlada de UNA oportunidad (gestor, o quien ostenta el rol actualmente)
create or replace function public.crm_reassign_opportunity(p_id uuid, p_role text, p_to uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; v_name text; v_cur uuid;
begin
  if auth.uid() is null or p_role not in ('sdr', 'closer', 'operations') then raise exception 'forbidden' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'assignment_reason_required' using errcode = '22023'; end if;
  select * into o from public.opportunities where id = p_id for update;
  if not found then raise exception 'lead_not_found' using errcode = 'P0002'; end if;
  select a.empleado_id into v_cur from public.opportunity_assignments a where a.opportunity_id = o.id and a.role = p_role and a.is_current;
  -- gestor del proyecto, o quien ostenta HOY ese rol (v_cur no nulo). Sin titular actual solo reasigna un gestor.
  if not (public.crm_is_manager(o.organization_id, o.project_id)
          or (v_cur is not null and v_cur = auth.uid() and public.crm_is_member(o.organization_id, o.project_id))) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if not public.crm_member_eligible(p_to, o.organization_id, o.project_id, p_role) then raise exception 'invalid_responsible' using errcode = '22023'; end if;
  select nombre into v_name from public.empleados where id = p_to;
  update public.opportunity_assignments set is_current = false, valid_to = now() where opportunity_id = o.id and role = p_role and is_current;
  insert into public.opportunity_assignments (opportunity_id, role, empleado_id, assignee_label, source, reason, assigned_by)
  values (o.id, p_role, p_to, v_name, 'manual', p_reason, auth.uid());
  perform public.crm_log(o.id, 'assignment_change', now(), null, p_reason, 'manual', jsonb_build_object('role', p_role, 'from', v_cur, 'to', p_to));
  return jsonb_build_object('status', 'reassigned', 'opportunity_id', o.id);
end $$;

-- ---------------------------------------------------------------------------
-- 12. Journey, historial, seguimiento
-- ---------------------------------------------------------------------------
create or replace function public.crm_set_stage(p_id uuid, p_stage uuid, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; s public.journey_stages%rowtype;
begin
  select * into o from public.opportunities where id = p_id for update;
  if not found then raise exception 'lead_not_found' using errcode = 'P0002'; end if;
  if not public.crm_opp_can_write(p_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  select js.* into s from public.journey_stages js join public.journeys j on j.id = js.journey_id
  where js.id = p_stage and j.project_id = o.project_id and js.is_active;
  if not found then raise exception 'invalid_stage' using errcode = '22023'; end if;
  if s.id = o.journey_stage_id then return jsonb_build_object('status', 'unchanged'); end if;
  if s.requires_reason and coalesce(btrim(p_reason), '') = '' then raise exception 'reason_required' using errcode = '22023'; end if;
  insert into public.opportunity_stage_history (opportunity_id, from_stage_id, to_stage_id, reason, changed_by)
  values (o.id, o.journey_stage_id, s.id, nullif(btrim(p_reason), ''), auth.uid());
  update public.opportunities set journey_stage_id = s.id,
    lost_reason = case when s.outcome = 'lost' then nullif(btrim(p_reason), '') else lost_reason end where id = o.id;
  perform public.crm_log(o.id, 'stage_change', now(), null, nullif(btrim(p_reason), ''), 'manual',
                         jsonb_build_object('from', o.journey_stage_id, 'to', s.id, 'to_name', s.name), null, null, null, 'human', null, false, s.id);
  return jsonb_build_object('status', 'changed', 'stage', s.name);
end $$;

create or replace function public.crm_register_touch(
  p_opp uuid, p_occurred_at timestamptz, p_date_only boolean, p_media text, p_outcome text, p_note text default null,
  p_stage uuid default null, p_next_text text default null, p_next_on date default null, p_key text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; v_seq int; v_id uuid;
begin
  select * into o from public.opportunities where id = p_opp for update;
  if not found then raise exception 'lead_not_found' using errcode = 'P0002'; end if;
  if not public.crm_opp_access(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_occurred_at is not null and p_occurred_at > now() + interval '5 minutes' then raise exception 'occurred_at_in_future' using errcode = '22023'; end if;
  if p_media is not null and not exists (select 1 from public.catalogs c where c.kind = 'touch_media' and c.code = p_media and c.is_active
        and (c.organization_id is null or c.organization_id = o.organization_id)) then raise exception 'invalid_media' using errcode = '22023'; end if;
  if p_outcome is not null and not exists (select 1 from public.catalogs c where c.kind = 'contact_outcome' and c.code = p_outcome and c.is_active
        and (c.organization_id is null or c.organization_id = o.organization_id)) then raise exception 'invalid_outcome' using errcode = '22023'; end if;
  if p_media is null and p_outcome is null and nullif(btrim(p_note), '') is null then raise exception 'empty_touch' using errcode = '22023'; end if;
  select coalesce(max(seq), 0) + 1 into v_seq from public.interactions where opportunity_id = p_opp and interaction_type = 'touch';
  v_id := public.crm_log(p_opp, 'touch', p_occurred_at, nullif(btrim(p_note), ''), null, 'manual', null, p_key, p_media, p_outcome, 'human', v_seq, coalesce(p_date_only, false));
  if p_next_text is not null or p_next_on is not null then
    update public.opportunities set next_action_text = coalesce(nullif(btrim(p_next_text), ''), next_action_text),
      next_action_on = coalesce(p_next_on, next_action_on) where id = p_opp;
  end if;
  if p_stage is not null then perform public.crm_set_stage(p_opp, p_stage, null); end if;
  return v_id;
end $$;

create or replace function public.crm_set_next_action(p_opp uuid, p_text text, p_on date)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.crm_opp_can_write(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.opportunities set next_action_text = nullif(btrim(p_text), ''), next_action_on = p_on where id = p_opp;
  perform public.crm_log(p_opp, 'followup', now(), nullif(btrim(p_text), ''), null, 'manual', jsonb_build_object('next_action_on', p_on));
end $$;

create or replace function public.crm_set_temperature(p_opp uuid, p_temp text, p_reason text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.crm_opp_can_write(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_temp is not null and p_temp not in ('congelador', 'frio', 'tibio', 'comal') then raise exception 'invalid_temperature' using errcode = '22023'; end if;
  if p_temp is not null and coalesce(btrim(p_reason), '') = '' then raise exception 'reason_required' using errcode = '22023'; end if;
  update public.opportunities set temperature_override = p_temp where id = p_opp;
  perform public.crm_log(p_opp, 'note', now(), 'Temperatura ' || coalesce(p_temp, 'automática'), p_reason, 'manual', jsonb_build_object('temperature_override', p_temp));
end $$;

create or replace function public.crm_alert_create(p_opp uuid, p_reason text, p_due date)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid;
begin
  if not public.crm_opp_can_write(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'reason_required' using errcode = '22023'; end if;
  insert into public.opportunity_alerts (opportunity_id, reason, due_on, created_by) values (p_opp, btrim(p_reason), p_due, auth.uid()) returning id into v;
  perform public.crm_log(p_opp, 'alert', now(), btrim(p_reason), null, 'manual', jsonb_build_object('due_on', p_due));
  return v;
end $$;
create or replace function public.crm_alert_resolve(p_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.opportunity_alerts%rowtype;
begin
  select * into a from public.opportunity_alerts where id = p_id for update;
  if not found or not public.crm_opp_can_write(a.opportunity_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.opportunity_alerts set status = 'resolved', resolved_by = auth.uid(), resolved_at = now() where id = p_id and status = 'pending';
  perform public.crm_log(a.opportunity_id, 'alert', now(), 'Alerta resuelta: ' || a.reason, null, 'manual');
end $$;

create or replace function public.crm_set_products(p_opp uuid, p_product_ids uuid[])
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype;
begin
  select * into o from public.opportunities where id = p_opp;
  if not found or not public.crm_opp_can_write(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if exists (select 1 from unnest(coalesce(p_product_ids, '{}')) u where not exists
       (select 1 from public.products p where p.id = u and p.is_active and p.organization_id = o.organization_id)) then
    raise exception 'invalid_product' using errcode = '22023';
  end if;
  delete from public.opportunity_products where opportunity_id = p_opp and not (product_id = any (coalesce(p_product_ids, '{}')));
  insert into public.opportunity_products (opportunity_id, product_id) select p_opp, u from unnest(coalesce(p_product_ids, '{}')) u on conflict do nothing;
  perform public.crm_log(p_opp, 'note', now(), 'Productos de interés actualizados', null, 'manual', jsonb_build_object('product_ids', p_product_ids));
end $$;

-- ---------------------------------------------------------------------------
-- 13. Dinero: valoración, contrato, pago, compromiso de stand
-- ---------------------------------------------------------------------------
create or replace function public.crm_save_valuation(p_opp uuid, p_kind text, p_amount numeric, p_currency text default 'USD', p_tax boolean default null, p_note text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid;
begin
  if not public.crm_opp_can_write(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_kind not in ('projected', 'catalog_reference') or p_amount is null or p_amount < 0 then raise exception 'invalid_amount' using errcode = '22023'; end if;
  insert into public.opportunity_valuations (opportunity_id, kind, amount, currency, tax_included, note, created_by)
  values (p_opp, p_kind, p_amount, upper(coalesce(p_currency, 'USD')), p_tax, p_note, auth.uid()) returning id into v;
  perform public.crm_log(p_opp, 'note', now(), 'Valoración ' || p_kind || ': ' || p_amount, null, 'manual');
  return v;
end $$;

create or replace function public.crm_save_contract(p_opp uuid, p_id uuid, p_status text, p_agreed numeric default null,
  p_currency text default 'USD', p_tax boolean default null, p_signed_on date default null, p_notes text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; v uuid;
begin
  select * into o from public.opportunities where id = p_opp;
  if not found or not public.crm_opp_can_write(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_status not in ('not_sent', 'draft', 'sent', 'signed', 'cancelled', 'confirmed_in_base') then raise exception 'invalid_status' using errcode = '22023'; end if;
  if p_status = 'signed' and (p_agreed is null or p_signed_on is null) then raise exception 'signed_requires_amount_and_date' using errcode = '22023'; end if;
  if p_id is not null and exists (select 1 from public.payments y where y.contract_id = p_id and y.status <> 'cancelled' and y.currency <> upper(coalesce(p_currency, 'USD'))) then
    raise exception 'currency_mismatch' using errcode = '22023';
  end if;
  if p_id is null then
    insert into public.contracts (organization_id, project_id, opportunity_id, status, agreed_amount, currency, tax_included, signed_on, notes, created_by)
    values (o.organization_id, o.project_id, o.id, p_status, p_agreed, upper(coalesce(p_currency, 'USD')), p_tax, p_signed_on, p_notes, auth.uid()) returning id into v;
  else
    update public.contracts set status = p_status, agreed_amount = p_agreed, currency = upper(coalesce(p_currency, currency)),
      tax_included = p_tax, signed_on = p_signed_on, notes = p_notes
    where id = p_id and opportunity_id = p_opp returning id into v;
    if v is null then raise exception 'contract_not_found' using errcode = 'P0002'; end if;
  end if;
  perform public.crm_log(p_opp, 'contract', now(), 'Contrato: ' || p_status, null, 'manual', jsonb_build_object('contract_id', v, 'agreed_amount', p_agreed));
  return v;
end $$;

create or replace function public.crm_register_payment(p_opp uuid, p_contract uuid, p_amount numeric, p_currency text, p_paid_on date,
  p_method text default null, p_reference text default null, p_status text default 'confirmed', p_key text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; y public.payments%rowtype; v uuid; v_cur text := upper(coalesce(p_currency, 'USD'));
begin
  select * into o from public.opportunities where id = p_opp for update;          -- serializa los pagos de la oportunidad
  if not found or not public.crm_opp_can_write(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_amount is null or p_amount <= 0 or p_paid_on is null then raise exception 'invalid_amount' using errcode = '22023'; end if;
  if p_status not in ('confirmed', 'to_confirm') then raise exception 'invalid_status' using errcode = '22023'; end if;
  if p_key is not null then
    select * into y from public.payments where idempotency_key = p_key;
    if found then
      -- repetición: debe ser la MISMA solicitud (oportunidad, contrato, importe, moneda, fecha, método y referencia)
      if y.opportunity_id is distinct from p_opp or y.contract_id is distinct from p_contract or y.amount <> p_amount or y.currency <> v_cur
         or y.paid_on <> p_paid_on or y.method is distinct from p_method or y.reference is distinct from p_reference then
        raise exception 'invalid_idempotency_key' using errcode = '22023';
      end if;
      return y.id;                                                                 -- sin segundo pago ni segundo evento
    end if;
  end if;
  if p_contract is null then raise exception 'contract_required' using errcode = '22023'; end if;
  if not exists (select 1 from public.contracts where id = p_contract and opportunity_id = p_opp and status <> 'cancelled') then
    raise exception 'contract_not_found' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.contracts where id = p_contract and currency <> v_cur) then raise exception 'currency_mismatch' using errcode = '22023'; end if;
  insert into public.payments (organization_id, project_id, opportunity_id, contract_id, amount, currency, paid_on, method, reference, status, recorded_by, idempotency_key)
  values (o.organization_id, o.project_id, o.id, p_contract, p_amount, v_cur, p_paid_on, p_method, p_reference, p_status, auth.uid(), p_key)
  returning id into v;
  perform public.crm_log(p_opp, 'payment', now(), 'Pago ' || p_status || ': ' || p_amount, null, 'manual', jsonb_build_object('payment_id', v), case when p_key is null then null else 'pay:' || p_key end);
  return v;
end $$;

create or replace function public.crm_cancel_payment(p_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare y public.payments%rowtype;
begin
  select * into y from public.payments where id = p_id for update;
  if not found or not public.crm_opp_can_write(y.opportunity_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'cancellation_reason_required' using errcode = '22023'; end if;
  update public.payments set status = 'cancelled' where id = p_id;
  perform public.crm_log(y.opportunity_id, 'payment', now(), 'Pago cancelado', p_reason, 'manual', jsonb_build_object('payment_id', p_id));
end $$;
create or replace function public.crm_confirm_payment(p_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare y public.payments%rowtype;
begin
  select * into y from public.payments where id = p_id for update;
  if not found or not public.crm_opp_can_write(y.opportunity_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.payments set status = 'confirmed' where id = p_id and status = 'to_confirm';
  perform public.crm_log(y.opportunity_id, 'payment', now(), 'Pago confirmado', null, 'manual', jsonb_build_object('payment_id', p_id));
end $$;

create or replace function public.crm_save_stand(p_opp uuid, p_id uuid, p_size text, p_modules integer, p_numbers text[], p_notes text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; v uuid;
begin
  select * into o from public.opportunities where id = p_opp;
  if not found or not public.crm_opp_can_write(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_id is null then
    insert into public.stand_commitments (organization_id, project_id, opportunity_id, size_code, modules_count, stand_numbers, notes)
    values (o.organization_id, o.project_id, p_opp, p_size, p_modules, coalesce(p_numbers, '{}'), p_notes) returning id into v;
  else
    update public.stand_commitments set size_code = p_size, modules_count = p_modules, stand_numbers = coalesce(p_numbers, '{}'), notes = p_notes
    where id = p_id and opportunity_id = p_opp returning id into v;
  end if;
  perform public.crm_log(p_opp, 'commercial_event', now(), 'Compromiso de stand actualizado', null, 'manual', jsonb_build_object('stand_id', v));
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- 14. Alta de cliente (empresa + contacto + oportunidad) con detección de duplicados
-- ---------------------------------------------------------------------------
create or replace function public.crm_create_client(
  p_project uuid, p_company text, p_sector text default null, p_contact_name text default null,
  p_email text default null, p_phone text default null, p_product uuid default null, p_campaign uuid default null,
  p_notes text default null, p_origin_kind text default 'new', p_allow_duplicate boolean default false)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_org uuid := public.crm_project_org(p_project); v_email text := nullif(lower(btrim(p_email)), '');
  v_digits text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'); v_stage uuid; v_co uuid; v_ct uuid; v_opp uuid;
  v_dups jsonb; v_me text; v_skill text; v_name text;
begin
  if v_org is null or not public.crm_has_role(v_org, p_project, array['admin', 'supervisor', 'vendedor']) then raise exception 'forbidden' using errcode = '42501'; end if;
  if coalesce(btrim(p_company), '') = '' then raise exception 'company_required' using errcode = '22023'; end if;
  if p_origin_kind not in ('new', 'referred') then raise exception 'invalid_source' using errcode = '22023'; end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'invalid_email' using errcode = '22023'; end if;
  if v_digits <> '' and length(v_digits) < 7 then raise exception 'invalid_phone' using errcode = '22023'; end if;
  if p_product is not null and not exists (select 1 from public.products where id = p_product and organization_id = v_org and is_active) then raise exception 'invalid_product' using errcode = '22023'; end if;
  if p_campaign is not null and not exists (select 1 from public.campaigns where id = p_campaign and organization_id = v_org and is_active) then raise exception 'invalid_campaign' using errcode = '22023'; end if;
  if not p_allow_duplicate then
    select coalesce(jsonb_agg(distinct jsonb_build_object('opportunity_id', o.id, 'company', c.name)), '[]'::jsonb) into v_dups
    from public.contact_points cp join public.opportunity_contacts oc on oc.contact_id = cp.contact_id
    join public.opportunities o on o.id = oc.opportunity_id join public.prospect_companies c on c.id = o.company_id
    where cp.organization_id = v_org
      and ((v_email is not null and cp.kind = 'email' and cp.normalized_value = v_email)
        or (length(v_digits) >= 7 and cp.kind in ('phone', 'whatsapp') and right(cp.normalized_value, 10) = right(v_digits, 10)));
    if jsonb_array_length(v_dups) > 0 then return jsonb_build_object('status', 'duplicate_candidates', 'candidates', v_dups); end if;
  end if;
  select js.id into v_stage from public.journey_stages js join public.journeys j on j.id = js.journey_id
  where j.project_id = p_project and j.is_default and js.is_active order by js.sort_order limit 1;
  if v_stage is null then raise exception 'journey_not_configured' using errcode = '22023'; end if;
  select nombre into v_name from public.empleados where id = auth.uid();

  insert into public.prospect_companies (organization_id, name, sector, created_by) values (v_org, btrim(p_company), nullif(btrim(p_sector), ''), auth.uid()) returning id into v_co;
  if p_contact_name is not null or v_email is not null or v_digits <> '' then
    insert into public.contacts (organization_id, company_id, full_name) values (v_org, v_co, nullif(btrim(p_contact_name), '')) returning id into v_ct;
    if v_email is not null then insert into public.contact_points (organization_id, contact_id, kind, value, normalized_value, is_primary) values (v_org, v_ct, 'email', v_email, v_email, true); end if;
    if v_digits <> '' then insert into public.contact_points (organization_id, contact_id, kind, value, normalized_value, is_primary) values (v_org, v_ct, 'phone', btrim(p_phone), v_digits, true); end if;
  end if;
  insert into public.opportunities (organization_id, project_id, company_id, journey_stage_id, campaign_id, origin_kind, origin_owner_id, origin_owner_label,
                                    entered_crm_on, notes, created_by)
  values (v_org, p_project, v_co, v_stage, p_campaign, p_origin_kind, auth.uid(), v_name, current_date, nullif(btrim(p_notes), ''), auth.uid()) returning id into v_opp;
  if v_ct is not null then insert into public.opportunity_contacts (opportunity_id, contact_id, role) values (v_opp, v_ct, 'primary'); end if;
  insert into public.opportunity_stage_history (opportunity_id, from_stage_id, to_stage_id, reason, source, changed_by) values (v_opp, null, v_stage, 'Alta', 'manual', auth.uid());
  if p_product is not null then insert into public.opportunity_products (opportunity_id, product_id) values (v_opp, p_product); end if;
  -- Autoasignación solo si la persona tiene una habilidad comercial en el proyecto
  select s into v_skill from (select unnest(m.skills) s from public.memberships m where m.empleado_id = auth.uid() and m.is_active and m.organization_id = v_org
                              and (m.project_id is null or m.project_id = p_project)) q
  order by array_position(array['sdr', 'closer', 'operations'], s) limit 1;
  if v_skill is not null then
    insert into public.opportunity_assignments (opportunity_id, role, empleado_id, assignee_label, source, assigned_by) values (v_opp, v_skill, auth.uid(), v_name, 'manual', auth.uid());
  end if;
  perform public.crm_log(v_opp, 'commercial_event', now(), 'Cliente creado manualmente', null, 'manual');
  return jsonb_build_object('status', 'created', 'opportunity_id', v_opp, 'company_id', v_co);
end $$;

-- ---------------------------------------------------------------------------
-- 15. Citas y tickets
-- ---------------------------------------------------------------------------
create or replace function public.crm_save_appointment(
  p_opp uuid, p_id uuid, p_title text, p_starts_local timestamp, p_timezone text, p_ends_local timestamp default null,
  p_modality text default null, p_location text default null, p_meeting_url text default null, p_notes text default null,
  p_empleado uuid default null, p_status text default 'scheduled', p_key text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; v_start timestamptz; v_end timestamptz; v_resp uuid; v uuid;
begin
  select * into o from public.opportunities where id = p_opp;
  if not found or not public.crm_opp_can_write(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if coalesce(btrim(p_title), '') = '' then raise exception 'title_required' using errcode = '22023'; end if;
  if p_starts_local is null then raise exception 'starts_required' using errcode = '22023'; end if;
  if not exists (select 1 from pg_timezone_names n where n.name = p_timezone) then raise exception 'invalid_timezone' using errcode = '22023'; end if;
  if p_status not in ('scheduled', 'confirmed', 'completed', 'cancelled') then raise exception 'invalid_status' using errcode = '22023'; end if;
  v_start := p_starts_local at time zone p_timezone;
  v_end := case when p_ends_local is null then null else p_ends_local at time zone p_timezone end;
  if v_end is not null and v_end <= v_start then raise exception 'invalid_range' using errcode = '22023'; end if;
  v_resp := coalesce(p_empleado, auth.uid());
  if not exists (select 1 from public.memberships m where m.empleado_id = v_resp and m.is_active and m.organization_id = o.organization_id
                 and (m.project_id is null or m.project_id = o.project_id)) then raise exception 'invalid_responsible' using errcode = '22023'; end if;
  if p_id is null then
    if p_key is not null then select id into v from public.appointments where idempotency_key = p_key; if found then return v; end if; end if;
    insert into public.appointments (organization_id, project_id, opportunity_id, lead_id, empleado_id, title, starts_at, ends_at, timezone, modality, location, meeting_url, notes, status, idempotency_key, created_by)
    values (o.organization_id, o.project_id, o.id, o.lead_id, v_resp, btrim(p_title), v_start, v_end, p_timezone, p_modality, nullif(btrim(p_location), ''), nullif(btrim(p_meeting_url), ''), nullif(btrim(p_notes), ''), p_status, p_key, auth.uid())
    returning id into v;
  else
    update public.appointments set title = btrim(p_title), starts_at = v_start, ends_at = v_end, timezone = p_timezone, modality = p_modality,
      location = nullif(btrim(p_location), ''), meeting_url = nullif(btrim(p_meeting_url), ''), notes = nullif(btrim(p_notes), ''), empleado_id = v_resp, status = p_status
    where id = p_id and opportunity_id = p_opp returning id into v;
    if v is null then raise exception 'appointment_not_found' using errcode = 'P0002'; end if;
  end if;
  perform public.crm_log(p_opp, 'appointment', now(), 'Cita ' || p_status || ': ' || btrim(p_title), null, 'manual', jsonb_build_object('appointment_id', v));
  return v;
end $$;

create or replace function public.crm_save_ticket(p_opp uuid, p_id uuid, p_subject text, p_description text default null,
  p_status text default 'open', p_empleado uuid default null, p_key text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.opportunities%rowtype; v_resp uuid; v uuid;
begin
  select * into o from public.opportunities where id = p_opp;
  if not found or not public.crm_opp_access(p_opp) then raise exception 'forbidden' using errcode = '42501'; end if;
  if coalesce(btrim(p_subject), '') = '' then raise exception 'subject_required' using errcode = '22023'; end if;
  if p_status not in ('open', 'in_progress', 'closed') then raise exception 'invalid_status' using errcode = '22023'; end if;
  v_resp := coalesce(p_empleado, auth.uid());
  if not exists (select 1 from public.memberships m where m.empleado_id = v_resp and m.is_active and m.organization_id = o.organization_id
                 and (m.project_id is null or m.project_id = o.project_id)) then raise exception 'invalid_responsible' using errcode = '22023'; end if;
  if p_id is null then
    if p_key is not null then select id into v from public.tickets where idempotency_key = p_key; if found then return v; end if; end if;
    insert into public.tickets (organization_id, project_id, opportunity_id, lead_id, empleado_id, subject, description, status, idempotency_key, created_by, closed_at)
    values (o.organization_id, o.project_id, o.id, o.lead_id, v_resp, btrim(p_subject), nullif(btrim(p_description), ''), p_status, p_key, auth.uid(), case when p_status = 'closed' then now() end)
    returning id into v;
  else
    update public.tickets set subject = btrim(p_subject), description = nullif(btrim(p_description), ''), status = p_status, empleado_id = v_resp,
      closed_at = case when p_status = 'closed' then coalesce(closed_at, now()) else null end
    where id = p_id and opportunity_id = p_opp returning id into v;
    if v is null then raise exception 'ticket_not_found' using errcode = 'P0002'; end if;
  end if;
  perform public.crm_log(p_opp, 'ticket', now(), 'Ticket ' || p_status || ': ' || btrim(p_subject), null, 'manual', jsonb_build_object('ticket_id', v));
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- 16. Conversaciones: control humano/bot, vínculo, cola de envío y revisión de borradores IA
-- ---------------------------------------------------------------------------
create or replace function public.crm_conv_access(p_conv uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select auth.uid() is not null and exists (
    select 1 from public.conversations c where c.id = p_conv and c.organization_id is not null and (
      public.crm_has_role(c.organization_id, c.project_id, array['admin', 'supervisor'])
      or (public.crm_is_member(c.organization_id, c.project_id) and (c.assigned_to = auth.uid()
          or (c.opportunity_id is not null and public.crm_opp_access(c.opportunity_id))))));
$$;

create or replace function public.crm_conversation_action(p_id uuid, p_action text, p_opp uuid default null, p_to uuid default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.conversations%rowtype;
begin
  select * into c from public.conversations where id = p_id for update;
  if not found or not public.crm_conv_access(p_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_action = 'take' then
    update public.conversations set controller = 'human', controller_lease_until = now() + interval '2 hours', assigned_to = coalesce(assigned_to, auth.uid()) where id = p_id;
  elsif p_action = 'release' then
    update public.conversations set controller = 'none', controller_lease_until = null where id = p_id;
  elsif p_action = 'link' then
    if p_opp is null or not exists (select 1 from public.opportunities o where o.id = p_opp and o.organization_id = c.organization_id) or not public.crm_opp_access(p_opp) then
      raise exception 'invalid_opportunity' using errcode = '22023';
    end if;
    update public.conversations set opportunity_id = p_opp, project_id = (select project_id from public.opportunities where id = p_opp) where id = p_id;
  elsif p_action = 'assign' then
    if not public.crm_is_manager(c.organization_id, c.project_id) then raise exception 'forbidden' using errcode = '42501'; end if;
    if p_to is null or not exists (select 1 from public.memberships m where m.empleado_id = p_to and m.is_active and m.organization_id = c.organization_id) then raise exception 'invalid_responsible' using errcode = '22023'; end if;
    update public.conversations set assigned_to = p_to where id = p_id;
  else raise exception 'invalid_action' using errcode = '22023';
  end if;
  return jsonb_build_object('status', 'ok');
end $$;

-- Mensaje humano: queda en cola de envío (delivery_status = approved) hasta que la integración lo entregue.
create or replace function public.crm_queue_message(p_conv uuid, p_body text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.conversations%rowtype; v uuid;
begin
  select * into c from public.conversations where id = p_conv for update;
  if not found or not public.crm_conv_access(p_conv) then raise exception 'forbidden' using errcode = '42501'; end if;
  if coalesce(btrim(p_body), '') = '' then raise exception 'empty_message' using errcode = '22023'; end if;
  if c.controller in ('vambe_bot', 'n8n_agent') and coalesce(c.controller_lease_until, now()) > now() then
    raise exception 'conversation_controlled_by_bot' using errcode = '55006';
  end if;
  update public.conversations set controller = 'human', controller_lease_until = now() + interval '2 hours' where id = p_conv;
  insert into public.messages (conversation_id, external_message_id, direction, body, handled_by, sender_empleado_id, delivery_status)
  values (p_conv, 'queued:' || gen_random_uuid()::text, 'outbound', btrim(p_body), 'human', auth.uid(), 'approved') returning id into v;
  return v;
end $$;

create or replace function public.crm_review_draft(p_message uuid, p_action text, p_body text default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare m public.messages%rowtype;
begin
  select * into m from public.messages where id = p_message for update;
  if not found or m.delivery_status <> 'draft' or not public.crm_conv_access(m.conversation_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_action = 'approve' then
    update public.messages set delivery_status = 'approved', body = coalesce(nullif(btrim(p_body), ''), body), sender_empleado_id = auth.uid() where id = p_message;
  elsif p_action = 'reject' then
    update public.messages set delivery_status = 'rejected', sender_empleado_id = auth.uid() where id = p_message;
  else raise exception 'invalid_action' using errcode = '22023';
  end if;
  return jsonb_build_object('status', p_action);
end $$;

-- ---------------------------------------------------------------------------
-- 17. Indicadores (SECURITY INVOKER: respeta RLS)
-- ---------------------------------------------------------------------------
create or replace function public.crm_report_summary(p_project uuid default null, p_from date default null, p_to date default null)
returns jsonb language plpgsql stable set search_path = public, pg_temp as $$
declare r jsonb;
begin
  with o as (select * from public.v_opportunities v where v.archived_at is null and (p_project is null or v.project_id = p_project)
             and (p_from is null or v.created_at::date >= p_from) and (p_to is null or v.created_at::date <= p_to))
  select jsonb_build_object(
    'opportunities', (select count(*) from o),
    'available', (select count(*) from o where is_available),
    'never_contacted', (select count(*) from o where coalesce(touches_total, 0) = 0 and last_interaction_at is null),
    'by_stage', coalesce((select jsonb_agg(jsonb_build_object('stage', stage_name, 'order', ord, 'n', n) order by ord)
        from (select stage_name, min(stage_order) ord, count(*) n from o group by stage_name) s), '[]'),
    'by_temperature', coalesce((select jsonb_object_agg(coalesce(temperature, 'sin'), n) from (select temperature, count(*) n from o group by temperature) t), '{}'),
    'alerts', coalesce((select jsonb_object_agg(alert_effective, n) from (select alert_effective, count(*) n from o where alert_effective is not null group by alert_effective) a), '{}'),
    'contracts', coalesce((select jsonb_object_agg(contract_status, n) from (select contract_status, count(*) n from o group by contract_status) c), '{}'),
    'payments', coalesce((select jsonb_object_agg(payment_status, n) from (select payment_status, count(*) n from o group by payment_status) c), '{}'),
    'touches', jsonb_build_object(
        'attempted', (select count(*) from public.interactions i join o on o.id = i.opportunity_id where i.interaction_type = 'touch' and i.media_code is not null),
        'completed', (select coalesce(sum(touches_completed), 0) from o),
        'replied', (select count(*) from public.interactions i join o on o.id = i.opportunity_id where i.interaction_type = 'touch' and i.response_outcome in ('interest', 'unqualified')),
        'human', (select count(*) from public.interactions i join o on o.id = i.opportunity_id where i.interaction_type = 'touch' and i.handled_by_kind = 'human'),
        'ai', (select count(*) from public.interactions i join o on o.id = i.opportunity_id where i.interaction_type = 'touch' and i.handled_by_kind = 'ai')),
    'by_owner', coalesce((select jsonb_agg(jsonb_build_object('name', nm, 'opportunities', n, 'touches', t) order by n desc)
        from (select coalesce(sdr_name, 'Sin SDR') nm, count(*) n, coalesce(sum(touches_completed), 0) t from o group by 1) s), '[]'),
    'by_campaign', coalesce((select jsonb_agg(jsonb_build_object('campaign', cname, 'opportunities', n, 'signed', sg) order by n desc)
        from (select cp.name cname, count(*) n, count(*) filter (where o.contract_status in ('signed', 'confirmed_in_base')) sg
              from o join public.campaigns cp on cp.id = o.campaign_id group by cp.name) s), '[]'),
    'money', coalesce((select jsonb_agg(jsonb_build_object('currency', cur, 'projected', pr, 'catalog_reference', rf, 'agreed', ag, 'paid', pd))
        from (select cur, sum(pr) pr, sum(rf) rf, sum(ag) ag, sum(pd) pd from (
              select currency cur, sum(amount) filter (where kind = 'projected') pr, sum(amount) filter (where kind = 'catalog_reference') rf, 0::numeric ag, 0::numeric pd
                from public.opportunity_valuations where opportunity_id in (select id from o) group by currency
              union all select currency, 0, 0, sum(agreed_amount), 0 from public.contracts where opportunity_id in (select id from o) and status <> 'cancelled' group by currency
              union all select currency, 0, 0, 0, sum(amount) from public.payments where opportunity_id in (select id from o) and status = 'confirmed' group by currency) u
              group by cur) m), '[]')
  ) into r;
  return r;
end $$;

-- ---------------------------------------------------------------------------
-- 18. Administración de equipo
-- ---------------------------------------------------------------------------
create or replace function public.crm_list_team(p_org uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.crm_has_role(p_org, null, array['admin', 'supervisor']) then raise exception 'forbidden' using errcode = '42501'; end if;
  return jsonb_build_object(
    -- solo personas de ESTA organización o aún sin ninguna membresía (pendientes de autorizar); nunca miembros de otras organizaciones
    'employees', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'nombre', e.nombre, 'correo', e.correo, 'numero_empleado', e.numero_empleado) order by e.nombre), '[]')
                  from public.empleados e
                  where exists (select 1 from public.memberships m where m.empleado_id = e.id and m.organization_id = p_org)
                     or not exists (select 1 from public.memberships m where m.empleado_id = e.id)),
    'memberships', (select coalesce(jsonb_agg(to_jsonb(m)), '[]') from public.memberships m where m.organization_id = p_org),
    'aliases', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'label', s.external_id, 'empleado_id', s.empleado_id, 'is_active', s.is_active)), '[]')
                from public.seller_identities s where s.provider = 'alias' and s.organization_id = p_org));
end $$;

create or replace function public.crm_save_membership(p_org uuid, p_project uuid, p_empleado uuid, p_role text, p_skills text[], p_active boolean default true)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid;
begin
  -- membresía de toda la organización: exige admin organizacional; de un proyecto: basta admin de ese proyecto
  if not public.crm_has_role(p_org, p_project, array['admin']) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_project is not null and public.crm_project_org(p_project) is distinct from p_org then raise exception 'invalid_project' using errcode = '22023'; end if;
  if not exists (select 1 from public.empleados where id = p_empleado) then raise exception 'invalid_responsible' using errcode = '22023'; end if;
  -- no permitir que la organización se quede sin administradores
  if p_empleado = auth.uid() and (p_role <> 'admin' or not coalesce(p_active, true)) and
     not exists (select 1 from public.memberships m where m.organization_id = p_org and m.role = 'admin' and m.is_active and m.empleado_id <> auth.uid()) then
    raise exception 'last_admin' using errcode = '22023';
  end if;
  insert into public.memberships (organization_id, project_id, empleado_id, role, skills, is_active, created_by)
  values (p_org, p_project, p_empleado, p_role, coalesce(p_skills, '{}'), coalesce(p_active, true), auth.uid())
  on conflict (empleado_id, organization_id, (coalesce(project_id, '00000000-0000-0000-0000-000000000000'::uuid)), role)
  do update set skills = excluded.skills, is_active = excluded.is_active returning id into v;
  perform public.crm_audit(p_org, 'save_membership', 'membership', v, jsonb_build_object('empleado', p_empleado, 'role', p_role, 'project', p_project, 'active', p_active));
  return v;
end $$;

create or replace function public.crm_save_alias(p_org uuid, p_label text, p_empleado uuid, p_active boolean default true)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid; n text := public.crm_norm(p_label);
begin
  if not public.crm_has_role(p_org, null, array['admin']) then raise exception 'forbidden' using errcode = '42501'; end if;
  if n is null or not exists (select 1 from public.empleados where id = p_empleado) then raise exception 'invalid_alias' using errcode = '22023'; end if;
  insert into public.seller_identities (empleado_id, provider, external_id, organization_id, is_active, is_verified)
  values (p_empleado, 'alias', n, p_org, coalesce(p_active, true), true)
  on conflict (coalesce(organization_id, '00000000-0000-0000-0000-000000000000'::uuid), provider, external_id)
  do update set empleado_id = excluded.empleado_id, is_active = excluded.is_active returning id into v;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- 19. Importación inteligente (el archivo se lee en el navegador; el servidor valida, concilia y confirma)
-- ---------------------------------------------------------------------------
create or replace function public.crm_import_stage(
  p_project uuid, p_profile text, p_file_name text, p_file_hash text, p_rows jsonb, p_batch uuid default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_org uuid := public.crm_project_org(p_project); b public.import_batches%rowtype; v_prof uuid; r jsonb; v_n int := 0;
begin
  if v_org is null or not public.crm_is_manager(v_org, p_project) then raise exception 'forbidden' using errcode = '42501'; end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 500 then raise exception 'invalid_import_size' using errcode = '22023'; end if;
  if p_batch is null then
    select * into b from public.import_batches where project_id = p_project and file_hash = p_file_hash and p_file_hash is not null and status <> 'cancelled';
    if found then return jsonb_build_object('batch_id', b.id, 'status', b.status, 'existing', true, 'total_rows', b.total_rows); end if;
    if p_profile is not null then
      insert into public.import_profiles (organization_id, name) values (v_org, p_profile) on conflict (organization_id, name) do update set name = excluded.name returning id into v_prof;
    end if;
    insert into public.import_batches (organization_id, project_id, profile_id, file_name, file_hash, created_by)
    values (v_org, p_project, v_prof, left(p_file_name, 240), p_file_hash, auth.uid()) returning * into b;
  else
    select * into b from public.import_batches where id = p_batch and project_id = p_project for update;
    if not found then raise exception 'invalid_import_batch' using errcode = '22023'; end if;
    if b.status not in ('staged', 'validated') then raise exception 'import_batch_already_processed' using errcode = '22023'; end if;
  end if;
  for r in select * from jsonb_array_elements(p_rows) loop
    insert into public.import_rows (batch_id, row_no, source_record_id, canonical, raw)
    values (b.id, (r->>'row_no')::int, nullif(btrim(r->>'source_record_id'), ''), coalesce(r->'canonical', '{}'), coalesce(r->'raw', '{}'))
    on conflict (batch_id, row_no) do update set canonical = excluded.canonical, raw = excluded.raw, source_record_id = excluded.source_record_id, status = 'staged', opportunity_id = null;
    v_n := v_n + 1;
  end loop;
  update public.import_batches set status = 'staged', total_rows = (select count(*) from public.import_rows where batch_id = b.id) where id = b.id;
  return jsonb_build_object('batch_id', b.id, 'staged', v_n, 'existing', false);
end $$;

-- Identidad inequívoca dentro de la organización: la empresa se reconoce por nombre normalizado ÚNICO; el contacto, solo dentro de esa empresa,
-- por correo/teléfono (o por nombre si la fila no trae medios de contacto). Más de una coincidencia = ambigua (revisión humana).
create or replace function public.crm_import_identity(p_org uuid, p_company text, p_contact text, p_emails jsonb, p_phones jsonb)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_n int; v_co uuid; v_cn int; v_ct uuid; v_has_points boolean;
begin
  select count(*), min(id::text)::uuid into v_n, v_co from public.prospect_companies where organization_id = p_org and normalized_name = public.crm_norm(p_company);
  if v_n > 1 then return jsonb_build_object('ambiguous', true, 'reason', 'company_name_matches_' || v_n); end if;
  if v_n = 0 then return jsonb_build_object('ambiguous', false); end if;
  v_has_points := jsonb_array_length(coalesce(p_emails, '[]')) > 0 or jsonb_array_length(coalesce(p_phones, '[]')) > 0;
  select count(*), min(x.contact_id::text)::uuid into v_cn, v_ct from (
    select distinct cp.contact_id from public.contact_points cp join public.contacts ct on ct.id = cp.contact_id
    where ct.company_id = v_co and cp.organization_id = p_org
      and ((cp.kind = 'email' and cp.normalized_value in (select lower(btrim(e)) from jsonb_array_elements_text(coalesce(p_emails, '[]')) e))
        or (cp.kind in ('phone', 'whatsapp') and exists (select 1 from jsonb_array_elements_text(coalesce(p_phones, '[]')) ph
              where length(regexp_replace(ph, '\D', '', 'g')) >= 7 and right(cp.normalized_value, 10) = right(regexp_replace(ph, '\D', '', 'g'), 10))))) x;
  if v_cn = 0 and not v_has_points and public.crm_norm(p_contact) is not null then
    select count(*), min(id::text)::uuid into v_cn, v_ct from public.contacts where company_id = v_co and public.crm_norm(full_name) = public.crm_norm(p_contact);
  end if;
  if v_cn > 1 then return jsonb_build_object('ambiguous', true, 'reason', 'contact_matches_' || v_cn); end if;
  return jsonb_build_object('ambiguous', false, 'company_id', v_co, 'contact_id', v_ct);
end $$;

create or replace function public.crm_import_validate(p_batch uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare b public.import_batches%rowtype; r public.import_rows%rowtype; c jsonb; i jsonb; v_issues jsonb; v_sev text; v_stage uuid; v_status text;
        v_counts jsonb; v_id jsonb;
begin
  select * into b from public.import_batches where id = p_batch for update;
  if not found or not public.crm_is_manager(b.organization_id, b.project_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  if b.status not in ('staged', 'validated', 'partial') then raise exception 'import_batch_already_processed' using errcode = '22023'; end if;
  delete from public.import_issues where batch_id = p_batch;
  for r in select * from public.import_rows where batch_id = p_batch and status in ('staged', 'valid', 'warning', 'error', 'conflict') order by row_no loop
    c := r.canonical; v_issues := coalesce(c->'issues', '[]'::jsonb); v_status := 'valid';
    if public.crm_norm(c->>'company') is null then v_issues := v_issues || jsonb_build_array(jsonb_build_object('severity', 'error', 'code', 'company_missing', 'field', 'Empresa', 'message', 'La fila no tiene empresa')); end if;
    if public.crm_norm(c->>'stage') is not null then
      select js.id into v_stage from public.journey_stages js join public.journeys j on j.id = js.journey_id
      where j.project_id = b.project_id and j.is_default and public.crm_norm(js.name) = public.crm_norm(c->>'stage');
      if v_stage is null then v_issues := v_issues || jsonb_build_array(jsonb_build_object('severity', 'warning', 'code', 'stage_unknown', 'field', 'Estatus comercial', 'message', 'Etapa fuera del journey: se usará la etapa inicial')); end if;
    end if;
    if r.source_record_id is not null then
      if exists (select 1 from public.opportunities o where o.organization_id = b.organization_id and o.project_id = b.project_id and o.source_record_id = r.source_record_id) then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object('severity', 'info', 'code', 'already_imported', 'field', 'ID registro', 'message', 'Ya existe: no se modificará (se conservan asignaciones)')); v_status := 'skipped';
      elsif exists (select 1 from public.import_rows x where x.batch_id = p_batch and x.source_record_id = r.source_record_id and x.row_no < r.row_no) then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object('severity', 'warning', 'code', 'duplicate_source_id', 'field', 'ID registro', 'message', 'ID repetido en el archivo: requiere revisión')); v_status := 'conflict';
      end if;
    else
      v_issues := v_issues || jsonb_build_array(jsonb_build_object('severity', 'warning', 'code', 'source_id_missing', 'field', 'ID registro', 'message', 'Sin identificador de origen: la reimportación no será idempotente para esta fila'));
    end if;
    if public.crm_norm(c->>'company') is not null then
      v_id := public.crm_import_identity(b.organization_id, c->>'company', c->>'contact_name', c->'emails', c->'phones');
      if (v_id->>'ambiguous')::boolean then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object('severity', 'warning', 'code', 'identity_ambiguous', 'field', 'Empresa / contacto', 'message', 'Varias coincidencias (' || (v_id->>'reason') || '): requiere revisión, no se importa'));
        if v_status = 'valid' then v_status := 'conflict'; end if;
      elsif v_id->>'company_id' is not null then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object('severity', 'info', 'code', case when v_id->>'contact_id' is not null then 'contact_reused' else 'company_reused' end, 'field', 'Empresa', 'message', 'Se reutiliza la empresa' || case when v_id->>'contact_id' is not null then ' y el contacto' else '' end || ' existentes; la oportunidad se crea de forma independiente'));
      end if;
    end if;
    foreach v_sev in array array['sdr', 'closer'] loop
      if public.crm_norm(c->>v_sev) is not null and public.crm_resolve_member(b.organization_id, b.project_id, c->>v_sev, v_sev) is null then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object('severity', 'warning', 'code', 'assignee_unresolved', 'field', v_sev, 'message', 'Responsable no reconocido: quedará disponible para revisión'));
      end if;
    end loop;
    if public.crm_norm(c->>'product_interest') is not null and public.crm_norm(c->>'product_interest') <> 'por definir'
       and not exists (select 1 from public.products p where p.organization_id = b.organization_id and public.crm_norm(p.name) = public.crm_norm(c->>'product_interest')) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object('severity', 'warning', 'code', 'product_unknown', 'field', 'Interés comercial', 'message', 'Producto no encontrado en el catálogo: no se vincula (se conserva en notas)'));
    end if;
    for i in select * from jsonb_array_elements(v_issues) loop
      insert into public.import_issues (batch_id, row_no, severity, code, field, message) values (p_batch, r.row_no, i->>'severity', i->>'code', i->>'field', i->>'message');
    end loop;
    if v_status = 'valid' then
      v_status := case when exists (select 1 from jsonb_array_elements(v_issues) x where x->>'severity' = 'error') then 'error'
                       when exists (select 1 from jsonb_array_elements(v_issues) x where x->>'severity' = 'warning') then 'warning' else 'valid' end;
    end if;
    update public.import_rows set status = v_status, error_code = null, updated_at = now() where id = r.id;
  end loop;
  select coalesce(jsonb_object_agg(status, n), '{}') into v_counts from (select status, count(*) n from public.import_rows where batch_id = p_batch group by status) s;
  update public.import_batches set status = 'validated', stats = v_counts where id = p_batch;
  return jsonb_build_object('batch_id', p_batch, 'counts', v_counts);
end $$;

create or replace function public.crm_import_preview(p_batch uuid, p_page integer default 1, p_size integer default 25, p_status text default null)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare b public.import_batches%rowtype; v_total bigint; v_rows jsonb;
begin
  select * into b from public.import_batches where id = p_batch;
  if not found or not public.crm_is_manager(b.organization_id, b.project_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  select count(*) into v_total from public.import_rows where batch_id = p_batch and (p_status is null or status = p_status);
  select coalesce(jsonb_agg(to_jsonb(x) order by x.row_no), '[]') into v_rows from (
    select r.row_no, r.status, r.source_record_id, r.canonical->>'company' as company, r.canonical->>'stage' as stage,
           r.canonical->>'sdr' as sdr, r.canonical->>'closer' as closer, r.canonical->>'contact_name' as contact,
           jsonb_array_length(coalesce(r.canonical->'touches', '[]')) as touches,
           (select coalesce(jsonb_agg(jsonb_build_object('severity', i.severity, 'code', i.code, 'field', i.field, 'message', i.message)), '[]')
              from public.import_issues i where i.batch_id = r.batch_id and i.row_no = r.row_no) as issues, r.error_code
    from public.import_rows r where r.batch_id = p_batch and (p_status is null or r.status = p_status)
    order by r.row_no limit least(greatest(p_size, 1), 100) offset (greatest(p_page, 1) - 1) * least(greatest(p_size, 1), 100)) x;
  return jsonb_build_object('total', v_total, 'status', b.status, 'stats', b.stats, 'rows', v_rows);
end $$;

create or replace function public.crm_import_issues(p_batch uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare b public.import_batches%rowtype;
begin
  select * into b from public.import_batches where id = p_batch;
  if not found or not public.crm_is_manager(b.organization_id, b.project_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('row', i.row_no, 'source_id', r.source_record_id, 'company', r.canonical->>'company',
            'severity', i.severity, 'code', i.code, 'field', i.field, 'message', i.message) order by i.row_no, i.severity), '[]')
          from public.import_issues i left join public.import_rows r on r.batch_id = i.batch_id and r.row_no = i.row_no where i.batch_id = p_batch);
end $$;

create or replace function public.crm_import_cancel(p_batch uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare b public.import_batches%rowtype;
begin
  select * into b from public.import_batches where id = p_batch for update;
  if not found or not public.crm_is_manager(b.organization_id, b.project_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  if b.status in ('committing', 'committed') then raise exception 'import_batch_already_processed' using errcode = '22023'; end if;
  update public.import_batches set status = 'cancelled', closed_at = now() where id = p_batch;
end $$;

create or replace function public.crm_import_retry(p_batch uuid)
returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare b public.import_batches%rowtype; n int;
begin
  select * into b from public.import_batches where id = p_batch for update;
  if not found or not public.crm_is_manager(b.organization_id, b.project_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.import_rows set status = 'warning', error_code = null where batch_id = p_batch and status = 'error' and error_code is not null;
  get diagnostics n = row_count;
  update public.import_batches set status = 'validated' where id = p_batch and status in ('partial', 'failed');
  return n;
end $$;

-- Confirma una fila (subtransacción: un error no afecta a las demás)
create or replace function public.crm_import_commit_row(p_row_id uuid)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.import_rows%rowtype; b public.import_batches%rowtype; c jsonb; v_tz text; v_stage uuid; v_def_temp text; v_co uuid; v_ct uuid; v_dm uuid; v_opp uuid;
  v_sdr uuid; v_clo uuid; t jsonb; v_prod uuid; v_when timestamptz; v_media text; v_out text; v_n int := 0; v_basis text; v_amt numeric; v_cstat text;
  v_origin uuid; v_origin_label text; e text; v_ident jsonb; v_reuse boolean := false; v_cn int;
begin
  select * into r from public.import_rows where id = p_row_id;
  select * into b from public.import_batches where id = r.batch_id;
  c := r.canonical;
  select timezone into v_tz from public.projects where id = b.project_id;
  select js.id, js.default_temperature into v_stage, v_def_temp from public.journey_stages js join public.journeys j on j.id = js.journey_id
  where j.project_id = b.project_id and j.is_default and public.crm_norm(js.name) = public.crm_norm(c->>'stage');
  if v_stage is null then
    select js.id, js.default_temperature into v_stage, v_def_temp from public.journey_stages js join public.journeys j on j.id = js.journey_id
    where j.project_id = b.project_id and j.is_default order by js.sort_order limit 1;
  end if;
  -- responsables: solo identidades verificadas/únicas; si no, se conserva la etiqueta y queda disponible
  v_sdr := public.crm_resolve_member(b.organization_id, b.project_id, c->>'sdr', 'sdr');
  v_clo := public.crm_resolve_member(b.organization_id, b.project_id, c->>'closer', 'closer');
  v_origin := v_sdr; v_origin_label := nullif(btrim(c->>'sdr'), '');

  v_ident := public.crm_import_identity(b.organization_id, c->>'company', c->>'contact_name', c->'emails', c->'phones');
  if (v_ident->>'ambiguous')::boolean then raise exception 'identity_ambiguous: %', v_ident->>'reason'; end if;
  v_co := nullif(v_ident->>'company_id', '')::uuid; v_ct := nullif(v_ident->>'contact_id', '')::uuid; v_reuse := v_ct is not null;
  if v_co is null then
    insert into public.prospect_companies (organization_id, name, sector, data_origin, source_batch_id, source_ref, created_by)
    values (b.organization_id, btrim(c->>'company'), nullif(btrim(c->>'sector'), ''), 'import', b.id, r.source_record_id, b.created_by) returning id into v_co;
  end if;
  if v_ct is null and (public.crm_norm(c->>'contact_name') is not null or jsonb_array_length(coalesce(c->'emails', '[]')) > 0 or jsonb_array_length(coalesce(c->'phones', '[]')) > 0) then
    insert into public.contacts (organization_id, company_id, full_name, data_origin, source_batch_id)
    values (b.organization_id, v_co, nullif(btrim(c->>'contact_name'), ''), 'import', b.id) returning id into v_ct;
  end if;
  if v_ct is not null then      -- a un contacto reutilizado solo se le agregan medios que le falten (sin cambiar su principal)
    insert into public.contact_points (organization_id, contact_id, kind, value, normalized_value, is_primary)
    select b.organization_id, v_ct, 'email', x.v, lower(x.v), (not v_reuse) and x.n = 1 from jsonb_array_elements_text(coalesce(c->'emails', '[]')) with ordinality x(v, n)
    where x.v ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' on conflict do nothing;
    insert into public.contact_points (organization_id, contact_id, kind, value, normalized_value, is_primary)
    select b.organization_id, v_ct, 'phone', x.v, regexp_replace(x.v, '\D', '', 'g'), (not v_reuse) and x.n = 1 from jsonb_array_elements_text(coalesce(c->'phones', '[]')) with ordinality x(v, n)
    where length(regexp_replace(x.v, '\D', '', 'g')) >= 7 on conflict do nothing;
  end if;
  if public.crm_norm(c->>'decision_maker') is not null then
    select count(*), min(id::text)::uuid into v_cn, v_dm from public.contacts where company_id = v_co and public.crm_norm(full_name) = public.crm_norm(c->>'decision_maker');
    if v_cn > 1 then raise exception 'identity_ambiguous: decision_maker_matches_%', v_cn; end if;
    if v_dm is null then
      insert into public.contacts (organization_id, company_id, full_name, data_origin, source_batch_id)
      values (b.organization_id, v_co, btrim(c->>'decision_maker'), 'import', b.id) returning id into v_dm;
    end if;
  end if;

  insert into public.opportunities (organization_id, project_id, company_id, journey_stage_id, origin_lot, origin_kind, esg_motivator, legacy_control,
      next_action_text, next_action_on, decision_status, lost_reason, reported_payment_status, reported_meeting_status, origin_owner_id, origin_owner_label,
      entered_crm_on, data_origin, source_batch_id, source_record_id, notes, created_by, temperature_override)
  values (b.organization_id, b.project_id, v_co, v_stage, nullif(btrim(c->>'origin_lot'), ''), nullif(c->>'origin_kind', ''), nullif(btrim(c->>'esg_motivator'), ''),
      nullif(btrim(c->>'legacy_control'), ''), nullif(btrim(c->>'next_action_text'), ''), nullif(c->>'next_action_on', '')::date,
      coalesce(nullif(c->>'decision_status', ''), 'undecided'), nullif(btrim(c->>'lost_reason'), ''), nullif(c->>'payment_status', ''), nullif(btrim(c->>'meeting_status'), ''),
      v_origin, v_origin_label, nullif(c->>'entered_crm_on', '')::date, 'import', b.id, r.source_record_id,
      nullif(concat_ws(E'\n', nullif(btrim(c->>'next_action_raw'), ''), case when public.crm_norm(c->>'product_interest') is not null then 'Interés (origen): ' || (c->>'product_interest') end), ''),
      b.created_by,
      case when public.crm_norm(c->>'temperature') in ('congelador', 'frio', 'tibio', 'comal') and public.crm_norm(c->>'temperature') is distinct from v_def_temp then public.crm_norm(c->>'temperature') end)
  returning id into v_opp;

  if v_ct is not null then insert into public.opportunity_contacts values (v_opp, v_ct, 'primary'); end if;
  if v_dm is not null then insert into public.opportunity_contacts values (v_opp, v_dm, 'decision_maker'); end if;
  insert into public.opportunity_stage_history (opportunity_id, from_stage_id, to_stage_id, reason, source, changed_by) values (v_opp, null, v_stage, 'Importación', 'import', b.created_by);

  if public.crm_norm(c->>'sdr') is not null then
    insert into public.opportunity_assignments (opportunity_id, role, empleado_id, assignee_label, source, assigned_by) values (v_opp, 'sdr', v_sdr, btrim(c->>'sdr'), 'import', b.created_by);
  end if;
  if public.crm_norm(c->>'closer') is not null then
    insert into public.opportunity_assignments (opportunity_id, role, empleado_id, assignee_label, source, assigned_by) values (v_opp, 'closer', v_clo, btrim(c->>'closer'), 'import', b.created_by);
  end if;

  select p.id into v_prod from public.products p where p.organization_id = b.organization_id and public.crm_norm(p.name) = public.crm_norm(c->>'product_interest');
  if v_prod is not null then insert into public.opportunity_products (opportunity_id, product_id, quantity) values (v_opp, v_prod, nullif(c->>'units', '')::int); end if;

  if nullif(c#>>'{alert,reason}', '') is not null then
    insert into public.opportunity_alerts (opportunity_id, reason, due_on, status, created_by)
    values (v_opp, btrim(c#>>'{alert,reason}'), nullif(c#>>'{alert,due_on}', '')::date, case when c#>>'{alert,status}' = 'resolved' then 'resolved' else 'pending' end, b.created_by);
  end if;

  v_basis := nullif(c->>'amount_basis', ''); v_amt := nullif(c->>'amount', '')::numeric; v_cstat := nullif(c->>'contract_status', '');
  if v_amt is not null and v_basis = 'catalog_reference' then
    insert into public.opportunity_valuations (opportunity_id, kind, amount, currency, tax_included, note, created_by) values (v_opp, 'catalog_reference', v_amt, coalesce(c->>'currency', 'USD'), false, 'Importación', b.created_by);
  elsif v_amt is not null and v_basis is distinct from 'agreed' then
    insert into public.opportunity_valuations (opportunity_id, kind, amount, currency, tax_included, note, created_by) values (v_opp, 'projected', v_amt, coalesce(c->>'currency', 'USD'), false, 'Importación (base no indicada)', b.created_by);
  end if;
  if (v_basis = 'agreed' and v_amt is not null) or (v_cstat is not null and v_cstat <> 'not_sent') then
    insert into public.contracts (organization_id, project_id, opportunity_id, status, agreed_amount, currency, tax_included, source_batch_id, created_by)
    values (b.organization_id, b.project_id, v_opp, coalesce(v_cstat, 'draft'), case when v_basis = 'agreed' then v_amt end, coalesce(c->>'currency', 'USD'), false, b.id, b.created_by);
  end if;
  if nullif(c#>>'{stand,size}', '') is not null or coalesce(nullif(c#>>'{stand,modules}', '')::int, 0) > 0 or jsonb_array_length(coalesce(c#>'{stand,numbers}', '[]')) > 0 then
    insert into public.stand_commitments (organization_id, project_id, opportunity_id, size_code, modules_count, stand_numbers)
    values (b.organization_id, b.project_id, v_opp, nullif(c#>>'{stand,size}', ''), nullif(c#>>'{stand,modules}', '')::int,
            coalesce(array(select jsonb_array_elements_text(c#>'{stand,numbers}')), '{}'));
  end if;

  -- historial cronológico dinámico (toques e hito); fechas desconocidas se conservan como NULL
  for t in select * from jsonb_array_elements(coalesce(c->'touches', '[]')) loop
    v_n := v_n + 1;
    v_when := case when nullif(t->>'date', '') is null then null else ((t->>'date')::date + time '12:00') at time zone v_tz end;
    v_media := nullif(t->>'media', ''); v_out := nullif(t->>'outcome', '');
    if v_media is not null and not exists (select 1 from public.catalogs k where k.kind = 'touch_media' and k.code = v_media) then v_media := 'other'; end if;
    if v_out is not null and not exists (select 1 from public.catalogs k where k.kind = 'contact_outcome' and k.code = v_out) then v_out := null; end if;
    insert into public.interactions (organization_id, project_id, opportunity_id, actor_id, interaction_type, occurred_at, date_only, notes, origin, media_code, response_outcome,
        handled_by_kind, seq, source_batch_id, source_ref, idempotency_key)
    values (b.organization_id, b.project_id, v_opp, b.created_by, 'touch', v_when, v_when is not null, nullif(btrim(t->>'note'), ''), 'import', v_media, v_out,
        'unknown', coalesce(nullif(t->>'seq', '')::int, v_n), b.id, r.source_record_id, 'imp:' || r.id || ':t' || coalesce(t->>'seq', v_n::text))
    on conflict (idempotency_key) where idempotency_key is not null do nothing;
  end loop;
  if c->'milestone' is not null and jsonb_typeof(c->'milestone') = 'object' then
    insert into public.interactions (organization_id, project_id, opportunity_id, actor_id, interaction_type, occurred_at, date_only, notes, origin, media_code, source_batch_id, source_ref, idempotency_key)
    values (b.organization_id, b.project_id, v_opp, b.created_by, 'milestone',
      case when nullif(c#>>'{milestone,date}', '') is null then null else ((c#>>'{milestone,date}')::date + time '12:00') at time zone v_tz end,
      nullif(c#>>'{milestone,date}', '') is not null, nullif(btrim(c#>>'{milestone,note}'), ''), 'import', nullif(c#>>'{milestone,media}', ''), b.id, r.source_record_id, 'imp:' || r.id || ':m')
    on conflict (idempotency_key) where idempotency_key is not null do nothing;
  end if;
  return v_opp;
end $$;

create or replace function public.crm_import_commit(p_batch uuid, p_limit integer default 100)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare b public.import_batches%rowtype; r record; v_opp uuid; v_done int := 0; v_err int := 0; v_skip int := 0; v_left int; v_counts jsonb;
begin
  select * into b from public.import_batches where id = p_batch for update;
  if not found or not public.crm_is_manager(b.organization_id, b.project_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  if b.status not in ('validated', 'approved', 'committing', 'partial') then raise exception 'import_batch_not_validated' using errcode = '22023'; end if;
  if b.locked_until is not null and b.locked_until > now() and b.status = 'committing' then raise exception 'import_batch_locked' using errcode = '55P03'; end if;
  update public.import_batches set status = 'committing', locked_until = now() + interval '2 minutes' where id = p_batch;
  for r in select id, row_no, status from public.import_rows where batch_id = p_batch and status in ('valid', 'warning', 'skipped') order by row_no limit least(greatest(p_limit, 1), 500) for update skip locked loop
    if r.status = 'skipped' then update public.import_rows set status = 'skipped' where id = r.id; v_skip := v_skip + 1; continue; end if;
    begin
      v_opp := public.crm_import_commit_row(r.id);
      update public.import_rows set status = 'committed', opportunity_id = v_opp, attempts = attempts + 1, error_code = null, updated_at = now() where id = r.id;
      v_done := v_done + 1;
    exception when others then
      update public.import_rows set status = 'error', attempts = attempts + 1, error_code = left(sqlerrm, 200), updated_at = now() where id = r.id;
      insert into public.import_issues (batch_id, row_no, severity, code, message) values (p_batch, r.row_no, 'error', 'commit_failed', left(sqlerrm, 200));
      v_err := v_err + 1;
    end;
  end loop;
  select count(*) into v_left from public.import_rows where batch_id = p_batch and status in ('valid', 'warning');
  select coalesce(jsonb_object_agg(status, n), '{}') into v_counts from (select status, count(*) n from public.import_rows where batch_id = p_batch group by status) s;
  update public.import_batches set locked_until = null, stats = v_counts,
    status = case when v_left > 0 then 'committing'
                  when exists (select 1 from public.import_rows where batch_id = p_batch and status in ('error', 'conflict')) then 'partial' else 'committed' end,
    closed_at = case when v_left = 0 then now() end where id = p_batch;
  if v_left = 0 then perform public.crm_audit(b.organization_id, 'import_commit', 'import_batch', p_batch, v_counts); end if;
  return jsonb_build_object('processed', v_done + v_err + v_skip, 'committed', v_done, 'errors', v_err, 'skipped', v_skip, 'remaining', v_left, 'counts', v_counts);
end $$;

-- ---------------------------------------------------------------------------
-- 20. Eventos externos (idempotencia con lease) e integraciones (SOLO service_role)
-- ---------------------------------------------------------------------------
create or replace function public.crm_event_begin(p_provider text, p_type text, p_key text, p_payload jsonb, p_org uuid, p_conn uuid)
returns table (event_id uuid, early jsonb)
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_new uuid; v_ev public.external_events%rowtype;
begin
  if coalesce(btrim(p_key), '') = '' then raise exception 'idempotency_key_required' using errcode = '22023'; end if;
  insert into public.external_events (provider, event_type, idempotency_key, payload, status, organization_id, connection_id, attempts, lease_until)
  values (p_provider, p_type, p_key, coalesce(p_payload, '{}'::jsonb), 'received', p_org, p_conn, 1, now() + interval '2 minutes')
  on conflict (provider, idempotency_key) do nothing returning id into v_new;
  if v_new is not null then return query select v_new, null::jsonb; return; end if;
  select * into v_ev from public.external_events x where x.provider = p_provider and x.idempotency_key = p_key for update;
  if v_ev.status = 'processed' then return query select v_ev.id, coalesce(v_ev.result, '{}'::jsonb) || jsonb_build_object('replayed', true); return; end if;
  if v_ev.status = 'received' and coalesce(v_ev.lease_until, now()) > now() then return query select v_ev.id, jsonb_build_object('status', 'in_progress'); return; end if;
  update public.external_events set status = 'received', error = null, attempts = attempts + 1, lease_until = now() + interval '2 minutes' where id = v_ev.id;
  return query select v_ev.id, null::jsonb;
end $$;
create or replace function public.crm_event_finish(p_id uuid, p_status text, p_result jsonb, p_error text)
returns void language sql security definer set search_path = public, pg_temp as $$
  update public.external_events set status = p_status, result = p_result, error = p_error, processed_at = now(), lease_until = null where id = p_id;
$$;

create or replace function public.crm_agent_find(p_connection uuid, p_seller_provider text, p_seller_external_id text, p_q text)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare cn public.integration_connections%rowtype; v_emp uuid; v_mgr boolean; v_q text := btrim(coalesce(p_q, '')); v_rows jsonb;
begin
  select * into cn from public.integration_connections where id = p_connection and status = 'active';
  if not found then raise exception 'unknown_connection' using errcode = '28000'; end if;
  select si.empleado_id into v_emp from public.seller_identities si where si.provider = lower(btrim(p_seller_provider)) and si.external_id = btrim(p_seller_external_id)
    and si.is_active and si.is_verified and si.organization_id = cn.organization_id;
  if v_emp is null then raise exception 'unknown_seller' using errcode = '28000'; end if;
  if length(v_q) < 3 then raise exception 'search_criteria_required' using errcode = '22023'; end if;
  select exists (select 1 from public.memberships m where m.empleado_id = v_emp and m.is_active and m.organization_id = cn.organization_id and m.role in ('admin', 'supervisor')
                 and (m.project_id is null or m.project_id = cn.project_id)) into v_mgr;
  select coalesce(jsonb_agg(to_jsonb(x)), '[]') into v_rows from (
    select v.id, v.company_name, v.contact_name, v.stage_name, right(regexp_replace(coalesce(v.contact_phone, ''), '\D', '', 'g'), 4) as phone_last4
    from public.v_opportunities v
    where v.organization_id = cn.organization_id and (cn.project_id is null or v.project_id = cn.project_id) and v.archived_at is null
      and (v_mgr or v_emp in (v.sdr_id, v.closer_id, v.ops_id))
      and (v.company_name ilike '%' || v_q || '%' or v.contact_name ilike '%' || v_q || '%' or lower(v.contact_email) = lower(v_q))
    order by v.company_name limit 10) x;
  return jsonb_build_object('candidates', v_rows);
end $$;

-- La IA registra un toque (nunca cambia etapa, responsables ni importes)
create or replace function public.crm_agent_register_touch(p_connection uuid, p_seller_provider text, p_seller_external_id text, p_key text, p_opp uuid, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare cn public.integration_connections%rowtype; v_emp uuid; v_ev uuid; v_early jsonb; v_id uuid; o public.opportunities%rowtype; v_res jsonb; v_seq int;
begin
  select * into cn from public.integration_connections where id = p_connection and status = 'active';
  if not found then return jsonb_build_object('status', 'error', 'code', 'unknown_connection'); end if;
  select b.event_id, b.early into v_ev, v_early from public.crm_event_begin('agent:' || cn.provider, 'touch', p_key, p_payload, cn.organization_id, cn.id) b;
  if v_early is not null then return v_early; end if;
  begin
    select si.empleado_id into v_emp from public.seller_identities si where si.provider = lower(btrim(p_seller_provider)) and si.external_id = btrim(p_seller_external_id)
      and si.is_active and si.is_verified and si.organization_id = cn.organization_id;
    if v_emp is null then raise exception 'unknown_seller' using errcode = '28000'; end if;
    select * into o from public.opportunities where id = p_opp and organization_id = cn.organization_id and (cn.project_id is null or project_id = cn.project_id);
    if not found then raise exception 'lead_not_found' using errcode = 'P0002'; end if;
    if not (exists (select 1 from public.opportunity_assignments a where a.opportunity_id = o.id and a.is_current and a.empleado_id = v_emp)
            or exists (select 1 from public.memberships m where m.empleado_id = v_emp and m.is_active and m.organization_id = o.organization_id and m.role in ('admin', 'supervisor'))) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    select coalesce(max(seq), 0) + 1 into v_seq from public.interactions where opportunity_id = o.id and interaction_type = 'touch';
    v_id := public.crm_log(o.id, 'touch', coalesce(nullif(p_payload->>'occurred_at', '')::timestamptz, now()), nullif(btrim(p_payload->>'notes'), ''), null, 'ai_agent',
             jsonb_build_object('connection', cn.id), 'agent:' || p_key, nullif(p_payload->>'media', ''), nullif(p_payload->>'outcome', ''), 'ai', v_seq, false, null, v_emp);
    v_res := jsonb_build_object('status', 'applied', 'interaction_id', v_id);
    perform public.crm_event_finish(v_ev, 'processed', v_res, null);
    return v_res;
  exception when others then
    perform public.crm_event_finish(v_ev, 'failed', null, sqlerrm);
    return jsonb_build_object('status', 'error', 'code', sqlstate, 'message', sqlerrm);
  end;
end $$;

-- Alta de prospecto desde una integración (p. ej. Vambe). No sobrescribe asignaciones de sincronizaciones previas.
create or replace function public.crm_agent_ingest_lead(p_connection uuid, p_key text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  cn public.integration_connections%rowtype; v_ev uuid; v_early jsonb; v_ext text; v_co uuid; v_ct uuid; v_opp uuid; v_stage uuid; v_res jsonb;
  v_email text; v_digits text; v_dups jsonb; v_existing uuid; v_label text; v_owner uuid;
begin
  select * into cn from public.integration_connections where id = p_connection and status = 'active' and project_id is not null;
  if not found then return jsonb_build_object('status', 'error', 'code', 'unknown_connection'); end if;
  select b.event_id, b.early into v_ev, v_early from public.crm_event_begin('conn:' || cn.provider, 'lead', p_key, p_payload, cn.organization_id, cn.id) b;
  if v_early is not null then return v_early; end if;
  begin
    v_ext := nullif(btrim(p_payload->>'external_id'), '');
    v_email := nullif(lower(btrim(p_payload->>'email')), ''); v_digits := regexp_replace(coalesce(p_payload->>'phone', ''), '\D', '', 'g');
    if coalesce(btrim(p_payload->>'company'), btrim(p_payload->>'name'), '') = '' then raise exception 'name_required' using errcode = '22023'; end if;
    if v_ext is not null then
      select oc.opportunity_id into v_existing from public.external_identities ei join public.opportunity_contacts oc on oc.contact_id = ei.contact_id
      where ei.organization_id = cn.organization_id and ei.provider = cn.provider and ei.external_id = v_ext limit 1;
      if v_existing is not null then
        v_res := jsonb_build_object('status', 'existing', 'opportunity_id', v_existing);   -- no se toca nada
        perform public.crm_event_finish(v_ev, 'processed', v_res, null); return v_res;
      end if;
    end if;
    if not coalesce((p_payload->>'allow_duplicate')::boolean, false) then
      select coalesce(jsonb_agg(distinct jsonb_build_object('opportunity_id', oc.opportunity_id)), '[]') into v_dups
      from public.contact_points cp join public.opportunity_contacts oc on oc.contact_id = cp.contact_id
      where cp.organization_id = cn.organization_id and ((v_email is not null and cp.kind = 'email' and cp.normalized_value = v_email)
            or (length(v_digits) >= 7 and cp.kind in ('phone', 'whatsapp') and right(cp.normalized_value, 10) = right(v_digits, 10)));
      if jsonb_array_length(v_dups) > 0 then
        v_res := jsonb_build_object('status', 'duplicate_candidates', 'candidates', v_dups);
        perform public.crm_event_finish(v_ev, 'processed', v_res, null); return v_res;
      end if;
    end if;
    select js.id into v_stage from public.journey_stages js join public.journeys j on j.id = js.journey_id where j.project_id = cn.project_id and j.is_default order by js.sort_order limit 1;
    insert into public.prospect_companies (organization_id, name, data_origin) values (cn.organization_id, left(coalesce(btrim(p_payload->>'company'), btrim(p_payload->>'name')), 180), 'integration') returning id into v_co;
    insert into public.contacts (organization_id, company_id, full_name, data_origin) values (cn.organization_id, v_co, nullif(btrim(p_payload->>'name'), ''), 'integration') returning id into v_ct;
    if v_email is not null then insert into public.contact_points (organization_id, contact_id, kind, value, normalized_value, is_primary) values (cn.organization_id, v_ct, 'email', v_email, v_email, true); end if;
    if length(v_digits) >= 7 then insert into public.contact_points (organization_id, contact_id, kind, value, normalized_value, is_primary) values (cn.organization_id, v_ct, 'phone', btrim(p_payload->>'phone'), v_digits, true); end if;
    if v_ext is not null then insert into public.external_identities (organization_id, contact_id, connection_id, provider, external_id) values (cn.organization_id, v_ct, cn.id, cn.provider, v_ext); end if;
    v_owner := cn.origin_owner_empleado_id; v_label := cn.origin_owner_label;
    insert into public.opportunities (organization_id, project_id, company_id, journey_stage_id, origin_kind, origin_owner_id, origin_owner_label, entered_crm_on, data_origin, source_record_id, notes)
    values (cn.organization_id, cn.project_id, v_co, v_stage, 'new', v_owner, v_label, current_date, 'integration', case when v_ext is not null then cn.provider || ':' || v_ext end, nullif(btrim(p_payload->>'notes'), ''))
    returning id into v_opp;
    insert into public.opportunity_contacts values (v_opp, v_ct, 'primary');
    insert into public.opportunity_stage_history (opportunity_id, from_stage_id, to_stage_id, reason, source) values (v_opp, null, v_stage, 'Alta por integración', cn.provider);
    -- responsable operativo inicial: solo si la identidad de origen está verificada (empleado vinculado)
    if v_owner is not null and public.crm_member_eligible(v_owner, cn.organization_id, cn.project_id, 'operations') then
      insert into public.opportunity_assignments (opportunity_id, role, empleado_id, assignee_label, source) values (v_opp, 'operations', v_owner, v_label, 'integration');
    end if;
    insert into public.interactions (organization_id, project_id, opportunity_id, interaction_type, occurred_at, notes, origin, handled_by_kind, idempotency_key)
    values (cn.organization_id, cn.project_id, v_opp, 'commercial_event', now(), 'Prospecto recibido desde ' || cn.provider, 'external_integration', 'automation', 'lead:' || cn.id || ':' || p_key);
    update public.integration_connections set last_event_at = now() where id = cn.id;
    v_res := jsonb_build_object('status', 'created', 'opportunity_id', v_opp);
    perform public.crm_event_finish(v_ev, 'processed', v_res, null);
    return v_res;
  exception when others then
    perform public.crm_event_finish(v_ev, 'failed', null, sqlerrm);
    return jsonb_build_object('status', 'error', 'code', sqlstate, 'message', sqlerrm);
  end;
end $$;

create or replace function public.crm_agent_ingest_message(p_connection uuid, p_key text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  cn public.integration_connections%rowtype; v_ev uuid; v_early jsonb; v_acc public.channel_accounts%rowtype; v_conv public.conversations%rowtype; v_msg uuid;
  v_contact text; v_ct uuid; v_opp uuid; v_n int; v_dir text; v_by text; v_sent timestamptz; v_res jsonb; v_ext_conv text; v_ext_msg text; v_digits text; v_status text;
begin
  select * into cn from public.integration_connections where id = p_connection and status = 'active';
  if not found then return jsonb_build_object('status', 'error', 'code', 'unknown_connection'); end if;
  select b.event_id, b.early into v_ev, v_early from public.crm_event_begin('conn:' || cn.provider, 'message', p_key, p_payload, cn.organization_id, cn.id) b;
  if v_early is not null then return v_early; end if;
  begin
    select * into v_acc from public.channel_accounts where id = (p_payload->>'channel_account_id')::uuid and organization_id = cn.organization_id and is_active;
    if not found then raise exception 'channel_account_not_found' using errcode = 'P0002'; end if;
    v_ext_conv := nullif(btrim(p_payload->>'external_conversation_id'), ''); v_ext_msg := nullif(btrim(p_payload->>'external_message_id'), '');
    if v_ext_conv is null or v_ext_msg is null then raise exception 'external_ids_required' using errcode = '22023'; end if;
    v_dir := p_payload->>'direction'; if v_dir not in ('inbound', 'outbound') then raise exception 'invalid_direction' using errcode = '22023'; end if;
    v_by := coalesce(nullif(p_payload->>'handled_by', ''), case when v_dir = 'inbound' then 'contact' else 'automation' end);
    if v_by not in ('contact', 'human', 'ai', 'automation') then raise exception 'invalid_handled_by' using errcode = '22023'; end if;
    v_status := case when v_dir = 'inbound' then 'received' when coalesce(p_payload->>'delivery_status', 'sent') in ('sent', 'failed') then p_payload->>'delivery_status'
                     when p_payload->>'delivery_status' = 'draft' then 'draft' else 'sent' end;
    v_sent := coalesce(nullif(p_payload->>'sent_at', '')::timestamptz, now());
    select * into v_conv from public.conversations where channel_account_id = v_acc.id and external_conversation_id = v_ext_conv;
    if not found then
      v_contact := nullif(btrim(p_payload->>'contact_external_id'), ''); v_digits := regexp_replace(coalesce(v_contact, ''), '\D', '', 'g');
      select ei.contact_id into v_ct from public.external_identities ei where ei.organization_id = cn.organization_id and ei.provider in (cn.provider, 'phone') and ei.external_id = v_contact limit 1;
      if v_ct is null and length(v_digits) >= 7 then
        select count(distinct cp.contact_id), min(cp.contact_id::text)::uuid into v_n, v_ct from public.contact_points cp
        where cp.organization_id = cn.organization_id and cp.kind in ('phone', 'whatsapp') and right(cp.normalized_value, 10) = right(v_digits, 10);
        if v_n <> 1 then v_ct := null; end if;     -- ambiguo: no se vincula automáticamente
      end if;
      if v_ct is not null then
        select count(*), min(oc.opportunity_id::text)::uuid into v_n, v_opp from public.opportunity_contacts oc join public.opportunities o on o.id = oc.opportunity_id
        where oc.contact_id = v_ct and o.archived_at is null and (cn.project_id is null or o.project_id = cn.project_id);
        if v_n <> 1 then v_opp := null; end if;
      end if;
      insert into public.conversations (channel_account_id, organization_id, project_id, connection_id, contact_id, opportunity_id, external_conversation_id, contact_label, origin)
      values (v_acc.id, cn.organization_id, coalesce(cn.project_id, v_acc.project_id), cn.id, v_ct, v_opp, v_ext_conv, left(coalesce(p_payload->>'contact_label', v_contact), 120), cn.provider)
      returning * into v_conv;
    end if;
    if v_dir = 'outbound' and nullif(p_payload->>'queued_message_id', '') is not null then
      -- confirmación de entrega de un mensaje aprobado en cola: se actualiza el mismo registro (sin duplicar)
      update public.messages set delivery_status = v_status, external_message_id = v_ext_msg, sent_at = v_sent
      where id = (p_payload->>'queued_message_id')::uuid and conversation_id = v_conv.id and delivery_status = 'approved' returning id into v_msg;
    end if;
    if v_msg is null then
      insert into public.messages (conversation_id, external_message_id, direction, message_type, body, sent_at, handled_by, delivery_status)
      values (v_conv.id, v_ext_msg, v_dir, coalesce(nullif(p_payload->>'message_type', ''), 'text'), p_payload->>'body', v_sent, v_by, v_status)
      on conflict (conversation_id, external_message_id) do nothing returning id into v_msg;
    end if;
    if v_msg is not null then
      update public.conversations set last_message_at = greatest(coalesce(last_message_at, v_sent), v_sent),
        last_message_preview = case when last_message_at is null or v_sent >= last_message_at then left(coalesce(p_payload->>'body', '[adjunto]'), 140) else last_message_preview end,
        controller = case when v_by = 'human' then 'human' else controller end,
        controller_lease_until = case when v_by = 'human' then now() + interval '2 hours' else controller_lease_until end
      where id = v_conv.id;
    end if;
    update public.integration_connections set last_event_at = now() where id = cn.id;
    v_res := jsonb_build_object('status', case when v_msg is null then 'duplicate_message' else 'created' end, 'conversation_id', v_conv.id, 'message_id', v_msg, 'linked', v_conv.opportunity_id is not null);
    perform public.crm_event_finish(v_ev, 'processed', v_res, null);
    return v_res;
  exception when others then
    perform public.crm_event_finish(v_ev, 'failed', null, sqlerrm);
    return jsonb_build_object('status', 'error', 'code', sqlstate, 'message', sqlerrm);
  end;
end $$;

-- Un solo agente por conversación: control atómico con lease
create or replace function public.crm_agent_acquire(p_conv uuid, p_controller text, p_lease_seconds integer default 120)
returns boolean language plpgsql security definer set search_path = public, pg_temp as $$
declare v int;
begin
  if p_controller not in ('vambe_bot', 'n8n_agent') then raise exception 'invalid_controller' using errcode = '22023'; end if;
  update public.conversations set controller = p_controller, controller_lease_until = now() + make_interval(secs => least(greatest(p_lease_seconds, 10), 900))
  where id = p_conv and (controller = 'none' or controller = p_controller or controller_lease_until is null or controller_lease_until < now())
    and not (controller = 'human' and coalesce(controller_lease_until, now()) > now());
  get diagnostics v = row_count;
  return v = 1;
end $$;
create or replace function public.crm_agent_release(p_conv uuid, p_controller text)
returns void language sql security definer set search_path = public, pg_temp as $$
  update public.conversations set controller = 'none', controller_lease_until = null where id = p_conv and controller = p_controller;
$$;
-- Borrador de IA para revisión humana (nunca se envía sin aprobación)
create or replace function public.crm_agent_draft_reply(p_conv uuid, p_body text, p_controller text default 'n8n_agent')
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.conversations%rowtype; v uuid;
begin
  select * into c from public.conversations where id = p_conv for update;
  if not found or c.controller <> p_controller or coalesce(c.controller_lease_until, now()) < now() then raise exception 'conversation_not_controlled' using errcode = '55006'; end if;
  insert into public.messages (conversation_id, external_message_id, direction, body, handled_by, delivery_status)
  values (p_conv, 'draft:' || gen_random_uuid()::text, 'outbound', p_body, 'ai', 'draft') returning id into v;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- Pabbly: leads se conserva como bandeja de entrada. La conexión Pabbly activa es ÚNICA (índice uq_pabbly_active);
-- si no existe, no tiene proyecto o hay ambigüedad, el prospecto NO se pierde: queda en leads, se registra el error
-- recuperable en audit_log y se reprocesa con crm_reprocess_pabbly_leads().
create or replace function public.crm_intake_lead(p_lead_id uuid)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare
  l public.leads%rowtype; cn public.integration_connections%rowtype; v_n int; v_co uuid; v_ct uuid; v_opp uuid; v_stage uuid;
  v_email text; v_digits text; v_phone text; v_name text;
begin
  select * into l from public.leads where id = p_lead_id for update;
  if not found then return null; end if;
  if l.opportunity_id is not null then return l.opportunity_id; end if;
  select count(*) into v_n from public.integration_connections where provider = 'pabbly' and status = 'active';
  if v_n <> 1 then raise exception 'pabbly_connection_unresolved: % conexiones Pabbly activas (se requiere exactamente 1)', v_n; end if;
  select * into cn from public.integration_connections where provider = 'pabbly' and status = 'active';
  if cn.project_id is null then raise exception 'pabbly_connection_without_project'; end if;
  select js.id into v_stage from public.journey_stages js join public.journeys j on j.id = js.journey_id
  where j.project_id = cn.project_id and j.is_default and js.is_active order by js.sort_order limit 1;
  if v_stage is null then raise exception 'journey_not_configured'; end if;
  v_name := coalesce(nullif(btrim(l.company), ''), nullif(btrim(l.name), ''));
  if v_name is null then raise exception 'lead_without_name'; end if;
  v_email := nullif(lower(btrim(l.email)), '');
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_email := null; end if;
  v_phone := nullif(btrim(to_jsonb(l)->>'phone'), ''); v_digits := regexp_replace(coalesce(v_phone, ''), '\D', '', 'g');

  -- 1) contacto existente en la MISMA organización (correo o teléfono verificados; solo si es único)
  select count(*), min(q.contact_id::text)::uuid into v_n, v_ct from (
    select distinct cp.contact_id from public.contact_points cp
    where cp.organization_id = cn.organization_id
      and ((v_email is not null and cp.kind = 'email' and cp.normalized_value = v_email)
        or (length(v_digits) >= 7 and cp.kind in ('phone', 'whatsapp') and right(cp.normalized_value, 10) = right(v_digits, 10)))) q;
  if v_n = 1 then
    select company_id into v_co from public.contacts where id = v_ct;
  else
    v_ct := null;
    -- 2) empresa existente por nombre normalizado en la organización (la más antigua)
    select id into v_co from public.prospect_companies where organization_id = cn.organization_id and normalized_name = public.crm_norm(v_name) order by created_at, id limit 1;
    if v_co is null then
      insert into public.prospect_companies (organization_id, name, data_origin, source_ref) values (cn.organization_id, left(v_name, 180), 'pabbly', l.id::text) returning id into v_co;
    end if;
    insert into public.contacts (organization_id, company_id, full_name, data_origin) values (cn.organization_id, v_co, nullif(btrim(l.name), ''), 'pabbly') returning id into v_ct;
    if v_email is not null then insert into public.contact_points (organization_id, contact_id, kind, value, normalized_value, is_primary) values (cn.organization_id, v_ct, 'email', v_email, v_email, true); end if;
    if length(v_digits) >= 7 then insert into public.contact_points (organization_id, contact_id, kind, value, normalized_value, is_primary) values (cn.organization_id, v_ct, 'phone', v_phone, v_digits, true); end if;
  end if;
  if v_co is null then raise exception 'contact_without_company'; end if;

  insert into public.opportunities (organization_id, project_id, company_id, journey_stage_id, lead_id, origin_kind, entered_crm_on, data_origin, source_record_id, notes)
  values (cn.organization_id, cn.project_id, v_co, v_stage, l.id, case when l.source = 'referred' then 'referred' else 'new' end, current_date, 'pabbly', 'pabbly:' || l.id::text, nullif(btrim(l.notes), ''))
  returning id into v_opp;
  insert into public.opportunity_contacts values (v_opp, v_ct, 'primary');
  insert into public.opportunity_stage_history (opportunity_id, from_stage_id, to_stage_id, reason, source) values (v_opp, null, v_stage, 'Alta por Pabbly', 'pabbly');
  if l.empleado_id is not null and public.crm_member_eligible(l.empleado_id, cn.organization_id, cn.project_id, 'sdr') then
    insert into public.opportunity_assignments (opportunity_id, role, empleado_id, assignee_label, source)
    values (v_opp, 'sdr', l.empleado_id, (select nombre from public.empleados where id = l.empleado_id), 'integration');
  end if;
  update public.leads set opportunity_id = v_opp where id = l.id;
  update public.integration_connections set last_event_at = now() where id = cn.id;
  return v_opp;
end $$;

create or replace function public.crm_leads_intake()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  begin
    perform public.crm_intake_lead(new.id);          -- subtransacción: un fallo no revierte el alta de Pabbly
  exception when others then
    begin
      insert into public.audit_log (organization_id, action, entity, entity_id, detail)
      values (null, 'pabbly_intake_error', 'lead', new.id, jsonb_build_object('error', left(sqlerrm, 300), 'recoverable', true));
    exception when others then
      raise warning 'crm_leads_intake: %', sqlerrm;
    end;
  end;
  return null;
end $$;
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_leads_intake' and tgrelid = 'public.leads'::regclass) then
    create trigger trg_leads_intake after insert on public.leads for each row execute function public.crm_leads_intake();
  end if;
end $$;

-- Reproceso de prospectos que quedaron sin oportunidad (solo administrador organizacional)
create or replace function public.crm_reprocess_pabbly_leads(p_limit integer default 200)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare r record; v_ok int := 0; v_fail int := 0; v_org uuid;
begin
  select organization_id into v_org from public.integration_connections where provider = 'pabbly' and status = 'active' limit 1;
  if v_org is null or not public.crm_has_role(v_org, null, array['admin']) then raise exception 'forbidden' using errcode = '42501'; end if;
  for r in select id from public.leads where opportunity_id is null order by created_at limit least(greatest(p_limit, 1), 1000) loop
    begin
      perform public.crm_intake_lead(r.id); v_ok := v_ok + 1;
    exception when others then
      v_fail := v_fail + 1;
      insert into public.audit_log (organization_id, action, entity, entity_id, detail) values (v_org, 'pabbly_intake_error', 'lead', r.id, jsonb_build_object('error', left(sqlerrm, 300), 'recoverable', true));
    end;
  end loop;
  return jsonb_build_object('linked', v_ok, 'failed', v_fail);
end $$;

-- Cambios de clasificación en leads (Pabbly/legado): registro seguro, sin fallar nunca
create or replace function public.crm_log_classification_change()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  begin
    if new.opportunity_id is not null then
      insert into public.interactions (organization_id, project_id, opportunity_id, lead_id, interaction_type, occurred_at, notes, origin, handled_by_kind)
      select o.organization_id, o.project_id, o.id, new.id, 'note', now(), 'Clasificación recibida: ' || coalesce(new.classification, '(vacía)'),
             case when auth.uid() is null then 'external_integration' else 'manual' end, 'automation'
      from public.opportunities o where o.id = new.opportunity_id;
    end if;
  exception when others then
    raise warning 'crm_log_classification_change: %', sqlerrm;
  end;
  return null;
end $$;
do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_leads_classification_log' and tgrelid = 'public.leads'::regclass) then
    create trigger trg_leads_classification_log after update of classification on public.leads
      for each row when (old.classification is distinct from new.classification) execute function public.crm_log_classification_change();
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 22. RLS: aislamiento por organización / proyecto / membresía. Sin membresía = sin acceso comercial.
-- ---------------------------------------------------------------------------
do $$
declare t text; pol record;
begin
  -- Se reemplazan TODAS las políticas de las tablas reutilizadas (las de 002 usaban roles globales sin organización).
  foreach t in array array['organizations', 'projects', 'memberships', 'catalogs', 'journeys', 'journey_stages', 'prospect_companies', 'contacts', 'contact_points',
      'opportunities', 'opportunity_contacts', 'opportunity_assignments', 'opportunity_stage_history', 'opportunity_alerts', 'opportunity_products',
      'opportunity_valuations', 'contracts', 'payments', 'stand_commitments', 'integration_connections', 'external_identities', 'import_profiles',
      'import_batches', 'import_rows', 'import_issues', 'audit_log', 'interactions', 'appointments', 'tickets', 'conversations', 'messages',
      'message_attachments', 'products', 'campaigns', 'campaign_products', 'channels', 'channel_accounts', 'external_events', 'seller_identities'] loop
    for pol in select policyname from pg_policies where schemaname = 'public' and tablename = t loop
      execute format('drop policy %I on public.%I', pol.policyname, t);
    end loop;
  end loop;
  -- leads (bandeja Pabbly): se conservan las políticas INSERT; lectura/edición solo de filas propias
  for pol in select policyname from pg_policies where schemaname = 'public' and tablename = 'leads' and cmd in ('SELECT', 'UPDATE', 'DELETE', 'ALL') loop
    execute format('drop policy %I on public.leads', pol.policyname);
  end loop;
  foreach t in array array['organizations', 'projects', 'memberships', 'catalogs', 'journeys', 'journey_stages', 'prospect_companies', 'contacts', 'contact_points',
      'opportunities', 'opportunity_contacts', 'opportunity_assignments', 'opportunity_stage_history', 'opportunity_alerts', 'opportunity_products',
      'opportunity_valuations', 'contracts', 'payments', 'stand_commitments', 'integration_connections', 'external_identities', 'import_profiles',
      'import_batches', 'import_rows', 'import_issues', 'audit_log', 'interactions', 'appointments', 'tickets', 'conversations', 'messages',
      'message_attachments', 'products', 'campaigns', 'campaign_products', 'channels', 'channel_accounts', 'external_events', 'seller_identities', 'leads'] loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;

-- Tablas heredadas sustituidas (siguen existiendo hasta 006): se anulan sus políticas antiguas (usaban funciones/roles globales) y se cierra el acceso.
do $$
declare t text; pol record;
begin
  foreach t in array array['lead_products', 'lead_campaigns', 'lead_classifications', 'lead_external_identities', 'sales', 'user_roles', 'project_members', 'campaign_products_legacy'] loop
    if to_regclass('public.' || t) is not null then
      for pol in select policyname from pg_policies where schemaname = 'public' and tablename = t loop
        execute format('drop policy %I on public.%I', pol.policyname, t);
      end loop;
      execute format('alter table public.%I enable row level security', t);
      execute format('revoke all on public.%I from public, anon, authenticated', t);
    end if;
  end loop;
  -- Directorio de empleados: solo la propia fila o personas que comparten organización (las políticas INSERT/UPDATE no se tocan)
  for pol in select policyname, cmd from pg_policies where schemaname = 'public' and tablename = 'empleados' loop
    if pol.cmd = 'SELECT' then execute format('drop policy %I on public.empleados', pol.policyname);
    elsif pol.cmd = 'ALL' then raise notice 'empleados: la política ALL "%" también concede lectura; revisarla manualmente', pol.policyname;
    end if;
  end loop;
  if not (select relrowsecurity from pg_class where oid = 'public.empleados'::regclass) then
    -- RLS estaba desactivado: se activa y se conserva el registro/edición de la propia fila
    alter table public.empleados enable row level security;
    execute 'drop policy if exists crm_empleados_insert_own on public.empleados';
    execute 'create policy crm_empleados_insert_own on public.empleados for insert to authenticated with check (id = auth.uid())';
    execute 'drop policy if exists crm_empleados_update_own on public.empleados';
    execute 'create policy crm_empleados_update_own on public.empleados for update to authenticated using (id = auth.uid()) with check (id = auth.uid())';
  end if;
end $$;
create policy crm_empleados_select on public.empleados for select to authenticated using (id = auth.uid() or public.crm_shares_org(id));

create policy crm_org_select on public.organizations for select to authenticated using (public.crm_is_member(id));
create policy crm_org_update on public.organizations for update to authenticated using (public.crm_has_role(id, null, array['admin'])) with check (public.crm_has_role(id, null, array['admin']));
create policy crm_proj_select on public.projects for select to authenticated using (public.crm_is_member(organization_id, id));
create policy crm_proj_insert on public.projects for insert to authenticated with check (public.crm_has_role(organization_id, null, array['admin']));
create policy crm_proj_update on public.projects for update to authenticated using (public.crm_has_role(organization_id, id, array['admin'])) with check (public.crm_has_role(organization_id, id, array['admin']));
create policy crm_memb_select on public.memberships for select to authenticated using (empleado_id = auth.uid() or public.crm_is_manager(organization_id, project_id));
create policy crm_cat_select on public.catalogs for select to authenticated using (organization_id is null and public.crm_is_staff() or public.crm_is_member(organization_id));
create policy crm_cat_insert on public.catalogs for insert to authenticated with check (organization_id is not null and public.crm_is_manager(organization_id));
create policy crm_cat_update on public.catalogs for update to authenticated using (organization_id is not null and public.crm_is_manager(organization_id)) with check (organization_id is not null and public.crm_is_manager(organization_id));
create policy crm_journeys_select on public.journeys for select to authenticated using (public.crm_is_member(public.crm_project_org(project_id), project_id));
create policy crm_journeys_write on public.journeys for all to authenticated using (public.crm_has_role(public.crm_project_org(project_id), project_id, array['admin'])) with check (public.crm_has_role(public.crm_project_org(project_id), project_id, array['admin']));
create policy crm_stages_select on public.journey_stages for select to authenticated using (exists (select 1 from public.journeys j where j.id = journey_id));
create policy crm_stages_write on public.journey_stages for all to authenticated
  using (exists (select 1 from public.journeys j where j.id = journey_id and public.crm_has_role(public.crm_project_org(j.project_id), j.project_id, array['admin'])))
  with check (exists (select 1 from public.journeys j where j.id = journey_id and public.crm_has_role(public.crm_project_org(j.project_id), j.project_id, array['admin'])));

create policy crm_company_select on public.prospect_companies for select to authenticated
  using (public.crm_is_manager(organization_id) and public.crm_is_member(organization_id) or exists (select 1 from public.opportunities o where o.company_id = prospect_companies.id));
create policy crm_contact_select on public.contacts for select to authenticated
  using (public.crm_is_manager(organization_id) or exists (select 1 from public.opportunity_contacts oc where oc.contact_id = contacts.id));
create policy crm_points_select on public.contact_points for select to authenticated using (exists (select 1 from public.contacts c where c.id = contact_id));
create policy crm_opp_select on public.opportunities for select to authenticated using (public.crm_opp_access(id));
create policy crm_oppc_select on public.opportunity_contacts for select to authenticated using (public.crm_opp_access(opportunity_id));
create policy crm_assign_select on public.opportunity_assignments for select to authenticated using (public.crm_opp_access(opportunity_id));
create policy crm_hist_select on public.opportunity_stage_history for select to authenticated using (public.crm_opp_access(opportunity_id));
create policy crm_alerts_select on public.opportunity_alerts for select to authenticated using (public.crm_opp_access(opportunity_id));
create policy crm_oppp_select on public.opportunity_products for select to authenticated using (public.crm_opp_access(opportunity_id));
create policy crm_val_select on public.opportunity_valuations for select to authenticated using (public.crm_opp_can_write(opportunity_id));
create policy crm_contracts_select on public.contracts for select to authenticated using (public.crm_opp_can_write(opportunity_id));
create policy crm_payments_select on public.payments for select to authenticated using (public.crm_opp_can_write(opportunity_id));
create policy crm_stands_select on public.stand_commitments for select to authenticated using (public.crm_opp_access(opportunity_id));
create policy crm_inter_select on public.interactions for select to authenticated using (opportunity_id is not null and public.crm_opp_access(opportunity_id));
create policy crm_appt_select on public.appointments for select to authenticated using (empleado_id = auth.uid() or (opportunity_id is not null and public.crm_opp_access(opportunity_id)));
create policy crm_tickets_select on public.tickets for select to authenticated using (empleado_id = auth.uid() or (opportunity_id is not null and public.crm_opp_access(opportunity_id)));
create policy crm_conv_select on public.conversations for select to authenticated using (public.crm_conv_access(id));
create policy crm_msg_select on public.messages for select to authenticated using (public.crm_conv_access(conversation_id));
create policy crm_att_select on public.message_attachments for select to authenticated using (exists (select 1 from public.messages m where m.id = message_id));

create policy crm_prod_select on public.products for select to authenticated using (public.crm_is_member(organization_id));
create policy crm_prod_insert on public.products for insert to authenticated with check (organization_id is not null and public.crm_is_manager(organization_id));
create policy crm_prod_update on public.products for update to authenticated using (public.crm_is_manager(organization_id)) with check (public.crm_is_manager(organization_id));
create policy crm_camp_select on public.campaigns for select to authenticated using (public.crm_is_member(organization_id, project_id));
create policy crm_camp_insert on public.campaigns for insert to authenticated with check (organization_id is not null and public.crm_is_manager(organization_id, project_id));
create policy crm_camp_update on public.campaigns for update to authenticated using (public.crm_is_manager(organization_id, project_id)) with check (public.crm_is_manager(organization_id, project_id));
create policy crm_cprod_select on public.campaign_products for select to authenticated using (exists (select 1 from public.campaigns c where c.id = campaign_id));
create policy crm_cprod_write on public.campaign_products for all to authenticated
  using (exists (select 1 from public.campaigns c where c.id = campaign_id and public.crm_is_manager(c.organization_id, c.project_id)))
  with check (exists (select 1 from public.campaigns c where c.id = campaign_id and public.crm_is_manager(c.organization_id, c.project_id)));
create policy crm_channels_select on public.channels for select to authenticated using (public.crm_is_staff());
create policy crm_chacc_select on public.channel_accounts for select to authenticated using (organization_id is not null and public.crm_is_member(organization_id, project_id));
create policy crm_chacc_insert on public.channel_accounts for insert to authenticated with check (organization_id is not null and public.crm_has_role(organization_id, project_id, array['admin', 'integraciones']));
create policy crm_chacc_update on public.channel_accounts for update to authenticated using (public.crm_has_role(organization_id, project_id, array['admin', 'integraciones'])) with check (public.crm_has_role(organization_id, project_id, array['admin', 'integraciones']));
create policy crm_conn_select on public.integration_connections for select to authenticated using (public.crm_has_role(organization_id, project_id, array['admin', 'supervisor', 'integraciones']));
create policy crm_conn_insert on public.integration_connections for insert to authenticated with check (public.crm_has_role(organization_id, project_id, array['admin', 'integraciones']));
create policy crm_conn_update on public.integration_connections for update to authenticated using (public.crm_has_role(organization_id, project_id, array['admin', 'integraciones'])) with check (public.crm_has_role(organization_id, project_id, array['admin', 'integraciones']));
create policy crm_extid_select on public.external_identities for select to authenticated using (exists (select 1 from public.contacts c where c.id = contact_id));
create policy crm_events_select on public.external_events for select to authenticated using (organization_id is not null and public.crm_has_role(organization_id, null, array['admin', 'integraciones']));
create policy crm_impprof_select on public.import_profiles for select to authenticated using (public.crm_is_manager(organization_id));
create policy crm_impb_select on public.import_batches for select to authenticated using (public.crm_is_manager(organization_id, project_id));
create policy crm_impr_select on public.import_rows for select to authenticated using (exists (select 1 from public.import_batches b where b.id = batch_id));
create policy crm_impi_select on public.import_issues for select to authenticated using (exists (select 1 from public.import_batches b where b.id = batch_id));
create policy crm_audit_select on public.audit_log for select to authenticated using (organization_id is not null and public.crm_has_role(organization_id, null, array['admin']));
-- seller_identities: RLS sin políticas (solo RPC / service_role)
create policy crm_leads_select_own on public.leads for select to authenticated using (empleado_id = auth.uid());
create policy crm_leads_update_own on public.leads for update to authenticated using (empleado_id = auth.uid()) with check (empleado_id = auth.uid());

-- ---------------------------------------------------------------------------
-- 23. Privilegios mínimos
-- ---------------------------------------------------------------------------
do $$
declare t text; f record;
begin
  foreach t in array array['organizations', 'projects', 'memberships', 'catalogs', 'journeys', 'journey_stages', 'prospect_companies', 'contacts', 'contact_points',
      'opportunities', 'opportunity_contacts', 'opportunity_assignments', 'opportunity_stage_history', 'opportunity_alerts', 'opportunity_products',
      'opportunity_valuations', 'contracts', 'payments', 'stand_commitments', 'integration_connections', 'external_identities', 'import_profiles',
      'import_batches', 'import_rows', 'import_issues', 'audit_log', 'interactions', 'appointments', 'tickets', 'conversations', 'messages',
      'message_attachments', 'products', 'campaigns', 'campaign_products', 'channels', 'channel_accounts', 'external_events', 'seller_identities'] loop
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('revoke truncate, references, trigger on public.%I from service_role', t);
  end loop;
  revoke truncate, references, trigger on public.leads, public.empleados from anon, authenticated, service_role;
  revoke all on public.v_opportunities from public, anon;

  grant select on public.organizations, public.projects, public.memberships, public.catalogs, public.journeys, public.journey_stages,
    public.prospect_companies, public.contacts, public.contact_points, public.opportunities, public.opportunity_contacts, public.opportunity_assignments,
    public.opportunity_stage_history, public.opportunity_alerts, public.opportunity_products, public.opportunity_valuations, public.contracts,
    public.payments, public.stand_commitments, public.integration_connections, public.external_identities, public.import_profiles, public.import_batches,
    public.import_rows, public.import_issues, public.audit_log, public.interactions, public.appointments, public.tickets, public.conversations,
    public.messages, public.message_attachments, public.products, public.campaigns, public.campaign_products, public.channels, public.channel_accounts,
    public.external_events, public.v_opportunities to authenticated;
  grant insert, update on public.projects, public.catalogs, public.journeys, public.journey_stages, public.products, public.campaigns,
    public.channel_accounts, public.integration_connections to authenticated;
  grant update on public.organizations to authenticated;
  grant insert, update, delete on public.campaign_products to authenticated;
  grant delete on public.journeys, public.journey_stages to authenticated;

  -- Funciones: nadie por defecto; luego se concede lo necesario
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'crm\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f.sig);
    -- EXECUTE por FIRMA EXACTA (no por nombre): las sobrecargas heredadas con el mismo nombre quedan sin privilegios.
    if replace(f.sig::text, 'public.', '') = any (array['crm_role()', 'crm_is_staff()', 'crm_is_member(uuid,uuid)', 'crm_has_role(uuid,uuid,text[])', 'crm_is_manager()', 'crm_is_manager(uuid,uuid)', 'crm_opp_access(uuid)', 'crm_opp_can_write(uuid)', 'crm_conv_access(uuid)', 'crm_shares_org(uuid)', 'crm_project_org(uuid)', 'crm_schema_version()', 'crm_my_context()', 'crm_list_assignable(uuid,text)', 'crm_filter_ids(jsonb,uuid[])', 'crm_search_opportunities(jsonb,integer,integer)', 'crm_list_available(jsonb,integer,integer)', 'crm_assign_opportunities(jsonb,uuid[],integer,uuid,text,text,boolean,text)', 'crm_claim_opportunity(uuid,text)', 'crm_reassign_opportunity(uuid,text,uuid,text)', 'crm_set_stage(uuid,uuid,text)', 'crm_register_touch(uuid,timestamp with time zone,boolean,text,text,text,uuid,text,date,text)', 'crm_set_next_action(uuid,text,date)', 'crm_set_temperature(uuid,text,text)', 'crm_alert_create(uuid,text,date)', 'crm_alert_resolve(uuid)', 'crm_set_products(uuid,uuid[])', 'crm_save_valuation(uuid,text,numeric,text,boolean,text)', 'crm_save_contract(uuid,uuid,text,numeric,text,boolean,date,text)', 'crm_register_payment(uuid,uuid,numeric,text,date,text,text,text,text)', 'crm_cancel_payment(uuid,text)', 'crm_confirm_payment(uuid)', 'crm_save_stand(uuid,uuid,text,integer,text[],text)', 'crm_create_client(uuid,text,text,text,text,text,uuid,uuid,text,text,boolean)', 'crm_save_appointment(uuid,uuid,text,timestamp without time zone,text,timestamp without time zone,text,text,text,text,uuid,text,text)', 'crm_save_ticket(uuid,uuid,text,text,text,uuid,text)', 'crm_conversation_action(uuid,text,uuid,uuid)', 'crm_queue_message(uuid,text)', 'crm_review_draft(uuid,text,text)', 'crm_report_summary(uuid,date,date)', 'crm_list_team(uuid)', 'crm_save_membership(uuid,uuid,uuid,text,text[],boolean)', 'crm_save_alias(uuid,text,uuid,boolean)', 'crm_import_stage(uuid,text,text,text,jsonb,uuid)', 'crm_import_validate(uuid)', 'crm_import_preview(uuid,integer,integer,text)', 'crm_import_issues(uuid)', 'crm_import_cancel(uuid)', 'crm_import_retry(uuid)', 'crm_import_commit(uuid,integer)', 'crm_reprocess_pabbly_leads(integer)']) then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    if replace(f.sig::text, 'public.', '') = any (array['crm_agent_find(uuid,text,text,text)', 'crm_agent_register_touch(uuid,text,text,text,uuid,jsonb)', 'crm_agent_ingest_lead(uuid,text,jsonb)', 'crm_agent_ingest_message(uuid,text,jsonb)', 'crm_agent_acquire(uuid,text,integer)', 'crm_agent_release(uuid,text)', 'crm_agent_draft_reply(uuid,text,text)']) then
      execute format('grant execute on function %s to service_role', f.sig);
    end if;
  end loop;
end $$;
-- Objetos futuros: sin privilegios implícitos para anon/authenticated (el rol que ejecuta esta migración)
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 24. Storage (adjuntos privados) y Realtime
-- ---------------------------------------------------------------------------
do $$
begin
  if to_regclass('storage.objects') is not null then
    begin
      execute 'drop policy if exists crm_chat_attachments_select on storage.objects';
      execute $p$create policy crm_chat_attachments_select on storage.objects for select to authenticated
        using (bucket_id = 'chat-attachments' and exists (select 1 from public.message_attachments a join public.messages m on m.id = a.message_id
                where a.bucket = 'chat-attachments' and a.storage_path = storage.objects.name))$p$;
    exception when others then
      raise notice 'No se pudo crear la política de Storage (crear a mano como propietario): %', sqlerrm;
    end;
  end if;
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages') then
      alter publication supabase_realtime add table public.messages;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'conversations') then
      alter publication supabase_realtime add table public.conversations;
    end if;
  end if;
end $$;

notify pgrst, 'reload schema';
commit;

-- ============================================================================
-- REVERSIÓN: ver docs/supabase/007-reversion-005.sql (solo objetos NUEVOS; requiere autorización separada).
-- ============================================================================
