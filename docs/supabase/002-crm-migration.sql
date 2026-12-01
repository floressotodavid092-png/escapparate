-- ============================================================================
-- ESCAPPARATE CRM · 002-crm-migration.sql
-- Proyecto: escapparate (desetcjpcqpgmdenqmxh)
-- Esquema base confirmado: public.empleados(id uuid) y public.leads(id uuid).
-- ADITIVA Y NO DESTRUCTIVA: no hace DROP/TRUNCATE/DELETE, no modifica ni elimina
-- columnas, restricciones, trigger o funciones existentes, y NO cambia las
-- políticas actuales de leads/empleados (eso está en 003-security-leads-rls.sql).
-- Todo corre en UNA transacción: si algo falla, no se aplica nada.
-- ANTES DE EJECUTAR: respaldo verificado (ver README-EJECUCION.md).
-- Reversión: ver README-EJECUCION.md (sección Reversión).
-- ============================================================================
begin;

do $$
begin
  if to_regclass('public.leads') is null or to_regclass('public.empleados') is null then
    raise exception 'Faltan public.leads o public.empleados: proyecto equivocado, abortando.';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 1. leads: columnas nuevas, todas NULLables (Pabbly no se ve afectado)
--    `source` queda intacto (CHECK new|referred).
-- ---------------------------------------------------------------------------
alter table public.leads add column if not exists phone varchar(40);
alter table public.leads add column if not exists last_interaction_at timestamptz;
create index if not exists idx_leads_phone on public.leads (phone);
create index if not exists idx_leads_last_interaction on public.leads (last_interaction_at desc);
create index if not exists idx_leads_classification on public.leads (classification);

-- ---------------------------------------------------------------------------
-- 2. Roles comerciales y directorio. Los roles NO son editables por usuarios.
--    Sin fila en user_roles, un empleado existente se trata como 'vendedor'.
-- ---------------------------------------------------------------------------
create table if not exists public.user_roles (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  role       text not null check (role in ('admin', 'supervisor', 'vendedor')),
  is_active  boolean not null default true,
  created_at timestamptz not null default now()
);

-- Identidades verificadas de vendedores en canales (para el futuro agente).
create table if not exists public.seller_identities (
  id          uuid primary key default gen_random_uuid(),
  empleado_id uuid not null references public.empleados (id) on delete restrict,
  provider    text not null,           -- p. ej. 'whatsapp'
  external_id text not null,           -- p. ej. número en dígitos, sin '+'
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  unique (provider, external_id)
);

create or replace function public.crm_user_role(p_uid uuid)
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when p_uid is null then null
    when exists (select 1 from public.user_roles ur where ur.user_id = p_uid)
      then (select ur.role from public.user_roles ur where ur.user_id = p_uid and ur.is_active)
    when exists (select 1 from public.empleados e where e.id = p_uid) then 'vendedor'
    else null end;
$$;

create or replace function public.crm_role()
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select public.crm_user_role(auth.uid());
$$;

create or replace function public.crm_is_staff()
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select public.crm_user_role(auth.uid()) is not null;
$$;

create or replace function public.crm_is_manager()
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(public.crm_user_role(auth.uid()) in ('admin', 'supervisor'), false);
$$;

