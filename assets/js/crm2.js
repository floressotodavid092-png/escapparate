// Capa de datos y utilidades del CRM Maestro. Toda la lógica de negocio vive en RPC/RLS de Supabase (005-crm-maestro-migracion.sql).
// El navegador solo usa la clave publicable; nunca claves privilegiadas.
import { supabase } from './supabaseClient.js'
export { supabase }

export const $ = (id) => document.getElementById(id)
export const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]))

export const FRIENDLY = {
  forbidden: 'No tienes permisos para esta operación.', lead_not_available: 'Este prospecto ya no está disponible; otra persona pudo tomarlo.',
  lead_not_found: 'No se encontró el registro.', invalid_responsible: 'El responsable no es válido para este proyecto o habilidad.',
  assignment_reason_required: 'Indica el motivo de la asignación.', reason_required: 'Indica el motivo.', invalid_stage: 'La etapa no pertenece al journey del proyecto.',
  company_required: 'La empresa es obligatoria.', invalid_email: 'El correo no es válido.', invalid_phone: 'El teléfono no es válido.',
  invalid_product: 'El producto no existe o no está activo.', invalid_campaign: 'La campaña no existe o no está activa.', journey_not_configured: 'El proyecto no tiene journey configurado.',
  occurred_at_in_future: 'La fecha no puede estar en el futuro.', invalid_media: 'Medio de contacto no válido.', invalid_outcome: 'Resultado de contacto no válido.',
  empty_touch: 'Registra al menos medio, resultado o nota.', signed_requires_amount_and_date: 'Un contrato firmado requiere importe pactado y fecha.',
  invalid_amount: 'Importe no válido.', cancellation_reason_required: 'Indica el motivo de cancelación.', conversation_controlled_by_bot: 'Un agente automático controla la conversación. Toma el control antes de escribir.',
  import_batch_already_processed: 'Este lote ya fue procesado.', import_batch_locked: 'El lote se está procesando en otra sesión.', import_batch_not_validated: 'Valida el lote antes de confirmar.',
  invalid_import_size: 'Máximo 500 filas por envío.', last_admin: 'La organización no puede quedarse sin administradores.', title_required: 'El título es obligatorio.',
  subject_required: 'El asunto es obligatorio.', starts_required: 'La fecha de inicio es obligatoria.', invalid_timezone: 'Zona horaria no válida.', invalid_range: 'La hora de fin debe ser posterior al inicio.',
  currency_mismatch: 'La moneda no coincide con la del contrato; no se mezclan monedas.', contract_required: 'Selecciona el contrato al que corresponde el pago.',
  origin_owner_immutable: 'El responsable de origen no se puede modificar.', append_only_table: 'El historial es de solo lectura.',
}
export function explain(e) {
  const m = String(e?.message || e || '')
  const k = Object.keys(FRIENDLY).find((c) => m.includes(c))
  if (k) return FRIENDLY[k]
  if (/permission denied|row-level security/i.test(m)) return 'No tienes permisos para esta operación.'
  if (/Failed to fetch|NetworkError/i.test(m)) return 'Sin conexión con el servidor.'
  return m || 'Ocurrió un error inesperado.'
}

export async function rpc(name, args = {}) { const { data, error } = await supabase.rpc(name, args); if (error) throw error; return data }
export async function sel(q) { const { data, error } = await q; if (error) throw error; return data }
export const newKey = () => (crypto.randomUUID ? crypto.randomUUID() : String(Date.now()) + Math.random())

/* ---------- Catálogos de presentación ---------- */
export const TEMPS = { congelador: ['Congelador', 'p-info'], frio: ['Frío', 'p-info'], tibio: ['Tibio', 'p-warn'], comal: ['Comal', 'p-bad'] }
export const ALERTS = { SIN_FECHA: ['Sin fecha', 'p-mute'], EN_TIEMPO: ['En tiempo', 'p-good'], HOY: ['Hoy', 'p-warn'], VENCIDA: ['Vencida', 'p-bad'],
  MANUAL_PENDIENTE: ['Manual pendiente', 'p-warn'], MANUAL_HOY: ['Manual hoy', 'p-warn'], MANUAL_VENCIDA: ['Manual vencida', 'p-bad'], MANUAL_SIN_FECHA: ['Manual sin fecha', 'p-warn'] }
