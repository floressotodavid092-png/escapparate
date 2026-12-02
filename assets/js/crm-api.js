// Capa de acceso a datos del CRM. Solo usa la clave publicable + sesión del usuario (RLS).
// Las operaciones de escritura sensibles van por RPC transaccionales (docs/supabase/002-crm-migration.sql).
import { supabase } from './supabaseClient.js'

export { supabase }

export const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]))
export const newKey = () => (crypto.randomUUID ? crypto.randomUUID() : String(Date.now()) + Math.random().toString(16).slice(2))

export const LABELS = {
  interaction: { call: 'Llamada', meeting: 'Reunión', message: 'Mensaje', note: 'Nota', classification_change: 'Cambio de clasificación',
    assignment_change: 'Cambio de responsable', appointment: 'Cita', followup: 'Seguimiento', ticket: 'Ticket', commercial_event: 'Evento comercial' },
  origin: { manual: 'Manual', ai_agent: 'Agente de IA', external_integration: 'Integración externa' },
  appointment: { scheduled: 'Programada', confirmed: 'Confirmada', completed: 'Completada', cancelled: 'Cancelada' },
  modality: { presencial: 'Presencial', virtual: 'Virtual', telefonica: 'Telefónica' },
  ticket: { open: 'Abierto', in_progress: 'En seguimiento', closed: 'Cerrado' }
}

const MISSING = new Set(['42P01', '42703', '42883', 'PGRST200', 'PGRST202', 'PGRST204', 'PGRST205'])
export const isMissing = (e) => !!e && MISSING.has(e.code)

const FRIENDLY = {
  forbidden: 'No tienes permiso para esta operación.', lead_not_found: 'El cliente no existe o no está disponible.',
  invalid_classification: 'La clasificación no existe en el catálogo.', reason_required: 'Indica el motivo.',
  occurred_at_in_future: 'La fecha de la interacción no puede estar en el futuro.', invalid_responsible: 'El responsable no es válido.',
  no_classification_change: 'La clasificación elegida es igual a la actual.', no_owner_change: 'El responsable elegido es el actual.',
  title_required: 'El título es obligatorio.', starts_required: 'La fecha y hora de inicio son obligatorias.',
  invalid_timezone: 'Zona horaria no válida.', invalid_range: 'La hora de fin debe ser posterior al inicio.',
  appointment_closed: 'La cita ya está cerrada (completada o cancelada).', appointment_not_found: 'La cita no existe.',
  subject_required: 'El asunto es obligatorio.', ticket_not_found: 'El ticket no existe.', invalid_status: 'Estado no válido.',
  interactions_are_append_only: 'La bitácora es histórica y no se puede modificar.'
}

export function explain(e) {
  if (!e) return 'Error desconocido'
  if (isMissing(e)) return 'La estructura de base de datos aún no está disponible (ejecuta docs/supabase/002-crm-migration.sql).'
  if (e.code === '42501' && /row-level security/i.test(e.message || '')) return 'Sin permiso (políticas de seguridad).'
  if (FRIENDLY[e.message]) return FRIENDLY[e.message]
  if (!e.message || /^[a-z0-9_]+$/.test(e.message)) return 'No se pudo completar la operación. Inténtalo de nuevo.'
  return e.message
}

async function rpc(name, args) {
  const { data, error } = await supabase.rpc(name, args)
  if (error) throw error
  return data
}

export async function currentUserId() {
  const { data } = await supabase.auth.getSession()
  return data?.session?.user?.id || null
}

/* ---------- Catálogos dinámicos ---------- */
export const listSellers = () => rpc('crm_list_sellers')
export async function listClassifications() {
  const { data, error } = await supabase.from('lead_classifications').select('name').eq('is_active', true).order('sort_order')
  if (error) throw error
  return data.map((r) => r.name)
}
export async function listCampaigns() {
  const { data, error } = await supabase.from('campaigns').select('id,name').eq('is_active', true).order('name')
  if (error) throw error
  return data
}
export async function listProducts() {
  const { data, error } = await supabase.from('products').select('id,name').eq('is_active', true).order('name')
  if (error) throw error
  return data
}
export async function listChannelAccounts() {
  const { data, error } = await supabase.from('channel_accounts').select('id,display_name,phone_number,email_address,channels(code,name)').eq('is_active', true).order('display_name')
  if (error) throw error
  return data
}