create or replace function public.crm_can_access_lead_as(p_uid uuid, p_lead uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select p_uid is not null
     and public.crm_user_role(p_uid) is not null
     and exists (select 1 from public.leads l
                 where l.id = p_lead
                   and (l.empleado_id = p_uid or public.crm_user_role(p_uid) in ('admin', 'supervisor')));
$$;

create or replace function public.crm_can_access_lead(p_lead uuid)
returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select public.crm_can_access_lead_as(auth.uid(), p_lead);
$$;

-- Directorio de vendedores: SOLO id y nombre de vendedores activos.
create or replace function public.crm_list_sellers()
returns table (id uuid, nombre text)
language sql stable security definer set search_path = public, pg_temp as $$
  select e.id, e.nombre::text
  from public.empleados e
  left join public.user_roles r on r.user_id = e.id
  where public.crm_user_role(auth.uid()) is not null
    and coalesce(r.role, 'vendedor') = 'vendedor'
    and coalesce(r.is_active, true)
  order by e.nombre;
$$;

create or replace function public.crm_touch_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

-- ---------------------------------------------------------------------------
-- 3. Catálogos: clasificaciones, campañas, productos, canales
-- ---------------------------------------------------------------------------
create table if not exists public.lead_classifications (
  id         uuid primary key default gen_random_uuid(),
  name       varchar(50) not null unique,
  sort_order integer not null default 0,
  is_active  boolean not null default true,
  created_at timestamptz not null default now()
);
-- Valores confirmados: los que usa hoy el CRM y la tabla leads.
insert into public.lead_classifications (name, sort_order) values
  ('Buzón de voz', 1), ('Propuesta enviada', 2), ('Ocupado', 3), ('Fuera de servicio', 4)
on conflict (name) do nothing;

create table if not exists public.campaigns (
  id         uuid primary key default gen_random_uuid(),
  name       varchar(180) not null unique,
  is_active  boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.products (
  id         uuid primary key default gen_random_uuid(),
  name       varchar(180) not null unique,
  kind       text check (kind in ('producto', 'servicio')),
  is_active  boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.lead_campaigns (
  lead_id     uuid not null references public.leads (id) on delete restrict,
  campaign_id uuid not null references public.campaigns (id) on delete restrict,
  created_at  timestamptz not null default now(),
  primary key (lead_id, campaign_id)
);
create table if not exists public.lead_products (
  lead_id    uuid not null references public.leads (id) on delete restrict,
  product_id uuid not null references public.products (id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (lead_id, product_id)
);

create table if not exists public.channels (
  id   uuid primary key default gen_random_uuid(),
  code text not null unique check (code in ('whatsapp', 'messenger', 'instagram', 'email')),
  name text not null
);
insert into public.channels (code, name) values
  ('whatsapp', 'WhatsApp'), ('messenger', 'Messenger'), ('instagram', 'Instagram'), ('email', 'Correo electrónico')
on conflict (code) do nothing;

-- Cuenta corporativa concreta (un número de WhatsApp, una página, un buzón...).
-- NUNCA guardar tokens ni secretos aquí.
create table if not exists public.channel_accounts (
  id                  uuid primary key default gen_random_uuid(),
  channel_id          uuid not null references public.channels (id) on delete restrict,
  display_name        text not null,
  external_account_id text,
  phone_number        text,
  email_address       text,
  is_active           boolean not null default true,
  created_at          timestamptz not null default now(),
  unique (channel_id, external_account_id)
);

-- Identidades externas del cliente (teléfono, PSID, IGSID, correo...).
create table if not exists public.lead_external_identities (
  id          uuid primary key default gen_random_uuid(),
  lead_id     uuid not null references public.leads (id) on delete restrict,
  provider    text not null,
  external_id text not null,
  created_at  timestamptz not null default now(),
  unique (provider, external_id)
);
create index if not exists idx_lead_ext_identities_lead on public.lead_external_identities (lead_id);

-- ---------------------------------------------------------------------------
-- 4. Citas y tickets
-- ---------------------------------------------------------------------------
create table if not exists public.appointments (
  id              uuid primary key default gen_random_uuid(),
  lead_id         uuid not null references public.leads (id) on delete restrict,
  empleado_id     uuid not null references public.empleados (id) on delete restrict,
  title           text not null,
  starts_at       timestamptz not null,
  ends_at         timestamptz,
  timezone        text not null,
  modality        text check (modality in ('presencial', 'virtual', 'telefonica')),
  location        text,
  meeting_url     text,
  status          text not null default 'scheduled'
                  check (status in ('scheduled', 'confirmed', 'completed', 'cancelled')),
  notes           text,
  product_id      uuid references public.products (id),
  campaign_id     uuid references public.campaigns (id),
  idempotency_key text,
  created_by      uuid references public.empleados (id),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  check (ends_at is null or ends_at > starts_at)
);
create unique index if not exists uq_appointments_idem on public.appointments (idempotency_key) where idempotency_key is not null;
create index if not exists idx_appointments_lead on public.appointments (lead_id);
create index if not exists idx_appointments_emp_start on public.appointments (empleado_id, starts_at);
create index if not exists idx_appointments_start on public.appointments (starts_at);

create table if not exists public.tickets (
  id              uuid primary key default gen_random_uuid(),
  lead_id         uuid not null references public.leads (id) on delete restrict,
  empleado_id     uuid not null references public.empleados (id) on delete restrict,
  subject         text not null,
  description     text,
  status          text not null default 'open' check (status in ('open', 'in_progress', 'closed')),
  idempotency_key text,
  created_by      uuid references public.empleados (id),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  closed_at       timestamptz
);
create unique index if not exists uq_tickets_idem on public.tickets (idempotency_key) where idempotency_key is not null;
create index if not exists idx_tickets_lead on public.tickets (lead_id);
create index if not exists idx_tickets_emp_status on public.tickets (empleado_id, status);

do $$
begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_appointments_updated_at' and tgrelid = 'public.appointments'::regclass) then
    create trigger trg_appointments_updated_at before update on public.appointments
      for each row execute function public.crm_touch_updated_at();
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'trg_tickets_updated_at' and tgrelid = 'public.tickets'::regclass) then
    create trigger trg_tickets_updated_at before update on public.tickets
      for each row execute function public.crm_touch_updated_at();
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 5. Bitácora histórica (append-only)
-- ---------------------------------------------------------------------------
create table if not exists public.interactions (
  id                    uuid primary key default gen_random_uuid(),
  lead_id               uuid not null references public.leads (id) on delete restrict,
  empleado_id           uuid not null references public.empleados (id) on delete restrict, -- responsable al momento del evento
  actor_id              uuid references public.empleados (id) on delete restrict,          -- quién lo registró
  interaction_type      text not null check (interaction_type in
    ('call', 'meeting', 'message', 'note', 'classification_change', 'assignment_change',
     'appointment', 'followup', 'ticket', 'commercial_event')),
  occurred_at           timestamptz not null,
  recorded_at           timestamptz not null default now(),
  previous_classification varchar(50),
  new_classification    varchar(50),
  previous_empleado_id  uuid references public.empleados (id),
  new_empleado_id       uuid references public.empleados (id),
  notes                 text,
  reason                text,
  campaign_id           uuid references public.campaigns (id),
  product_id            uuid references public.products (id),
  appointment_id        uuid references public.appointments (id),
  ticket_id             uuid references public.tickets (id),
  origin                text not null check (origin in ('manual', 'ai_agent', 'external_integration')),
  external_reference    text,
  idempotency_key       text,
  correction_of         uuid references public.interactions (id)
);
create unique index if not exists uq_interactions_idem on public.interactions (idempotency_key) where idempotency_key is not null;
create index if not exists idx_interactions_lead_time on public.interactions (lead_id, occurred_at desc);
create index if not exists idx_interactions_appt on public.interactions (appointment_id) where appointment_id is not null;

create or replace function public.crm_interactions_immutable()
returns trigger language plpgsql as $$
begin raise exception 'interactions_are_append_only' using errcode = '42501'; end $$;

do $$
begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_interactions_immutable' and tgrelid = 'public.interactions'::regclass) then
    create trigger trg_interactions_immutable before update or delete on public.interactions
      for each row execute function public.crm_interactions_immutable();
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 6. Conversaciones, mensajes, adjuntos, eventos externos
-- ---------------------------------------------------------------------------
create table if not exists public.conversations (
  id                       uuid primary key default gen_random_uuid(),
  channel_account_id       uuid not null references public.channel_accounts (id) on delete restrict,
  lead_id                  uuid references public.leads (id) on delete restrict,
  external_conversation_id text not null,
  contact_label            text,
  last_message_at          timestamptz,
  last_message_preview     text,
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now(),
  unique (channel_account_id, external_conversation_id)
);
create index if not exists idx_conversations_lead on public.conversations (lead_id);
create index if not exists idx_conversations_last on public.conversations (last_message_at desc);

create table if not exists public.messages (
  id                  uuid primary key default gen_random_uuid(),
  conversation_id     uuid not null references public.conversations (id) on delete restrict,
  external_message_id text not null,
  direction           text not null check (direction in ('inbound', 'outbound')),
  message_type        text not null default 'text',
  body                text,
  sent_at             timestamptz not null default now(),
  created_at          timestamptz not null default now(),
  unique (conversation_id, external_message_id)
);
create index if not exists idx_messages_conv_time on public.messages (conversation_id, sent_at);

-- Archivos en Storage PRIVADO; solo se guarda la referencia. Acceso por URL firmada.
create table if not exists public.message_attachments (
  id           uuid primary key default gen_random_uuid(),
  message_id   uuid not null references public.messages (id) on delete restrict,
  bucket       text not null default 'chat-attachments',
  storage_path text not null,
  file_name    text,
  mime_type    text,
  size_bytes   bigint,
  created_at   timestamptz not null default now()
);
create index if not exists idx_attachments_message on public.message_attachments (message_id);

create table if not exists public.external_events (
  id              uuid primary key default gen_random_uuid(),
  provider        text not null,
  event_type      text not null,
  idempotency_key text not null,
  payload         jsonb not null default '{}'::jsonb,
  status          text not null default 'received' check (status in ('received', 'processed', 'failed')),
  result          jsonb,
  error           text,
  received_at     timestamptz not null default now(),
  processed_at    timestamptz,
  unique (provider, idempotency_key)
);

do $$
begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_conversations_updated_at' and tgrelid = 'public.conversations'::regclass) then
    create trigger trg_conversations_updated_at before update on public.conversations
      for each row execute function public.crm_touch_updated_at();
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 7. Última interacción real (interacciones comerciales y mensajes reales)
-- ---------------------------------------------------------------------------
create or replace function public.crm_bump_from_interaction()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.interaction_type <> 'assignment_change' then
    update public.leads set last_interaction_at = new.occurred_at
    where id = new.lead_id and (last_interaction_at is null or last_interaction_at < new.occurred_at);
  end if;
  return null;
end $$;

create or replace function public.crm_bump_from_message()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare v_lead uuid;
begin
  select c.lead_id into v_lead from public.conversations c where c.id = new.conversation_id;
  if v_lead is not null then
    update public.leads set last_interaction_at = new.sent_at
    where id = v_lead and (last_interaction_at is null or last_interaction_at < new.sent_at);
  end if;
  return null;
end $$;

do $$
begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_interactions_bump' and tgrelid = 'public.interactions'::regclass) then
    create trigger trg_interactions_bump after insert on public.interactions
      for each row execute function public.crm_bump_from_interaction();
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'trg_messages_bump' and tgrelid = 'public.messages'::regclass) then
    create trigger trg_messages_bump after insert on public.messages
      for each row execute function public.crm_bump_from_message();
  end if;
end $$;

-- Todo cambio de clasificación hecho por UPDATE directo (UI antigua, Pabbly, SQL)
-- queda en la bitácora. Las RPC lo evitan con la bandera crm.skip_log para no duplicar.
create or replace function public.crm_log_classification_change()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if coalesce(current_setting('crm.skip_log', true), 'off') = 'on' then return null; end if;
  insert into public.interactions
    (lead_id, empleado_id, actor_id, interaction_type, occurred_at,
     previous_classification, new_classification, notes, origin)
  values
    (new.id, new.empleado_id, (select e.id from public.empleados e where e.id = auth.uid()),
     'classification_change', now(), old.classification, new.classification,
     'Cambio directo de clasificación (sin motivo registrado)',
     case when auth.uid() is null then 'external_integration' else 'manual' end);
  return null;
end $$;

do $$
begin
  if not exists (select 1 from pg_trigger where tgname = 'trg_leads_classification_log' and tgrelid = 'public.leads'::regclass) then
    create trigger trg_leads_classification_log after update of classification on public.leads
      for each row when (old.classification is distinct from new.classification)
      execute function public.crm_log_classification_change();
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 8. Núcleo transaccional (interno; sin EXECUTE para ningún rol de aplicación)
-- ---------------------------------------------------------------------------
create or replace function public.crm_apply_interaction(
  p_actor uuid, p_lead_id uuid, p_type text, p_occurred_at timestamptz, p_notes text,
  p_new_classification text, p_reason text, p_product_id uuid, p_campaign_id uuid,
  p_appointment_id uuid, p_ticket_id uuid, p_new_owner uuid, p_origin text,
  p_external_reference text, p_idempotency_key text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_lead public.leads%rowtype;
  v_id uuid; v_occ timestamptz; v_class text;
  v_prev_class text; v_new_class text;
  v_prev_owner uuid; v_new_owner uuid;
begin
  select * into v_lead from public.leads where id = p_lead_id for update;
  if not found then raise exception 'lead_not_found' using errcode = 'P0002'; end if;

  if p_idempotency_key is not null then
    select i.id into v_id from public.interactions i where i.idempotency_key = p_idempotency_key;
    if found then return v_id; end if;
  end if;

  v_occ := coalesce(p_occurred_at, now());
  if v_occ > now() + interval '5 minutes' then
    raise exception 'occurred_at_in_future' using errcode = '22023';
  end if;

  v_class := nullif(btrim(p_new_classification), '');
  if v_class is not null and v_class is distinct from v_lead.classification then
    if not exists (select 1 from public.lead_classifications c where c.name = v_class and c.is_active) then
      raise exception 'invalid_classification' using errcode = '22023';
    end if;
    v_prev_class := v_lead.classification;
    v_new_class := v_class;
    perform set_config('crm.skip_log', 'on', true);
    update public.leads set classification = v_new_class where id = p_lead_id;
    perform set_config('crm.skip_log', 'off', true);
  end if;
  if p_type = 'classification_change' and v_new_class is null then
    raise exception 'no_classification_change' using errcode = '22023';
  end if;

  if p_new_owner is not null and p_new_owner is distinct from v_lead.empleado_id then
    if coalesce(public.crm_user_role(p_new_owner), '') not in ('vendedor', 'supervisor') then
      raise exception 'invalid_responsible' using errcode = '22023';
    end if;
    v_prev_owner := v_lead.empleado_id;
    v_new_owner := p_new_owner;
    update public.leads set empleado_id = v_new_owner where id = p_lead_id;
  end if;
  if p_type = 'assignment_change' and v_new_owner is null then
    raise exception 'no_owner_change' using errcode = '22023';
  end if;

  -- compatibilidad con el campo histórico last_contact (fecha)
  if p_type in ('call', 'meeting', 'message', 'followup') then
    update public.leads set last_contact = (v_occ at time zone 'UTC')::date
    where id = p_lead_id and (last_contact is null or last_contact < (v_occ at time zone 'UTC')::date);
  end if;

  if p_product_id is not null then
    insert into public.lead_products (lead_id, product_id) values (p_lead_id, p_product_id) on conflict do nothing;
  end if;
  if p_campaign_id is not null then
    insert into public.lead_campaigns (lead_id, campaign_id) values (p_lead_id, p_campaign_id) on conflict do nothing;
  end if;

  insert into public.interactions
    (lead_id, empleado_id, actor_id, interaction_type, occurred_at,
     previous_classification, new_classification, previous_empleado_id, new_empleado_id,
     notes, reason, campaign_id, product_id, appointment_id, ticket_id,
     origin, external_reference, idempotency_key)
  values
    (p_lead_id, coalesce(v_new_owner, v_lead.empleado_id), p_actor, p_type, v_occ,
     v_prev_class, v_new_class, v_prev_owner, v_new_owner,
     nullif(btrim(p_notes), ''), nullif(btrim(p_reason), ''), p_campaign_id, p_product_id,
     p_appointment_id, p_ticket_id, p_origin, p_external_reference, p_idempotency_key)
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.crm_create_appointment_as(
  p_actor uuid, p_lead_id uuid, p_title text, p_starts_local timestamp, p_timezone text,
  p_ends_local timestamp, p_modality text, p_location text, p_meeting_url text, p_notes text,
  p_empleado_id uuid, p_product_id uuid, p_campaign_id uuid, p_idempotency_key text, p_origin text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid; v_start timestamptz; v_end timestamptz; v_resp uuid;
begin
  if not public.crm_can_access_lead_as(p_actor, p_lead_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_idempotency_key is not null then
    select a.id into v_id from public.appointments a where a.idempotency_key = p_idempotency_key;
    if found then return v_id; end if;
  end if;
  if coalesce(btrim(p_title), '') = '' then raise exception 'title_required' using errcode = '22023'; end if;
  if p_starts_local is null then raise exception 'starts_required' using errcode = '22023'; end if;
  if coalesce(p_timezone, '') = '' or not exists (select 1 from pg_timezone_names n where n.name = p_timezone) then
    raise exception 'invalid_timezone' using errcode = '22023';
  end if;
  v_start := p_starts_local at time zone p_timezone;
  v_end := case when p_ends_local is null then null else p_ends_local at time zone p_timezone end;
  if v_end is not null and v_end <= v_start then raise exception 'invalid_range' using errcode = '22023'; end if;
  v_resp := coalesce(p_empleado_id, p_actor);
  if public.crm_user_role(v_resp) is null then raise exception 'invalid_responsible' using errcode = '22023'; end if;

  insert into public.appointments
    (lead_id, empleado_id, title, starts_at, ends_at, timezone, modality, location, meeting_url,
     notes, product_id, campaign_id, idempotency_key, created_by)
  values
    (p_lead_id, v_resp, btrim(p_title), v_start, v_end, p_timezone, p_modality,
     nullif(btrim(p_location), ''), nullif(btrim(p_meeting_url), ''), nullif(btrim(p_notes), ''),
     p_product_id, p_campaign_id, p_idempotency_key, p_actor)
  returning id into v_id;

  perform public.crm_apply_interaction(
    p_actor, p_lead_id, 'appointment', now(),
    'Cita programada: ' || btrim(p_title) || ' (' || to_char(v_start at time zone p_timezone, 'YYYY-MM-DD HH24:MI') || ' ' || p_timezone || ')',
    null, null, p_product_id, p_campaign_id, v_id, null, null, p_origin, null,
    case when p_idempotency_key is null then null else p_idempotency_key || ':appt' end);
  return v_id;
end $$;

create or replace function public.crm_set_appointment_as(
  p_actor uuid, p_id uuid, p_action text, p_title text, p_starts_local timestamp,
  p_ends_local timestamp, p_timezone text, p_modality text, p_location text, p_meeting_url text,
  p_notes text, p_empleado_id uuid, p_reason text, p_origin text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.appointments%rowtype; v_tz text; v_start timestamptz; v_end timestamptz;
        v_status text; v_resp uuid; v_note text;
begin
  select * into a from public.appointments where id = p_id for update;
  if not found then raise exception 'appointment_not_found' using errcode = 'P0002'; end if;
  if not public.crm_can_access_lead_as(p_actor, a.lead_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if a.status in ('completed', 'cancelled') then raise exception 'appointment_closed' using errcode = '22023'; end if;
  if p_action not in ('edit', 'reschedule', 'confirm', 'complete', 'cancel') then
    raise exception 'invalid_action' using errcode = '22023';
  end if;
  if p_action = 'cancel' and coalesce(btrim(p_reason), '') = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  v_tz := coalesce(nullif(p_timezone, ''), a.timezone);
  if not exists (select 1 from pg_timezone_names n where n.name = v_tz) then
    raise exception 'invalid_timezone' using errcode = '22023';
  end if;
  v_start := a.starts_at; v_end := a.ends_at;
  if p_action = 'reschedule' and p_starts_local is null then
    raise exception 'starts_required' using errcode = '22023';
  end if;
  if p_starts_local is not null then
    v_start := p_starts_local at time zone v_tz;
    if p_ends_local is not null then v_end := p_ends_local at time zone v_tz;
    elsif a.ends_at is not null then v_end := v_start + (a.ends_at - a.starts_at);
    end if;
  elsif p_ends_local is not null then
    v_end := p_ends_local at time zone v_tz;
  end if;
  if v_end is not null and v_end <= v_start then raise exception 'invalid_range' using errcode = '22023'; end if;

  v_resp := coalesce(p_empleado_id, a.empleado_id);
  if public.crm_user_role(v_resp) is null then raise exception 'invalid_responsible' using errcode = '22023'; end if;

  v_status := case p_action when 'confirm' then 'confirmed' when 'complete' then 'completed'
                            when 'cancel' then 'cancelled' when 'reschedule' then 'scheduled' else a.status end;
  update public.appointments set
    title = coalesce(nullif(btrim(p_title), ''), title), starts_at = v_start, ends_at = v_end,
    timezone = v_tz, modality = coalesce(p_modality, modality),
    location = coalesce(nullif(btrim(p_location), ''), location),
    meeting_url = coalesce(nullif(btrim(p_meeting_url), ''), meeting_url),
    notes = coalesce(nullif(btrim(p_notes), ''), notes), empleado_id = v_resp, status = v_status
  where id = p_id;

  v_note := case p_action
    when 'reschedule' then 'Cita reprogramada: ' || a.title || ' de ' || to_char(a.starts_at at time zone a.timezone, 'YYYY-MM-DD HH24:MI')
                           || ' a ' || to_char(v_start at time zone v_tz, 'YYYY-MM-DD HH24:MI') || ' ' || v_tz
    when 'confirm' then 'Cita confirmada: ' || a.title
    when 'complete' then 'Cita completada: ' || a.title
    when 'cancel' then 'Cita cancelada: ' || a.title
    else 'Cita editada: ' || a.title end;
  perform public.crm_apply_interaction(p_actor, a.lead_id, 'appointment', now(), v_note, null, p_reason,
    a.product_id, a.campaign_id, p_id, null, null, p_origin, null, null);
  return p_id;
end $$;

create or replace function public.crm_create_ticket_as(
  p_actor uuid, p_lead_id uuid, p_subject text, p_description text, p_empleado_id uuid,
  p_idempotency_key text, p_origin text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid; v_resp uuid;
begin
  if not public.crm_can_access_lead_as(p_actor, p_lead_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_idempotency_key is not null then
    select t.id into v_id from public.tickets t where t.idempotency_key = p_idempotency_key;
    if found then return v_id; end if;
  end if;
  if coalesce(btrim(p_subject), '') = '' then raise exception 'subject_required' using errcode = '22023'; end if;
  v_resp := coalesce(p_empleado_id, p_actor);
  if public.crm_user_role(v_resp) is null then raise exception 'invalid_responsible' using errcode = '22023'; end if;
  insert into public.tickets (lead_id, empleado_id, subject, description, idempotency_key, created_by)
  values (p_lead_id, v_resp, btrim(p_subject), nullif(btrim(p_description), ''), p_idempotency_key, p_actor)
  returning id into v_id;
  perform public.crm_apply_interaction(p_actor, p_lead_id, 'ticket', now(), 'Ticket creado: ' || btrim(p_subject),
    null, null, null, null, null, v_id, null, p_origin, null,
    case when p_idempotency_key is null then null else p_idempotency_key || ':ticket' end);
  return v_id;
end $$;

create or replace function public.crm_update_ticket_as(
  p_actor uuid, p_id uuid, p_subject text, p_description text, p_status text,
  p_empleado_id uuid, p_reason text, p_origin text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare t public.tickets%rowtype; v_status text; v_resp uuid; v_note text;
begin
  select * into t from public.tickets where id = p_id for update;
  if not found then raise exception 'ticket_not_found' using errcode = 'P0002'; end if;
  if not public.crm_can_access_lead_as(p_actor, t.lead_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  v_status := coalesce(p_status, t.status);
  if v_status not in ('open', 'in_progress', 'closed') then raise exception 'invalid_status' using errcode = '22023'; end if;
  v_resp := coalesce(p_empleado_id, t.empleado_id);
  if public.crm_user_role(v_resp) is null then raise exception 'invalid_responsible' using errcode = '22023'; end if;
  update public.tickets set
    subject = coalesce(nullif(btrim(p_subject), ''), subject),
    description = coalesce(nullif(btrim(p_description), ''), description),
    status = v_status, empleado_id = v_resp,
    closed_at = case when v_status = 'closed' then coalesce(closed_at, now()) else null end
  where id = p_id;
  v_note := case when v_status is distinct from t.status then 'Ticket "' || t.subject || '": ' || t.status || ' → ' || v_status
                 else 'Ticket editado: ' || t.subject end;
  perform public.crm_apply_interaction(p_actor, t.lead_id, 'ticket', now(), v_note, null, p_reason,
    null, null, null, p_id, null, p_origin, null, null);
  return p_id;
end $$;

-- Idempotencia de eventos externos (interno)
create or replace function public.crm_event_begin(p_provider text, p_type text, p_key text, p_payload jsonb)
returns table (event_id uuid, early jsonb)
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_new uuid; v_ev public.external_events%rowtype;
begin
  if coalesce(btrim(p_key), '') = '' then raise exception 'idempotency_key_required' using errcode = '22023'; end if;
  insert into public.external_events (provider, event_type, idempotency_key, payload, status)
  values (p_provider, p_type, p_key, coalesce(p_payload, '{}'::jsonb), 'received')
  on conflict (provider, idempotency_key) do nothing returning id into v_new;
  if v_new is not null then return query select v_new, null::jsonb; return; end if;
  select * into v_ev from public.external_events x where x.provider = p_provider and x.idempotency_key = p_key;
  if v_ev.status = 'processed' then
    return query select v_ev.id, coalesce(v_ev.result, '{}'::jsonb) || jsonb_build_object('replayed', true); return;
  end if;
  if v_ev.status = 'received' then
    return query select v_ev.id, jsonb_build_object('status', 'in_progress'); return;
  end if;
  update public.external_events set status = 'received', error = null where id = v_ev.id;
  return query select v_ev.id, null::jsonb;
end $$;

create or replace function public.crm_event_finish(p_id uuid, p_status text, p_result jsonb, p_error text)
returns void language sql security definer set search_path = public, pg_temp as $$
  update public.external_events set status = p_status, result = p_result, error = p_error, processed_at = now()
  where id = p_id;
$$;

-- ---------------------------------------------------------------------------
-- 9. RPC para la aplicación (usuario autenticado; la identidad sale de auth.uid())
-- ---------------------------------------------------------------------------
create or replace function public.crm_register_interaction(
  p_lead_id uuid, p_type text, p_occurred_at timestamptz default null, p_notes text default null,
  p_new_classification text default null, p_reason text default null, p_product_id uuid default null,
  p_campaign_id uuid default null, p_idempotency_key text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.crm_can_access_lead(p_lead_id) then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_type not in ('call', 'meeting', 'message', 'note', 'followup', 'commercial_event', 'classification_change') then
    raise exception 'invalid_interaction_type' using errcode = '22023';
  end if;
  if nullif(btrim(p_new_classification), '') is not null and coalesce(btrim(p_reason), '') = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  return public.crm_apply_interaction(auth.uid(), p_lead_id, p_type, p_occurred_at, p_notes,
    p_new_classification, p_reason, p_product_id, p_campaign_id, null, null, null, 'manual', null, p_idempotency_key);
end $$;

create or replace function public.crm_assign_lead(
  p_lead_id uuid, p_new_empleado_id uuid, p_reason text default null, p_idempotency_key text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid := auth.uid(); v_owner uuid;
begin
  if public.crm_user_role(v_uid) is null then raise exception 'forbidden' using errcode = '42501'; end if;
  select l.empleado_id into v_owner from public.leads l where l.id = p_lead_id;
  if not found then raise exception 'lead_not_found' using errcode = 'P0002'; end if;
  if not (v_owner = v_uid or public.crm_user_role(v_uid) in ('admin', 'supervisor')) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return public.crm_apply_interaction(v_uid, p_lead_id, 'assignment_change', now(), null, null, p_reason,
    null, null, null, null, p_new_empleado_id, 'manual', null, p_idempotency_key);
end $$;

create or replace function public.crm_create_appointment(
  p_lead_id uuid, p_title text, p_starts_local timestamp, p_timezone text,
  p_ends_local timestamp default null, p_modality text default null, p_location text default null,
  p_meeting_url text default null, p_notes text default null, p_empleado_id uuid default null,
  p_product_id uuid default null, p_campaign_id uuid default null, p_idempotency_key text default null)
returns uuid language sql security definer set search_path = public, pg_temp as $$
  select public.crm_create_appointment_as(auth.uid(), p_lead_id, p_title, p_starts_local, p_timezone,
    p_ends_local, p_modality, p_location, p_meeting_url, p_notes, p_empleado_id, p_product_id,
    p_campaign_id, p_idempotency_key, 'manual');
$$;

create or replace function public.crm_set_appointment(
  p_id uuid, p_action text, p_title text default null, p_starts_local timestamp default null,
  p_ends_local timestamp default null, p_timezone text default null, p_modality text default null,
  p_location text default null, p_meeting_url text default null, p_notes text default null,
  p_empleado_id uuid default null, p_reason text default null)
returns uuid language sql security definer set search_path = public, pg_temp as $$
  select public.crm_set_appointment_as(auth.uid(), p_id, p_action, p_title, p_starts_local, p_ends_local,
    p_timezone, p_modality, p_location, p_meeting_url, p_notes, p_empleado_id, p_reason, 'manual');
$$;

create or replace function public.crm_create_ticket(
  p_lead_id uuid, p_subject text, p_description text default null, p_empleado_id uuid default null,
  p_idempotency_key text default null)
returns uuid language sql security definer set search_path = public, pg_temp as $$
  select public.crm_create_ticket_as(auth.uid(), p_lead_id, p_subject, p_description, p_empleado_id,
    p_idempotency_key, 'manual');
$$;

create or replace function public.crm_update_ticket(
  p_id uuid, p_subject text default null, p_description text default null, p_status text default null,
  p_empleado_id uuid default null, p_reason text default null)
returns uuid language sql security definer set search_path = public, pg_temp as $$
  select public.crm_update_ticket_as(auth.uid(), p_id, p_subject, p_description, p_status,
    p_empleado_id, p_reason, 'manual');
$$;

-- ---------------------------------------------------------------------------
-- 10. RPC para integraciones/agente (SOLO service_role, desde backend/n8n)
--     La identidad del vendedor se resuelve en seller_identities (no en el texto).
-- ---------------------------------------------------------------------------
create or replace function public.crm_agent_resolve(p_provider text, p_external_id text)
returns uuid language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v uuid;
begin
  select si.empleado_id into v from public.seller_identities si
  where si.provider = lower(btrim(p_provider)) and si.external_id = btrim(p_external_id) and si.is_active;
  if v is null or public.crm_user_role(v) is null then
    raise exception 'unknown_seller' using errcode = '28000';
  end if;
  return v;
end $$;

create or replace function public.crm_agent_find_leads(
  p_seller_provider text, p_seller_external_id text, p_name text default null,
  p_phone text default null, p_email text default null, p_campaign text default null)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_actor uuid; v_mgr boolean; v_digits text; v_rows jsonb; v_n int;
begin
  v_actor := public.crm_agent_resolve(p_seller_provider, p_seller_external_id);
  v_mgr := public.crm_user_role(v_actor) in ('admin', 'supervisor');
  v_digits := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');
  if coalesce(btrim(p_name), '') = '' and v_digits = '' and coalesce(btrim(p_email), '') = '' and coalesce(btrim(p_campaign), '') = '' then
    raise exception 'search_criteria_required' using errcode = '22023';
  end if;
  if v_digits <> '' and length(v_digits) < 7 then raise exception 'phone_too_short' using errcode = '22023'; end if;

  select coalesce(jsonb_agg(to_jsonb(m)), '[]'::jsonb), count(*) into v_rows, v_n from (
    select l.id, l.name, l.company, l.classification,
           right(regexp_replace(coalesce(l.phone, ''), '\D', '', 'g'), 4) as phone_last4
    from public.leads l
    where (v_mgr or l.empleado_id = v_actor)
      and (coalesce(btrim(p_name), '') = '' or position(lower(btrim(p_name)) in lower(l.name)) > 0)
      and (v_digits = '' or right(regexp_replace(coalesce(l.phone, ''), '\D', '', 'g'), 10) = right(v_digits, 10))
      and (coalesce(btrim(p_email), '') = '' or lower(l.email) = lower(btrim(p_email)))
      and (coalesce(btrim(p_campaign), '') = '' or exists (
            select 1 from public.lead_campaigns lc join public.campaigns c on c.id = lc.campaign_id
            where lc.lead_id = l.id and position(lower(btrim(p_campaign)) in lower(c.name)) > 0))
    order by l.name limit 11) m;

  return jsonb_build_object(
    'status', case when v_n = 0 then 'not_found' when v_n = 1 then 'unique' else 'ambiguous' end,
    'truncated', v_n > 10,
    'candidates', case when v_n > 10 then (v_rows - 10) else v_rows end);
end $$;

create or replace function public.crm_agent_register(
  p_seller_provider text, p_seller_external_id text, p_idempotency_key text,
  p_lead_id uuid, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_event uuid; v_early jsonb; v_actor uuid; v_type text; v_occ timestamptz;
  v_class text; v_prev text; v_prod uuid; v_camp uuid; v_int uuid; v_appt uuid; v_tick uuid;
  v_ap jsonb; v_tk jsonb; v_notes text; v_has_core boolean; v_result jsonb;
begin
  if coalesce(btrim(p_idempotency_key), '') = '' then
    return jsonb_build_object('status', 'error', 'code', 'idempotency_key_required');
  end if;
  select b.event_id, b.early into v_event, v_early from public.crm_event_begin('agent', 'register', p_idempotency_key,
    coalesce(p_payload, '{}'::jsonb) || jsonb_build_object('lead_id', p_lead_id, 'seller_provider', p_seller_provider)) b;
  if v_early is not null then return v_early; end if;

  begin
    v_actor := public.crm_agent_resolve(p_seller_provider, p_seller_external_id);
    if p_lead_id is null or not public.crm_can_access_lead_as(v_actor, p_lead_id) then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    p_payload := coalesce(p_payload, '{}'::jsonb);
    v_type := coalesce(nullif(p_payload ->> 'interaction_type', ''), 'note');
    if v_type not in ('call', 'meeting', 'message', 'note', 'followup', 'commercial_event', 'classification_change') then
      raise exception 'invalid_interaction_type' using errcode = '22023';
    end if;
    v_occ := coalesce(nullif(p_payload ->> 'occurred_at', '')::timestamptz, now());
    v_notes := nullif(btrim(p_payload ->> 'notes'), '');

    if nullif(p_payload ->> 'new_classification', '') is not null then
      select c.name into v_class from public.lead_classifications c
      where lower(c.name) = lower(btrim(p_payload ->> 'new_classification')) and c.is_active;
      if not found then raise exception 'invalid_classification' using errcode = '22023'; end if;
      if coalesce(btrim(p_payload ->> 'reason'), '') = '' then raise exception 'reason_required' using errcode = '22023'; end if;
    end if;
    v_prod := nullif(p_payload ->> 'product_id', '')::uuid;
    if v_prod is null and nullif(p_payload ->> 'product_name', '') is not null then
      select p.id into v_prod from public.products p where lower(p.name) = lower(btrim(p_payload ->> 'product_name')) and p.is_active;
      if not found then raise exception 'product_not_found' using errcode = 'P0002'; end if;
    end if;
    v_camp := nullif(p_payload ->> 'campaign_id', '')::uuid;
    if v_camp is null and nullif(p_payload ->> 'campaign_name', '') is not null then
      select c.id into v_camp from public.campaigns c where lower(c.name) = lower(btrim(p_payload ->> 'campaign_name')) and c.is_active;
      if not found then raise exception 'campaign_not_found' using errcode = 'P0002'; end if;
    end if;
    v_ap := p_payload -> 'appointment';
    v_tk := p_payload -> 'ticket';
    v_has_core := v_notes is not null or v_class is not null or v_prod is not null or v_camp is not null;
    if not v_has_core and v_ap is null and v_tk is null then raise exception 'empty_payload' using errcode = '22023'; end if;

    select l.classification into v_prev from public.leads l where l.id = p_lead_id;

    if v_has_core then
      v_int := public.crm_apply_interaction(v_actor, p_lead_id,
        case when v_class is not null and v_type <> 'classification_change' then v_type else v_type end,
        v_occ, v_notes, v_class, p_payload ->> 'reason', v_prod, v_camp, null, null, null,
        'ai_agent', p_payload ->> 'external_reference', p_idempotency_key || ':interaction');
    end if;

    if v_ap is not null then
      if coalesce(v_ap ->> 'action', 'create') = 'create' then
        v_appt := public.crm_create_appointment_as(v_actor, p_lead_id, v_ap ->> 'title',
          nullif(v_ap ->> 'starts_local', '')::timestamp, v_ap ->> 'timezone',
          nullif(v_ap ->> 'ends_local', '')::timestamp, v_ap ->> 'modality', v_ap ->> 'location',
          v_ap ->> 'meeting_url', v_ap ->> 'notes', null, v_prod, v_camp, p_idempotency_key || ':appointment', 'ai_agent');
      else
        v_appt := public.crm_set_appointment_as(v_actor, (v_ap ->> 'id')::uuid, v_ap ->> 'action',
          v_ap ->> 'title', nullif(v_ap ->> 'starts_local', '')::timestamp,
          nullif(v_ap ->> 'ends_local', '')::timestamp, v_ap ->> 'timezone', v_ap ->> 'modality',
          v_ap ->> 'location', v_ap ->> 'meeting_url', v_ap ->> 'notes', null, v_ap ->> 'reason', 'ai_agent');
      end if;
    end if;

    if v_tk is not null then
      v_tick := public.crm_create_ticket_as(v_actor, p_lead_id, v_tk ->> 'subject', v_tk ->> 'description',
        null, p_idempotency_key || ':ticket', 'ai_agent');
    end if;

    v_result := jsonb_build_object('status', 'applied', 'lead_id', p_lead_id, 'interaction_id', v_int,
      'appointment_id', v_appt, 'ticket_id', v_tick,
      'classification', jsonb_build_object('previous', v_prev, 'new', coalesce(v_class, v_prev)));
    perform public.crm_event_finish(v_event, 'processed', v_result, null);
    return v_result;
  exception when others then
    perform public.crm_event_finish(v_event, 'failed', null, sqlerrm);
    return jsonb_build_object('status', 'error', 'code', sqlstate, 'message', sqlerrm);
  end;
end $$;

create or replace function public.crm_agent_ingest_lead(
  p_provider text, p_idempotency_key text, p_owner_empleado_id uuid, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_event uuid; v_early jsonb; v_name text; v_email text; v_phone text; v_digits text; v_source text;
  v_ext text; v_lead uuid; v_dups jsonb; v_result jsonb;
begin
  if coalesce(btrim(p_idempotency_key), '') = '' or coalesce(btrim(p_provider), '') = '' then
    return jsonb_build_object('status', 'error', 'code', 'provider_and_idempotency_key_required');
  end if;
  select b.event_id, b.early into v_event, v_early
  from public.crm_event_begin(lower(btrim(p_provider)), 'lead', p_idempotency_key, p_payload) b;
  if v_early is not null then return v_early; end if;

  begin
    p_payload := coalesce(p_payload, '{}'::jsonb);
    if coalesce(public.crm_user_role(p_owner_empleado_id), '') not in ('vendedor', 'supervisor') then
      raise exception 'invalid_owner' using errcode = '22023';
    end if;
    v_name := nullif(btrim(p_payload ->> 'name'), '');
    if v_name is null then raise exception 'name_required' using errcode = '22023'; end if;
    v_email := nullif(lower(btrim(p_payload ->> 'email')), '');
    v_phone := nullif(btrim(p_payload ->> 'phone'), '');
    v_digits := regexp_replace(coalesce(v_phone, ''), '\D', '', 'g');
    v_source := coalesce(nullif(p_payload ->> 'source', ''), 'new');
    if v_source not in ('new', 'referred') then raise exception 'invalid_source' using errcode = '22023'; end if;
    v_ext := nullif(btrim(p_payload ->> 'external_id'), '');

    if v_ext is not null then
      select i.lead_id into v_lead from public.lead_external_identities i
      where i.provider = lower(btrim(p_provider)) and i.external_id = v_ext;
      if found then
        v_result := jsonb_build_object('status', 'existing', 'lead_id', v_lead);
        perform public.crm_event_finish(v_event, 'processed', v_result, null);
        return v_result;
      end if;
    end if;

    if not coalesce((p_payload ->> 'allow_duplicate')::boolean, false) then
      select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name)), '[]'::jsonb) into v_dups
      from public.leads l
      where (v_email is not null and lower(l.email) = v_email)
         or (length(v_digits) >= 7 and right(regexp_replace(coalesce(l.phone, ''), '\D', '', 'g'), 10) = right(v_digits, 10));
      if jsonb_array_length(v_dups) > 0 then
        v_result := jsonb_build_object('status', 'duplicate_candidates', 'candidates', v_dups);
        perform public.crm_event_finish(v_event, 'processed', v_result, null);
        return v_result;
      end if;
    end if;

    insert into public.leads (empleado_id, name, company, email, phone, source, notes)
    values (p_owner_empleado_id, left(v_name, 180), left(nullif(btrim(p_payload ->> 'company'), ''), 180),
            left(v_email, 254), left(v_phone, 40), v_source, nullif(btrim(p_payload ->> 'notes'), ''))
    returning id into v_lead;
    if v_ext is not null then
      insert into public.lead_external_identities (lead_id, provider, external_id)
      values (v_lead, lower(btrim(p_provider)), v_ext);
    end if;
    if length(v_digits) >= 7 then
      insert into public.lead_external_identities (lead_id, provider, external_id)
      values (v_lead, 'phone', v_digits) on conflict do nothing;
    end if;
    perform public.crm_apply_interaction(p_owner_empleado_id, v_lead, 'commercial_event', now(),
      'Lead recibido desde ' || lower(btrim(p_provider)), null, null, null, null, null, null, null,
      'external_integration', v_ext, p_idempotency_key || ':lead');

    v_result := jsonb_build_object('status', 'created', 'lead_id', v_lead);
    perform public.crm_event_finish(v_event, 'processed', v_result, null);
    return v_result;
  exception when others then
    perform public.crm_event_finish(v_event, 'failed', null, sqlerrm);
    return jsonb_build_object('status', 'error', 'code', sqlstate, 'message', sqlerrm);
  end;
end $$;

create or replace function public.crm_agent_ingest_message(
  p_provider text, p_idempotency_key text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_event uuid; v_early jsonb; v_acc uuid; v_code text; v_conv public.conversations%rowtype;
  v_lead uuid; v_owner uuid; v_new_conv boolean := false; v_msg uuid; v_sent timestamptz;
  v_body text; v_att jsonb; v_result jsonb; v_contact text; v_ext_conv text; v_ext_msg text; v_dir text;
begin
  if coalesce(btrim(p_idempotency_key), '') = '' or coalesce(btrim(p_provider), '') = '' then
    return jsonb_build_object('status', 'error', 'code', 'provider_and_idempotency_key_required');
  end if;
  select b.event_id, b.early into v_event, v_early
  from public.crm_event_begin(lower(btrim(p_provider)), 'message', p_idempotency_key, p_payload) b;
  if v_early is not null then return v_early; end if;

  begin
    p_payload := coalesce(p_payload, '{}'::jsonb);
    v_acc := (p_payload ->> 'channel_account_id')::uuid;
    select c.code into v_code from public.channel_accounts a join public.channels c on c.id = a.channel_id
    where a.id = v_acc and a.is_active;
    if v_code is null then raise exception 'channel_account_not_found' using errcode = 'P0002'; end if;
    v_ext_conv := nullif(btrim(p_payload ->> 'external_conversation_id'), '');
    v_ext_msg := nullif(btrim(p_payload ->> 'external_message_id'), '');
    if v_ext_conv is null then raise exception 'external_conversation_id_required' using errcode = '22023'; end if;
    if v_ext_msg is null then raise exception 'external_message_id_required' using errcode = '22023'; end if;
    v_dir := p_payload ->> 'direction';
    if v_dir not in ('inbound', 'outbound') then raise exception 'invalid_direction' using errcode = '22023'; end if;
    v_sent := coalesce(nullif(p_payload ->> 'sent_at', '')::timestamptz, now());
    v_body := p_payload ->> 'body';
    v_contact := nullif(btrim(p_payload ->> 'contact_external_id'), '');

    select * into v_conv from public.conversations
    where channel_account_id = v_acc and external_conversation_id = v_ext_conv;
    if not found then
      if v_contact is not null then
        select i.lead_id into v_lead from public.lead_external_identities i
        where i.provider in (v_code, 'phone') and i.external_id = regexp_replace(v_contact, '^\+', '')
        order by (i.provider = v_code) desc limit 1;
      end if;
      insert into public.conversations (channel_account_id, lead_id, external_conversation_id, contact_label)
      values (v_acc, v_lead, v_ext_conv, left(coalesce(p_payload ->> 'contact_label', v_contact), 120))
      returning * into v_conv;
      v_new_conv := true;
    end if;

    insert into public.messages (conversation_id, external_message_id, direction, message_type, body, sent_at)
    values (v_conv.id, v_ext_msg, v_dir, coalesce(nullif(p_payload ->> 'message_type', ''), 'text'), v_body, v_sent)
    on conflict (conversation_id, external_message_id) do nothing returning id into v_msg;

    if v_msg is not null then
      update public.conversations set
        last_message_at = greatest(coalesce(last_message_at, v_sent), v_sent),
        last_message_preview = case when last_message_at is null or v_sent >= last_message_at then left(coalesce(v_body, '[adjunto]'), 140) else last_message_preview end
      where id = v_conv.id;
      for v_att in select * from jsonb_array_elements(coalesce(p_payload -> 'attachments', '[]'::jsonb)) loop
        insert into public.message_attachments (message_id, bucket, storage_path, file_name, mime_type, size_bytes)
        values (v_msg, coalesce(v_att ->> 'bucket', 'chat-attachments'), v_att ->> 'storage_path',
                v_att ->> 'file_name', v_att ->> 'mime_type', nullif(v_att ->> 'size_bytes', '')::bigint);
      end loop;
    end if;

    if v_new_conv and v_conv.lead_id is not null then
      select l.empleado_id into v_owner from public.leads l where l.id = v_conv.lead_id;
      perform public.crm_apply_interaction(v_owner, v_conv.lead_id, 'message', v_sent,
        'Nueva conversación por ' || v_code, null, null, null, null, null, null, null,
        'external_integration', v_ext_conv, 'conv:' || v_conv.id::text);
    end if;

    v_result := jsonb_build_object('status', case when v_msg is null then 'duplicate_message' else 'created' end,
      'conversation_id', v_conv.id, 'message_id', v_msg, 'lead_id', v_conv.lead_id,
      'lead_linked', v_conv.lead_id is not null);
    perform public.crm_event_finish(v_event, 'processed', v_result, null);
    return v_result;
  exception when others then
    perform public.crm_event_finish(v_event, 'failed', null, sqlerrm);
    return jsonb_build_object('status', 'error', 'code', sqlstate, 'message', sqlerrm);
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 11. RLS en tablas nuevas
-- ---------------------------------------------------------------------------
alter table public.user_roles enable row level security;
alter table public.seller_identities enable row level security;
alter table public.lead_classifications enable row level security;
alter table public.campaigns enable row level security;
alter table public.products enable row level security;
alter table public.lead_campaigns enable row level security;
alter table public.lead_products enable row level security;
alter table public.channels enable row level security;
alter table public.channel_accounts enable row level security;
alter table public.lead_external_identities enable row level security;
alter table public.appointments enable row level security;
alter table public.tickets enable row level security;
alter table public.interactions enable row level security;
alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.message_attachments enable row level security;
alter table public.external_events enable row level security;

create or replace function pg_temp.crm_mkpol(p_name text, p_table text, p_cmd text, p_using text, p_check text)
returns void language plpgsql as $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = p_table and policyname = p_name) then
    execute format('create policy %I on public.%I for %s to authenticated %s %s', p_name, p_table, p_cmd,
      case when p_using is not null then 'using (' || p_using || ')' else '' end,
      case when p_check is not null then 'with check (' || p_check || ')' else '' end);
  end if;
end $$;

-- user_roles: cada usuario solo ve su propio rol; nadie escribe desde la app.
select pg_temp.crm_mkpol('crm_user_roles_select_own', 'user_roles', 'select', 'user_id = auth.uid()', null);
-- Catálogos: lectura para personal; escritura solo gestores.
select pg_temp.crm_mkpol('crm_classifications_select', 'lead_classifications', 'select', 'public.crm_is_staff()', null);
select pg_temp.crm_mkpol('crm_classifications_insert', 'lead_classifications', 'insert', null, 'public.crm_is_manager()');
select pg_temp.crm_mkpol('crm_classifications_update', 'lead_classifications', 'update', 'public.crm_is_manager()', 'public.crm_is_manager()');
select pg_temp.crm_mkpol('crm_campaigns_select', 'campaigns', 'select', 'public.crm_is_staff()', null);
select pg_temp.crm_mkpol('crm_campaigns_insert', 'campaigns', 'insert', null, 'public.crm_is_manager()');
select pg_temp.crm_mkpol('crm_campaigns_update', 'campaigns', 'update', 'public.crm_is_manager()', 'public.crm_is_manager()');
select pg_temp.crm_mkpol('crm_products_select', 'products', 'select', 'public.crm_is_staff()', null);
select pg_temp.crm_mkpol('crm_products_insert', 'products', 'insert', null, 'public.crm_is_manager()');
select pg_temp.crm_mkpol('crm_products_update', 'products', 'update', 'public.crm_is_manager()', 'public.crm_is_manager()');
select pg_temp.crm_mkpol('crm_channels_select', 'channels', 'select', 'public.crm_is_staff()', null);
select pg_temp.crm_mkpol('crm_channel_accounts_select', 'channel_accounts', 'select', 'public.crm_is_staff()', null);
select pg_temp.crm_mkpol('crm_channel_accounts_insert', 'channel_accounts', 'insert', null, 'public.crm_is_manager()');
select pg_temp.crm_mkpol('crm_channel_accounts_update', 'channel_accounts', 'update', 'public.crm_is_manager()', 'public.crm_is_manager()');
-- Tablas hijas: heredan el permiso del lead padre.
select pg_temp.crm_mkpol('crm_lead_campaigns_select', 'lead_campaigns', 'select', 'public.crm_can_access_lead(lead_id)', null);
select pg_temp.crm_mkpol('crm_lead_products_select', 'lead_products', 'select', 'public.crm_can_access_lead(lead_id)', null);
select pg_temp.crm_mkpol('crm_lead_identities_select', 'lead_external_identities', 'select', 'public.crm_can_access_lead(lead_id)', null);
select pg_temp.crm_mkpol('crm_appointments_select', 'appointments', 'select', 'public.crm_can_access_lead(lead_id)', null);
select pg_temp.crm_mkpol('crm_tickets_select', 'tickets', 'select', 'public.crm_can_access_lead(lead_id)', null);
select pg_temp.crm_mkpol('crm_interactions_select', 'interactions', 'select', 'public.crm_can_access_lead(lead_id)', null);
select pg_temp.crm_mkpol('crm_conversations_select', 'conversations', 'select',
  'public.crm_is_manager() or (lead_id is not null and public.crm_can_access_lead(lead_id))', null);
select pg_temp.crm_mkpol('crm_messages_select', 'messages', 'select',
  'exists (select 1 from public.conversations c where c.id = conversation_id)', null);
select pg_temp.crm_mkpol('crm_attachments_select', 'message_attachments', 'select',
  'exists (select 1 from public.messages m where m.id = message_id)', null);
-- seller_identities y external_events: RLS activo SIN políticas (solo service_role).

-- ---------------------------------------------------------------------------
-- 12. Privilegios mínimos (los defaults de Supabase otorgan ALL a anon/authenticated)
-- ---------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['user_roles', 'seller_identities', 'lead_classifications', 'campaigns', 'products',
    'lead_campaigns', 'lead_products', 'channels', 'channel_accounts', 'lead_external_identities',
    'appointments', 'tickets', 'interactions', 'conversations', 'messages', 'message_attachments', 'external_events']
  loop
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('revoke truncate, references, trigger on public.%I from service_role', t);
  end loop;
end $$;

grant select on public.user_roles, public.lead_classifications, public.campaigns, public.products,
  public.lead_campaigns, public.lead_products, public.channels, public.channel_accounts,
  public.lead_external_identities, public.appointments, public.tickets, public.interactions,
  public.conversations, public.messages, public.message_attachments to authenticated;
grant insert, update on public.lead_classifications, public.campaigns, public.products,
  public.channel_accounts to authenticated;

-- Funciones: nadie por defecto; luego conceder lo necesario.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, p.proname
           from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'crm\_%'
  loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f.sig);
    if f.proname = any (array['crm_role', 'crm_is_staff', 'crm_is_manager', 'crm_can_access_lead',
        'crm_list_sellers', 'crm_register_interaction', 'crm_assign_lead', 'crm_create_appointment',
        'crm_set_appointment', 'crm_create_ticket', 'crm_update_ticket']) then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    if f.proname = any (array['crm_agent_find_leads', 'crm_agent_register', 'crm_agent_ingest_lead',
        'crm_agent_ingest_message']) then
      execute format('grant execute on function %s to service_role', f.sig);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 13. Realtime (respeta RLS) para el Chat
-- ---------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages') then
      alter publication supabase_realtime add table public.messages;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'conversations') then
      alter publication supabase_realtime add table public.conversations;
    end if;
  end if;
end $$;

commit;