export const CONTRACT = { none: 'Sin contrato', not_sent: 'Sin enviar', draft: 'Borrador', sent: 'Enviado', signed: 'Firmado', cancelled: 'Cancelado', confirmed_in_base: 'Confirmado en base' }
export const PAYMENT = { none: 'Sin pago', pending: 'Pendiente', to_confirm: 'Por confirmar', advance_received: 'Anticipo recibido', partial: 'Pago parcial', paid: 'Pagado' }
export const MEDIA = { email: 'Correo', call: 'Llamada', whatsapp: 'WhatsApp', meeting: 'Reunión', linkedin: 'LinkedIn', web_form: 'Formulario web', other: 'Otro', unconfirmed: 'Por confirmar' }
export const OUTCOME = { no_response: 'Sin respuesta registrada', interest: 'Interés / conversación', unqualified: 'Respuesta sin calificar', unconfirmed: 'Por confirmar', voicemail: 'Buzón de voz', busy: 'Ocupado', out_of_service: 'Fuera de servicio' }
export const ROLES = { admin: 'Administrador', supervisor: 'Supervisor', vendedor: 'Vendedor', practicante: 'Practicante', integraciones: 'Operador de integraciones' }
export const SKILLS = { sdr: 'SDR', closer: 'Closer', operations: 'Operativo' }
export const HANDLED = { human: 'Humano', ai: 'IA', automation: 'Automatización', unknown: 'Sin identificar', contact: 'Contacto' }
export const ITYPE = { touch: 'Toque', call: 'Llamada', meeting: 'Reunión', message: 'Mensaje', note: 'Nota', followup: 'Seguimiento', milestone: 'Hito comercial', stage_change: 'Cambio de etapa',
  assignment_change: 'Cambio de responsable', appointment: 'Cita', ticket: 'Ticket', alert: 'Alerta', contract: 'Contrato', payment: 'Pago', commercial_event: 'Evento comercial', classification_change: 'Clasificación' }
export const pill = (cls, text) => `<span class="pill ${cls}">${esc(text)}</span>`
export const tempPill = (t) => (t && TEMPS[t] ? pill(TEMPS[t][1], TEMPS[t][0]) : '<span class="client-meta">—</span>')
export const alertPill = (a) => (a && ALERTS[a] ? pill(ALERTS[a][1], ALERTS[a][0]) : '<span class="client-meta">—</span>')
export const contractPill = (s) => pill(s === 'signed' || s === 'confirmed_in_base' ? 'p-good' : s === 'cancelled' ? 'p-bad' : s === 'none' ? 'p-mute' : 'p-info', CONTRACT[s] || s)
export const paymentPill = (s) => pill(s === 'paid' ? 'p-good' : s === 'partial' || s === 'advance_received' ? 'p-warn' : s === 'none' ? 'p-mute' : 'p-info', PAYMENT[s] || s)
export const stagePill = (name, outcome) => pill(outcome === 'won' ? 'p-good' : outcome === 'lost' ? 'p-bad' : 'p-info', name)
export const fmtDate = (d) => (d ? new Date(/^\d{4}-\d{2}-\d{2}$/.test(d) ? d + 'T12:00:00' : d).toLocaleDateString('es-MX', { year: 'numeric', month: 'short', day: 'numeric' }) : '—')
export const fmtDateTime = (d) => (d ? new Date(d).toLocaleString('es-MX', { dateStyle: 'medium', timeStyle: 'short' }) : '—')
export const money = (n, cur) => { if (n == null || n === '') return '—'; try { return new Intl.NumberFormat('es-MX', { style: 'currency', currency: cur && cur !== 'MIXTA' ? cur : 'USD' }).format(Number(n)) + (cur === 'MIXTA' ? ' (monedas mixtas)' : '') } catch { return `${n} ${cur || ''}` } }
// Importe de una oportunidad (v_opportunities): con monedas distintas nunca se suma; se muestra desglosado por moneda.
export const moneyOpp = (v, key) => {
  if (v.currency !== 'MIXTA') return money(v[key + '_total'], v.currency)
  const parts = Object.entries(v.by_currency || {}).filter(([, x]) => Number(x[key])).map(([c, x]) => money(x[key], c))
  return parts.join(' + ') || '—'
}
export const agoISO = (n, unit) => { const d = new Date(); const days = unit === 'weeks' ? n * 7 : unit === 'months' ? n * 30 : n; d.setDate(d.getDate() - days); return d.toISOString() }
export const todayISO = () => new Date().toISOString().slice(0, 10)