const ICONS = {
  whatsapp: '<path d="M4 20l1.2-4A8 8 0 1112 20a8 8 0 01-3.8-1z"/><path d="M9 9c.5 2.5 2.5 4.5 5 5l1.2-1.2-2-1-1 .7a4 4 0 01-1.7-1.7l.7-1-1-2z"/>',
  messenger: '<path d="M12 3a9 9 0 00-9 9c0 2.6 1.1 4.3 3 5.6V21l3-1.7c.9.3 1.9.4 3 .4a9 9 0 000-18z"/><path d="M7.5 13.5l3-3 2 2 3-3"/>',
  instagram: '<rect x="3.5" y="3.5" width="17" height="17" rx="5"/><circle cx="12" cy="12" r="3.8"/><path d="M17 7h.01"/>',
  email: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M3 7l9 6 9-6"/>'
}
export const channelIcon = (code, size = 16) =>
  `<svg class="i" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[code] || ICONS.email}</svg>`
export const accountLabel = (a) => `${a.channels?.name || 'Canal'} — ${a.display_name}${a.phone_number ? ' — ' + a.phone_number : a.email_address ? ' — ' + a.email_address : ''}`

/* ---------- Fechas ---------- */
export function fmtDateTime(ts, tz) {
  if (!ts) return '—'
  try { return new Date(ts).toLocaleString('es-MX', { dateStyle: 'medium', timeStyle: 'short', ...(tz ? { timeZone: tz } : {}) }) } catch { return String(ts) }
}
export function fmtDate(ts) {
  if (!ts) return '—'
  try { return new Date(ts).toLocaleDateString('es-MX', { dateStyle: 'medium' }) } catch { return String(ts) }
}
export function localInputValue(ts, tz) {
  const s = new Date(ts).toLocaleString('sv-SE', { timeZone: tz, hour12: false })
  return s.slice(0, 16).replace(' ', 'T')
}
/** Instante UTC de "hace n unidades" (days|weeks|months). */
export function agoISO(n, unit) {
  const d = new Date()
  if (unit === 'months') d.setUTCMonth(d.getUTCMonth() - n)
  else d.setUTCDate(d.getUTCDate() - n * (unit === 'weeks' ? 7 : 1))
  return d.toISOString()
}

