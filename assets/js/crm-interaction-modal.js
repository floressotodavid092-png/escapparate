// Modal reutilizable para registrar una interacción (Clientes y expediente).
import { esc, explain, newKey, registerInteraction, listClassifications, listProducts, listCampaigns, LABELS } from './crm-api.js'

let dlg, state = {}

function build() {
  dlg = document.createElement('dialog')
  dlg.className = 'crm-dialog'
  dlg.setAttribute('aria-labelledby', 'im-title')
  dlg.innerHTML = `<form method="dialog" id="im-form" novalidate>
    <div class="dlg-head"><div><h2 id="im-title">Registrar interacción</h2><p id="im-sub" class="muted"></p></div>
      <button type="button" class="ib" data-close aria-label="Cerrar">×</button></div>
    <div class="form">
      <div class="field"><label for="im-type">Tipo</label><select id="im-type" required></select></div>
      <div class="field"><label for="im-when">Fecha y hora (tu zona horaria)</label><input id="im-when" type="datetime-local" required></div>
      <div class="field"><label for="im-class">Nueva clasificación (opcional)</label><select id="im-class"></select></div>
      <div class="field"><label for="im-reason">Motivo (obligatorio si cambia la clasificación)</label><input id="im-reason" maxlength="300"></div>
      <div class="field"><label for="im-product">Producto de interés</label><select id="im-product"></select></div>
      <div class="field"><label for="im-campaign">Campaña</label><select id="im-campaign"></select></div>
      <div class="field full"><label for="im-notes">Observaciones</label><textarea id="im-notes" rows="4"></textarea></div>
    </div>
    <p id="im-msg" class="dlg-msg" role="alert"></p>
    <div class="row" style="justify-content:flex-end;margin-top:14px"><button type="button" class="btn" data-close>Cancelar</button><button class="btn pri" id="im-save" type="submit">Guardar</button></div>
  </form>`
  document.body.appendChild(dlg)
  dlg.querySelectorAll('[data-close]').forEach((b) => b.addEventListener('click', () => dlg.close()))
  dlg.querySelector('#im-form').addEventListener('submit', submit)
  dlg.querySelector('#im-type').innerHTML = ['call', 'meeting', 'message', 'note', 'followup', 'commercial_event', 'classification_change']
    .map((t) => `<option value="${t}">${LABELS.interaction[t]}</option>`).join('')
}

const opt = (rows, mapper, empty) => `<option value="">${empty}</option>` + rows.map(mapper).join('')
const localNow = () => { const d = new Date(); d.setMinutes(d.getMinutes() - d.getTimezoneOffset()); return d.toISOString().slice(0, 16) }

async function submit(e) {
  e.preventDefault()
  const $ = (id) => dlg.querySelector(id), msg = $('#im-msg'), btn = $('#im-save')
  msg.textContent = ''
  if (!$('#im-when').value) { msg.textContent = 'Indica la fecha y hora.'; return }
  if ($('#im-class').value && !$('#im-reason').value.trim()) { msg.textContent = 'Indica el motivo del cambio de clasificación.'; $('#im-reason').focus(); return }
  if ($('#im-type').value === 'classification_change' && !$('#im-class').value) { msg.textContent = 'Elige la nueva clasificación.'; return }
  if (!$('#im-notes').value.trim() && !$('#im-class').value && !$('#im-product').value && !$('#im-campaign').value) { msg.textContent = 'Agrega observaciones, clasificación, producto o campaña.'; return }
  btn.disabled = true
  try {
    await registerInteraction({
      leadId: state.lead.id, type: $('#im-type').value, occurredAt: new Date($('#im-when').value).toISOString(),
      notes: $('#im-notes').value, newClassification: $('#im-class').value, reason: $('#im-reason').value,
      productId: $('#im-product').value, campaignId: $('#im-campaign').value, key: state.key
    })
    dlg.close()
    state.onSaved?.()
  } catch (err) { msg.textContent = explain(err) } finally { btn.disabled = false }
}

export async function openInteractionModal({ lead, preset = {}, onSaved }) {
  if (!dlg) build()
  const $ = (id) => dlg.querySelector(id)
  state = { lead, onSaved, key: newKey() }
  $('#im-sub').textContent = lead.name
  $('#im-msg').textContent = ''
  $('#im-type').value = preset.type || 'call'
  $('#im-when').value = localNow(); $('#im-when').max = localNow()
  $('#im-reason').value = ''; $('#im-notes').value = ''
  $('#im-class').innerHTML = '<option value="">Sin cambio</option>'
  $('#im-product').innerHTML = '<option value="">—</option>'
  $('#im-campaign').innerHTML = '<option value="">—</option>'
  dlg.showModal()
  const settle = (p, fn) => p.then(fn).catch(() => { $('#im-msg').textContent = 'Catálogos no disponibles (¿migración pendiente?).' })
  settle(listClassifications(), (rows) => { $('#im-class').innerHTML = opt(rows.filter((n) => n !== lead.classification), (n) => `<option>${esc(n)}</option>`, 'Sin cambio'); if (preset.classification) $('#im-class').value = preset.classification })
  settle(listProducts(), (rows) => { $('#im-product').innerHTML = opt(rows, (r) => `<option value="${esc(r.id)}">${esc(r.name)}</option>`, '—') })
  settle(listCampaigns(), (rows) => { $('#im-campaign').innerHTML = opt(rows, (r) => `<option value="${esc(r.id)}">${esc(r.name)}</option>`, '—') })
}