/* ---------- UI ---------- */
export function flash(msg, kind = 'ok') {
  const el = $('flash'); if (!el) return
  el.textContent = msg; el.className = 'crm-flash' + (kind === 'err' ? ' err' : kind === 'warn' ? ' warn' : ''); el.hidden = false
  clearTimeout(flash.t); flash.t = setTimeout(() => { el.hidden = true }, kind === 'err' ? 9000 : 4500)
}
export function dialog(title, bodyHtml, { wide = false } = {}) {
  document.querySelectorAll('dialog.crm-dialog[data-tmp]').forEach((d) => d.remove())
  const dlg = document.createElement('dialog'); dlg.className = 'crm-dialog'; dlg.dataset.tmp = '1'
  if (wide) dlg.style.width = 'min(980px,96vw)'
  dlg.innerHTML = `<div class="dlg-head"><div><h2>${esc(title)}</h2></div><button type="button" class="btn sm" data-close aria-label="Cerrar">✕</button></div><div class="dlg-body">${bodyHtml}</div><p class="dlg-msg" role="alert"></p>`
  document.body.appendChild(dlg)
  dlg.addEventListener('click', (e) => { if (e.target.closest('[data-close]')) dlg.close() })
  dlg.addEventListener('close', () => dlg.remove())
  dlg.showModal()
  return { dlg, body: dlg.querySelector('.dlg-body'), msg: (t) => { dlg.querySelector('.dlg-msg').textContent = t || '' }, close: () => dlg.close() }
}
export function pager(el, { page, size, total, onPage }) {
  const pages = Math.max(1, Math.ceil(total / size))
  el.innerHTML = `<span aria-live="polite">${total} ${total === 1 ? 'resultado' : 'resultados'}</span><span class="sp"></span>
    <button class="btn sm" type="button" data-p="prev" ${page <= 1 ? 'disabled' : ''}>Anterior</button><span class="hint">Página ${page} de ${pages}</span>
    <button class="btn sm" type="button" data-p="next" ${page >= pages ? 'disabled' : ''}>Siguiente</button>`
  el.querySelector('[data-p=prev]').onclick = () => onPage(page - 1)
  el.querySelector('[data-p=next]').onclick = () => onPage(page + 1)
}
export function download(name, text, type = 'text/csv;charset=utf-8') {
  const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([text], { type })); a.download = name; document.body.appendChild(a); a.click(); a.remove()
}
export function toCsv(head, rows) {
  const cell = (v) => { let s = String(v ?? ''); if (/^[=+\-@\t\r]/.test(s)) s = "'" + s; return `"${s.replace(/"/g, '""')}"` }   // neutraliza inyección de fórmulas
  return '﻿' + [head, ...rows].map((r) => r.map(cell).join(';')).join('\r\n')
}
export const options = (list, sel, blank) => (blank != null ? `<option value="">${esc(blank)}</option>` : '') + list.map(([v, t]) => `<option value="${esc(v)}"${String(v) === String(sel) ? ' selected' : ''}>${esc(t)}</option>`).join('')

/* ---------- Arranque: migración aplicada + membresía explícita ---------- */
function gatePanel(html) {
  const main = $('main'); if (!main) return
  main.querySelectorAll(':scope > *:not(.ph)').forEach((n) => { n.hidden = true })
  const p = document.createElement('div'); p.className = 'card gate'; p.innerHTML = html; main.appendChild(p)
}
export async function boot() {
  let version = null
  try { version = await rpc('crm_schema_version') } catch { version = null }
  if (!version) {
    gatePanel('<h2>Migración pendiente</h2><p>El CRM Maestro se activará cuando se aplique y verifique <code>docs/supabase/005-crm-maestro-migracion.sql</code>. Mientras tanto no se muestran datos para evitar información inconsistente.</p>')
    return null
  }
  const ctx = await rpc('crm_my_context')
  if (!ctx.projects.length) {
    gatePanel('<h2>Sin acceso comercial</h2><p>Tu cuenta no tiene membresía en ninguna organización o proyecto. Solicita a un administrador que te autorice en <b>Administración → Equipo</b>.</p>')
    return null
  }
  const ms = ctx.memberships
  const manager = ms.some((m) => m.role === 'admin' || m.role === 'supervisor')
  const admin = ms.some((m) => m.role === 'admin')
  document.querySelectorAll('.sb a[href="admin.html"]').forEach((a) => { a.hidden = !manager })
  const projectManager = (pid) => { const org = ctx.projects.find((p) => p.id === pid)?.organization_id; return ms.some((m) => (m.role === 'admin' || m.role === 'supervisor') && m.organization_id === org && (!m.project_id || m.project_id === pid)) }
  return { ctx, me: ctx.user_id, role: ctx.role, manager, admin, projects: ctx.projects, projectManager }
}

/* ---------- Filtros del listado de clientes (contrato único con crm_filter_ids) ---------- */
export const searchOpps = (filter, page, size) => rpc('crm_search_opportunities', { p_filter: filter, p_limit: size, p_offset: (page - 1) * size })
export async function searchAll(filter, max = 5000) {
  const out = []
  for (let off = 0; off < max; off += 200) {
    const r = await rpc('crm_search_opportunities', { p_filter: filter, p_limit: 200, p_offset: off })
    out.push(...r.rows); if (r.rows.length < 200) break
  }
  return out
}