/* ---------- Clientes ---------- */
const COLS_FULL = 'id,name,company,email,phone,classification,source,acquisition_channel,empleado_id,created_at,last_interaction_at'
const COLS_LEGACY = 'id,name,company,email,classification,source,empleado_id,created_at,last_contact'
const clean = (q) => String(q || '').replace(/[*,()%\\"':]/g, ' ').replace(/\s+/g, ' ').trim()

export function validateFilters(f) {
  const a = f.interactionFrom, b = f.interactionTo
  if (a && !(a.n >= 0 && Number.isInteger(a.n))) return '“Desde hace” debe ser un entero ≥ 0.'
  if (b && !(b.n >= 0 && Number.isInteger(b.n))) return '“Hasta hace” debe ser un entero ≥ 0.'
  if (a && b && new Date(agoISO(a.n, a.unit)) > new Date(agoISO(b.n, b.unit))) return '“Desde hace” debe ser un periodo igual o mayor que “Hasta hace”.'
  if (f.createdFrom && f.createdTo && f.createdFrom > f.createdTo) return 'La fecha inicial de creación es posterior a la final.'
  return null
}

function buildLeadsQuery(f, legacy, withCount) {
  let cols = legacy ? COLS_LEGACY : COLS_FULL
  // Filtros comerciales: producto/etapa/seguimiento se aplican sobre el MISMO embed lead_products (misma oportunidad).
  const oppIds = f.productId ? [f.productId] : f.lineProductIds
  const oppFilter = !legacy && !!(oppIds || f.stage || f.followFrom || f.followTo || f.overdue)
  if (!legacy) {
    cols += `,conversations${f.channelAccountIds?.length ? '!inner' : ''}(id,channel_account_id,channel_accounts(display_name,channels(code)))`
    cols += `,lead_products${oppFilter ? '!inner' : ''}(product_id,stage,next_followup_at,products(name))`
    if (f.campaignId) cols += ',lead_campaigns!inner(campaign_id)'
    if (f.saleState) cols += ',sales!inner(id,status)'
  }
  let q = supabase.from('leads').select(cols, withCount ? { count: 'exact' } : undefined)
  const term = clean(f.q)
  if (term) {
    const p = `*${term}*`
    const digits = term.replace(/\D/g, '')
    const parts = [`name.ilike.${p}`, `email.ilike.${p}`, `company.ilike.${p}`]
    if (!legacy) { parts.push(`phone.ilike.${p}`); if (digits.length >= 4 && digits !== term) parts.push(`phone.ilike.*${digits}*`) }
    q = q.or(parts.join(','))
  }
  if (f.source && f.source !== 'all') q = q.eq('source', f.source)
  if (f.classification === '__none') q = q.is('classification', null)
  else if (f.classification) q = q.eq('classification', f.classification)
  if (f.view === 'unassigned') q = q.is('empleado_id', null)
  else if (f.view === 'mine' && f.meId) q = q.eq('empleado_id', f.meId)
  if (f.ownerIds?.length) q = q.in('empleado_id', f.ownerIds)
  if (f.createdFrom) q = q.gte('created_at', f.createdFrom + 'T00:00:00Z')
  if (f.createdTo) q = q.lte('created_at', f.createdTo + 'T23:59:59.999Z')
  if (!legacy) {
    if (f.interactionFrom) q = q.gte('last_interaction_at', agoISO(f.interactionFrom.n, f.interactionFrom.unit))
    if (f.interactionTo) q = q.lte('last_interaction_at', agoISO(f.interactionTo.n, f.interactionTo.unit))
    if (f.channelAccountIds?.length) q = q.in('conversations.channel_account_id', f.channelAccountIds)
    if (oppIds) q = q.in('lead_products.product_id', oppIds.length ? oppIds : ['00000000-0000-0000-0000-000000000000'])
    if (f.stage) q = q.eq('lead_products.stage', f.stage)
    if (f.followFrom) q = q.gte('lead_products.next_followup_at', f.followFrom + 'T00:00:00Z')
    if (f.followTo) q = q.lte('lead_products.next_followup_at', f.followTo + 'T23:59:59.999Z')
    if (f.overdue) q = q.lt('lead_products.next_followup_at', new Date().toISOString()).not('lead_products.stage', 'in', '(won,lost)')
    if (f.campaignId) q = q.eq('lead_campaigns.campaign_id', f.campaignId)
    if (f.saleState) q = q.in('sales.status', f.saleState === 'confirmed' ? ['confirmed'] : ['cancelled'])
  }
  return q.order('created_at', { ascending: false }).order('id')
}

let legacyMode = false
export const isLegacy = () => legacyMode

export async function searchLeads(f, page, pageSize) {
  const from = (page - 1) * pageSize
  let res = await buildLeadsQuery(f, legacyMode, true).range(from, from + pageSize - 1)
  if (res.error && isMissing(res.error) && !legacyMode) {
    legacyMode = true
    res = await buildLeadsQuery(f, true, true).range(from, from + pageSize - 1)
  }
  if (res.error) throw res.error
  return { rows: res.data || [], count: res.count || 0, legacy: legacyMode }
}

export async function exportLeads(f, max = 5000) {
  const out = []
  for (let from = 0; from < max; from += 1000) {
    const { data, error } = await buildLeadsQuery(f, legacyMode, false).range(from, from + 999)
    if (error) throw error
    out.push(...data)
    if (data.length < 1000) break
  }
  return out
}

export async function getLead(id) {
  const { data, error } = await supabase.from('leads').select('*').eq('id', id).maybeSingle()
  if (error) throw error
  return data
}

export async function searchLeadsByName(term) {
  const t = clean(term)
  if (t.length < 2) return []
  const { data, error } = await supabase.from('leads').select('id,name,company').ilike('name', `*${t}*`.replace(/\*/g, '%')).order('name').limit(20)
  if (error) throw error
  return data
}

/* ---------- RPC de escritura ---------- */
export const registerInteraction = (a) => rpc('crm_register_interaction', {
  p_lead_id: a.leadId, p_type: a.type, p_occurred_at: a.occurredAt || null, p_notes: a.notes || null,
  p_new_classification: a.newClassification || null, p_reason: a.reason || null, p_product_id: a.productId || null,
  p_campaign_id: a.campaignId || null, p_idempotency_key: a.key || newKey()
})
export const assignLead = (leadId, empleadoId, reason, key) => rpc('crm_assign_lead', {
  p_lead_id: leadId, p_new_empleado_id: empleadoId, p_reason: reason || null, p_idempotency_key: key || newKey() })
export const createAppointment = (a) => rpc('crm_create_appointment', {
  p_lead_id: a.leadId, p_title: a.title, p_starts_local: a.startsLocal, p_timezone: a.timezone, p_ends_local: a.endsLocal || null,
  p_modality: a.modality || null, p_location: a.location || null, p_meeting_url: a.meetingUrl || null, p_notes: a.notes || null,
  p_empleado_id: a.empleadoId || null, p_product_id: a.productId || null, p_campaign_id: a.campaignId || null,
  p_idempotency_key: a.key || newKey() })
export const setAppointment = (id, action, a = {}) => rpc('crm_set_appointment', {
  p_id: id, p_action: action, p_title: a.title || null, p_starts_local: a.startsLocal || null, p_ends_local: a.endsLocal || null,
  p_timezone: a.timezone || null, p_modality: a.modality || null, p_location: a.location || null, p_meeting_url: a.meetingUrl || null,
  p_notes: a.notes || null, p_empleado_id: a.empleadoId || null, p_reason: a.reason || null })
export const createTicket = (a) => rpc('crm_create_ticket', {
  p_lead_id: a.leadId, p_subject: a.subject, p_description: a.description || null, p_empleado_id: a.empleadoId || null,
  p_idempotency_key: a.key || newKey() })
export const updateTicket = (id, a = {}) => rpc('crm_update_ticket', {
  p_id: id, p_subject: a.subject || null, p_description: a.description || null, p_status: a.status || null,
  p_empleado_id: a.empleadoId || null, p_reason: a.reason || null })

/* ---------- Lecturas relacionadas ---------- */
async function sel(q) { const { data, error } = await q; if (error) throw error; return data }
export const listInteractions = (leadId) => sel(supabase.from('interactions')
  .select('id,interaction_type,occurred_at,recorded_at,previous_classification,new_classification,previous_empleado_id,new_empleado_id,notes,reason,origin,empleado_id,actor_id,products(name),campaigns(name)')
  .eq('lead_id', leadId).order('occurred_at', { ascending: false }).limit(200))
export const listLeadAppointments = (leadId) => sel(supabase.from('appointments').select('*').eq('lead_id', leadId).order('starts_at', { ascending: false }).limit(50))
export const listLeadTickets = (leadId) => sel(supabase.from('tickets').select('*').eq('lead_id', leadId).order('created_at', { ascending: false }).limit(50))
export const listLeadProducts = (leadId) => sel(supabase.from('lead_products').select('products(id,name)').eq('lead_id', leadId))
export const listLeadCampaigns = (leadId) => sel(supabase.from('lead_campaigns').select('campaigns(id,name)').eq('lead_id', leadId))
export const listLeadConversations = (leadId) => sel(supabase.from('conversations')
  .select('id,last_message_at,last_message_preview,channel_accounts(display_name,phone_number,channels(code,name))').eq('lead_id', leadId).order('last_message_at', { ascending: false, nullsFirst: false }))

/* ====================================================================
 * Módulo comercial: productos, campañas, oportunidades (lead_products) y ventas.
 * Escrituras sobre lead_products / sales / interactions SOLO vía RPC.
 * ==================================================================== */
export const STAGES = { new: 'Nuevo', contacted: 'Contactado', interested: 'Interesado', followup: 'En seguimiento',
  proposal_sent: 'Propuesta enviada', negotiation: 'En negociación', won: 'Venta ganada', lost: 'Venta perdida' }
export const STAGE_PILL = { new: 'p-mute', contacted: 'p-info', interested: 'p-info', followup: 'p-warn', proposal_sent: 'p-info',
  negotiation: 'p-warn', won: 'p-good', lost: 'p-bad' }
export const OPEN_STAGES = ['new', 'contacted', 'interested', 'followup', 'proposal_sent', 'negotiation']
export const PRODUCT_STATUS = { available: 'Disponible', pending_validation: 'Pendiente de validación', in_development: 'En desarrollo', discontinued: 'Descontinuado' }
export const PRODUCT_STATUS_PILL = { available: 'p-good', pending_validation: 'p-warn', in_development: 'p-info', discontinued: 'p-mute' }
export const stagePill = (s) => `<span class="pill ${STAGE_PILL[s] || 'p-mute'}">${esc(STAGES[s] || s || '—')}</span>`

Object.assign(FRIENDLY, {
  forbidden: 'No tienes permisos para realizar esta operación.', invalid_quantity: 'Ingresa una cantidad válida.',
  invalid_price: 'Ingresa un precio válido.', invalid_currency: 'Selecciona una moneda válida.',
  idempotency_key_required: 'No se pudo identificar la operación.', invalid_idempotency_key: 'La solicitud no coincide con la operación original.',
  product_not_available: 'Este producto no está disponible para venta.', invalid_campaign_product: 'La campaña no corresponde al producto seleccionado.',
  sale_required_to_mark_won: 'Debes registrar una venta para cerrar esta oportunidad.',
  confirmed_sale_prevents_stage_change: 'Existe una venta confirmada que impide cambiar esta etapa.',
  cancellation_reason_required: 'Ingresa el motivo de cancelación.', sale_not_found: 'No se encontró la venta.'
})

let rolePromise
/** 'admin' | 'supervisor' | 'vendedor' | null (cacheado; la autorización real la aplica RLS/RPC). */
export function getRole() {
  rolePromise ||= supabase.rpc('crm_role').then(({ data, error }) => (error ? null : data)).catch(() => null)
  return rolePromise
}
export const isManagerRole = (r) => r === 'admin' || r === 'supervisor'

export async function fetchAll(build, max = 5000, size = 1000) {
  const out = []
  for (let from = 0; from < max; from += size) {
    const { data, error } = await build().range(from, from + size - 1)
    if (error) throw error
    out.push(...data)
    if (data.length < size) return { rows: out, truncated: false }
  }
  return { rows: out, truncated: true }
}

export const money = (n, cur) => {
  if (n === null || n === undefined || n === '') return '—'
  try { return new Intl.NumberFormat('es-MX', { style: 'currency', currency: cur || 'MXN' }).format(Number(n)) }
  catch { return `${Number(n).toLocaleString('es-MX')} ${cur || ''}`.trim() }
}
/** Suma por moneda: nunca mezcla monedas. Devuelve { MXN: 10, USD: 5 }. */
export function sumByCurrency(rows, amountOf, currencyOf) {
  const t = {}
  rows.forEach((r) => { const c = currencyOf(r) || '—'; t[c] = (t[c] || 0) + (Number(amountOf(r)) || 0) })
  return t
}
export const moneyMap = (t) => { const k = Object.keys(t); return k.length ? k.map((c) => money(t[c], c === '—' ? undefined : c)).join(' · ') : '—' }

/* ---------- Importación y asignación de clientes (solo RPC) ---------- */
Object.assign(FRIENDLY, {
  lead_not_available: 'Este prospecto ya no está disponible; otro vendedor pudo haberlo tomado.',
  forbidden: 'No tienes permisos para realizar esta operación.',
  invalid_import_batch: 'El identificador del lote de importación no es válido.',
  invalid_import_data: 'Los datos de importación no tienen el formato esperado.',
  invalid_import_size: 'El lote debe tener entre 1 y 500 registros.',
  import_batch_already_processed: 'Este lote ya fue procesado anteriormente.',
  invalid_row: 'La fila no tiene un formato válido.', name_required: 'El nombre es obligatorio.', invalid_email: 'El correo no es válido.',
  invalid_phone: 'El teléfono no es válido.', invalid_source: 'El tipo debe ser nuevo o referido.',
  email_or_phone_exists: 'Ya existe un cliente con ese correo o teléfono.', invalid_product: 'El producto no existe o no está disponible.',
  invalid_campaign: 'La campaña no existe o no está activa.', invalid_campaign_product: 'La campaña no corresponde al producto seleccionado.',
  invalid_responsible: 'El responsable seleccionado no es válido.', assignment_reason_required: 'Ingresa el motivo de la asignación.',
  invalid_lead_selection: 'La selección de clientes no es válida.', lead_not_found: 'No se encontró el cliente.',
  no_owner_change: 'El cliente ya está asignado a ese responsable.', invalid_idempotency_key: 'La solicitud no coincide con la operación original.'
})
export const friendly = (code) => FRIENDLY[code] || code || ''
export const importLeads = (rows, batchId) => rpc('crm_import_leads', { p_rows: rows, p_batch_id: batchId })
export const listUnassignedLeads = (limit, offset) => rpc('crm_list_unassigned_leads', { p_limit: limit, p_offset: offset })
export const claimLead = (leadId) => rpc('crm_claim_lead', { p_lead_id: leadId })
export const assignLeadsBulk = (ids, empleadoId, reason) => rpc('crm_assign_leads_bulk', { p_lead_ids: ids, p_new_empleado_id: empleadoId, p_reason: reason })

/* ---------- Productos ---------- */
export const listProductsFull = () => sel(supabase.from('products').select('*').order('code'))
export const listSellableProducts = () => sel(supabase.from('products')
  .select('id,code,name,price,currency,business_line,commercial_status').eq('is_active', true).eq('commercial_status', 'available').order('name'))
export const listProductsLite = () => sel(supabase.from('products').select('id,code,name,business_line,is_active').order('name'))
export async function saveProduct(id, v) {
  const q = id ? supabase.from('products').update(v).eq('id', id) : supabase.from('products').insert(v)
  const { data, error } = await q.select().maybeSingle()
  if (error) throw error
  return data
}

/* ---------- Campañas ---------- */
export const listCampaignsFull = () => sel(supabase.from('campaigns').select('*, campaign_products(product_id)').order('name'))
export async function saveCampaign(id, v, productIds) {
  const q = id ? supabase.from('campaigns').update(v).eq('id', id) : supabase.from('campaigns').insert(v)
  const { data, error } = await q.select('id').maybeSingle()
  if (error) throw error
  const cid = id || data?.id
  if (!cid) throw new Error('No se obtuvo el id de la campaña (verifica permisos).')
  try {
    const cur = (await sel(supabase.from('campaign_products').select('product_id').eq('campaign_id', cid))).map((r) => r.product_id)
    const add = productIds.filter((p) => !cur.includes(p)), del = cur.filter((p) => !productIds.includes(p))
    if (add.length) { const { error: e } = await supabase.from('campaign_products').insert(add.map((p) => ({ campaign_id: cid, product_id: p }))); if (e) throw e }
    if (del.length) { const { error: e } = await supabase.from('campaign_products').delete().eq('campaign_id', cid).in('product_id', del); if (e) throw e }
  } catch (e) {
    throw Object.assign(new Error('La campaña se guardó, pero no se pudieron actualizar los productos asociados: ' + explain(e) + ' Reintenta para completar la asociación.'), { campaignId: cid })
  }
  return cid
}
export const listCampaignLeads = (cid, limit = 50) => sel(supabase.from('lead_campaigns').select('leads(id,name,company,classification)').eq('campaign_id', cid).limit(limit))
export const listCampaignSales = (cid, limit = 100) => sel(supabase.from('sales').select('*, products(name), leads(name)').eq('campaign_id', cid).order('created_at', { ascending: false }).limit(limit))
export const listCampaignsForProduct = (productId) => sel(supabase.from('campaign_products').select('campaigns!inner(id,name,is_active)').eq('product_id', productId).eq('campaigns.is_active', true))
  .then((r) => r.map((x) => x.campaigns))

/* ---------- Oportunidades por cliente ---------- */
export const listOpportunities = (leadId) => sel(supabase.from('lead_products')
  .select('lead_id,product_id,stage,next_followup_at,estimated_value,currency,lost_reason,created_at,updated_at,products(id,code,name,business_line)')
  .eq('lead_id', leadId).order('updated_at', { ascending: false }))
export const updateProductStage = (o) => rpc('crm_update_product_stage', {
  p_lead_id: o.leadId, p_product_id: o.productId, p_stage: o.stage, p_reason: o.reason,
  p_next_followup_at: o.nextFollowupAt ?? null, p_estimated_value: o.estimatedValue ?? null, p_currency: o.currency ?? null })

/* ---------- Ventas ---------- */
/** Normaliza una fila de sales tolerando variaciones de nombres de columna. */
export function saleView(r) {
  const status = r.status
  return { id: r.id, leadId: r.lead_id, status, cancelled: status === 'cancelled',
    amount: r.total_amount, currency: r.currency, quantity: r.quantity, unit: r.unit_price,
    product: r.products?.name, campaign: r.campaigns?.name, lead: r.leads?.name, notes: r.notes,
    soldAt: r.sold_at || r.created_at,
    seller: r.seller_id, registeredBy: r.recorded_by,
    cancelledAt: r.cancelled_at, cancelledBy: r.cancelled_by, cancelReason: r.cancellation_reason }
}
export const listLeadSales = (leadId) => sel(supabase.from('sales').select('*, products(name), campaigns(name)').eq('lead_id', leadId).order('created_at', { ascending: false }).limit(100))
export const registerSale = (a) => rpc('crm_register_sale', {
  p_lead_id: a.leadId, p_product_id: a.productId, p_quantity: a.quantity, p_unit_price: a.unitPrice, p_currency: a.currency,
  p_idempotency_key: a.key, p_campaign_id: a.campaignId || null, p_notes: a.notes || null })
export const cancelSale = (saleId, reason) => rpc('crm_cancel_sale', { p_sale_id: saleId, p_reason: reason })

/** Selector de cliente con búsqueda; devuelve { el, getId, setLead }. */
export function leadPicker(host, { onChange } = {}) {
  host.innerHTML = `<input type="search" placeholder="Buscar cliente por nombre (mín. 2 letras)" aria-label="Buscar cliente" autocomplete="off">
    <select size="1" aria-label="Resultados de clientes" hidden></select><p class="hint" role="status"></p>`
  const input = host.querySelector('input'), select = host.querySelector('select'), hint = host.querySelector('.hint')
  let chosen = null, timer
  const set = (lead) => { chosen = lead; hint.textContent = lead ? `Seleccionado: ${lead.name}${lead.company ? ' · ' + lead.company : ''}` : ''; onChange?.(lead) }
  input.addEventListener('input', () => {
    clearTimeout(timer)
    timer = setTimeout(async () => {
      try {
        const rows = await searchLeadsByName(input.value)
        select.innerHTML = rows.map((r) => `<option value="${esc(r.id)}">${esc(r.name)}${r.company ? ' · ' + esc(r.company) : ''}</option>`).join('')
        select.hidden = !rows.length; select.size = Math.min(Math.max(rows.length, 2), 6)
        hint.textContent = rows.length ? 'Elige un cliente de la lista.' : 'Sin resultados.'
        select._rows = rows
      } catch (e) { hint.textContent = explain(e) }
    }, 300)
  })
  select.addEventListener('change', () => { const r = select._rows?.find((x) => x.id === select.value); if (r) { set(r); select.hidden = true } })
  return { getId: () => chosen?.id || null, setLead: (l) => { input.value = l?.name || ''; set(l) } }
}

export function mountState(el, kind, html) {
  el.innerHTML = `<tr><td colspan="${el.closest('table')?.querySelectorAll('thead th').length || 1}" class="state-cell ${kind === 'error' ? 'error-state' : kind === 'loading' ? 'loading-state' : ''}">${html}</td></tr>`
}
