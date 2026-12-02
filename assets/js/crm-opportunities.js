// Expediente comercial: oportunidades por producto (lead_products), cierre y cancelación de ventas.
// Toda escritura pasa por RPC (crm_update_product_stage, crm_register_sale, crm_cancel_sale).
import { supabase, esc, explain, newKey, fmtDate, fmtDateTime, STAGES, OPEN_STAGES, stagePill, money, saleView, isManagerRole,
  listOpportunities, listProductsLite, listSellableProducts, listCampaignsForProduct, listLeadSales,
  updateProductStage, registerSale, cancelSale } from './crm-api.js'

const CURRENCIES = ['MXN', 'USD', 'EUR']

export function dialog(id, title, body) {
  document.getElementById(id)?.remove()
  const d = document.createElement('dialog')
  d.id = id; d.className = 'crm-dialog'; d.setAttribute('aria-labelledby', id + '-t')
  d.innerHTML = `<form method="dialog" novalidate><div class="dlg-head"><div><h2 id="${id}-t">${esc(title)}</h2></div>
    <button type="button" class="ib" data-close aria-label="Cerrar">×</button></div>${body}</form>`
  document.body.appendChild(d)
  d.querySelectorAll('[data-close]').forEach((b) => b.addEventListener('click', () => d.close()))
  d.addEventListener('close', () => d.remove())
  d.showModal()
  return d
}
const localVal = (ts) => { if (!ts) return ''; const d = new Date(ts); return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 16) }
const currencyOptions = (cur) => `<datalist id="cur-list">${CURRENCIES.map((c) => `<option value="${c}">`).join('')}</datalist>`

/* ---------- Oportunidades ---------- */
export async function renderOpportunities(host, ctx) {
  const { lead, onChanged } = ctx
  host.innerHTML = 'Cargando…'
  let rows
  try { rows = await listOpportunities(lead.id) } catch (e) { host.innerHTML = `<p class="hint error-state">${esc(explain(e))}</p>`; return }
  const now = Date.now()
  host.innerHTML = `<div class="sec-actions" style="margin-bottom:10px"><button class="btn" type="button" id="opp-add">Agregar producto de interés</button></div>` +
    (rows.length ? `<div class="tw"><table class="opp-table"><thead><tr><th scope="col">Producto</th><th scope="col">Etapa</th><th scope="col">Próximo seguimiento</th><th scope="col">Valor estimado</th><th scope="col">Actualizado</th><th scope="col"></th></tr></thead><tbody>${rows.map((o) => {
      const overdue = o.next_followup_at && OPEN_STAGES.includes(o.stage) && new Date(o.next_followup_at).getTime() < now
      return `<tr><td><b>${esc(o.products?.name || 'Producto')}</b><span class="client-meta">${esc(o.products?.code || '')}</span></td>
        <td>${stagePill(o.stage)}${o.stage === 'lost' && o.lost_reason ? `<span class="client-meta">${esc(o.lost_reason)}</span>` : ''}</td>
        <td>${o.next_followup_at ? fmtDateTime(o.next_followup_at) : '—'}${overdue ? ' <span class="pill p-bad">Vencido</span>' : ''}</td>
        <td>${o.estimated_value != null ? money(o.estimated_value, o.currency) : '—'}<span class="client-meta">Estimado, no es una venta</span></td>
        <td>${fmtDate(o.updated_at)}</td>
        <td class="actions"><button class="btn" type="button" data-edit="${esc(o.product_id)}">Cambiar etapa</button>${o.stage !== 'won' ? `<button class="btn pri" type="button" data-sell="${esc(o.product_id)}">Cerrar venta</button>` : ''}</td></tr>`;
    }).join('')}</tbody></table></div>` : '<p class="hint">El cliente aún no tiene productos de interés. Agrega uno para dar seguimiento comercial.</p>')

  if (ctx.unassigned) host.querySelectorAll('button').forEach((b) => { b.disabled = true; b.title = 'Asigna un responsable primero'; })
  host.querySelector('#opp-add').addEventListener('click', async () => {
    let prods = []
    try { prods = (await listProductsLite()).filter((p) => p.is_active && !rows.some((r) => r.product_id === p.id)) } catch (e) { alert(explain(e)); return }
    openStageDialog({ lead, products: prods, onSaved: onChanged })
  })
  host.querySelectorAll('[data-edit]').forEach((b) => b.addEventListener('click', () => openStageDialog({ lead, opp: rows.find((r) => r.product_id === b.dataset.edit), onSaved: onChanged })))
  host.querySelectorAll('[data-sell]').forEach((b) => b.addEventListener('click', () => openSaleDialog({ lead, productId: b.dataset.sell, onSaved: onChanged })))
}

function openStageDialog({ lead, opp, products, onSaved }) {
  const editing = !!opp
  const locked = editing && opp.stage === 'won'
  const stages = Object.keys(STAGES).filter((s) => s !== 'won' || (editing && opp.stage === 'won'))
  const d = dialog('stage-dlg', editing ? `Etapa: ${opp.products?.name || 'producto'}` : 'Agregar producto de interés', `
    <div class="form">
      ${editing ? '' : `<div class="field full"><label for="sd-prod">Producto</label><select id="sd-prod"><option value="">Selecciona producto</option>${(products || []).map((p) => `<option value="${esc(p.id)}">${esc(p.name)}</option>`).join('')}</select></div>`}
      <div class="field"><label for="sd-stage">Etapa comercial</label><select id="sd-stage" ${locked ? 'disabled' : ''}>${stages.map((s) => `<option value="${s}" ${(opp?.stage || 'new') === s ? 'selected' : ''} ${s === 'won' ? 'disabled' : ''}>${esc(STAGES[s])}</option>`).join('')}</select>
        <p class="hint">“Venta ganada” solo se obtiene al registrar una venta.</p></div>
      <div class="field"><label for="sd-next">Próximo seguimiento</label><input id="sd-next" type="datetime-local" value="${localVal(opp?.next_followup_at)}"></div>
      <div class="field"><label for="sd-val">Valor estimado</label><input id="sd-val" type="number" min="0" step="0.01" value="${opp?.estimated_value ?? ''}"></div>
      <div class="field"><label for="sd-cur">Moneda</label><input id="sd-cur" list="cur-list" maxlength="3" value="${esc(opp?.currency || '')}" style="text-transform:uppercase">${currencyOptions()}</div>
      <div class="field full"><label for="sd-reason">Motivo del cambio (obligatorio)</label><input id="sd-reason" maxlength="300" ${locked ? 'disabled' : ''}></div>
    </div>
    ${locked ? '<p class="hint">Esta oportunidad tiene una venta confirmada; la etapa no puede modificarse manualmente.</p>' : ''}
    <p class="dlg-msg" role="alert" id="sd-msg"></p>
    <div class="row" style="justify-content:flex-end;margin-top:14px"><button type="button" class="btn" data-close>Cancelar</button><button type="submit" class="btn pri" id="sd-save" ${locked ? 'disabled' : ''}>Guardar</button></div>`)
  const $ = (s) => d.querySelector(s)
  d.querySelector('form').addEventListener('submit', async (ev) => {
    ev.preventDefault()
    const msg = $('#sd-msg'); msg.textContent = ''
    const productId = editing ? opp.product_id : $('#sd-prod').value
    const stage = $('#sd-stage').value, reason = $('#sd-reason').value.trim()
    if (!productId) { msg.textContent = 'Selecciona un producto.'; return }
    if (stage === 'won') { msg.textContent = 'La venta ganada se obtiene al registrar una venta.'; return }
    if (!reason) { msg.textContent = 'El motivo es obligatorio.'; return }
    const nextRaw = $('#sd-next').value
    const nextFollowupAt = !nextRaw ? null : (editing && nextRaw === localVal(opp.next_followup_at) ? opp.next_followup_at : new Date(nextRaw).toISOString())
    const val = $('#sd-val').value
    const estimatedValue = val === '' ? null : Number(val)
    if (estimatedValue !== null && !(estimatedValue >= 0)) { msg.textContent = 'El valor estimado no es válido.'; return }
    const currency = $('#sd-cur').value.trim().toUpperCase() || null
    if (estimatedValue !== null && !currency) { msg.textContent = 'Indica la moneda del valor estimado.'; return }
    const btn = $('#sd-save'); btn.disabled = true
    try {
      await updateProductStage({ leadId: lead.id, productId, stage, reason, nextFollowupAt, estimatedValue, currency })
      d.close(); onSaved?.()
    } catch (e) { msg.textContent = explain(e); btn.disabled = false }
  })
}

/* ---------- Registro de venta ---------- */
export async function openSaleDialog({ lead, productId, onSaved }) {
  let products
  try { products = await listSellableProducts() } catch (e) { alert(explain(e)); return }
  if (!products.length) { alert('No hay productos disponibles para venta.'); return }
  const d = dialog('sale-dlg', 'Registrar cierre de venta', `
    <p class="hint">Cliente: <b>${esc(lead.name)}</b></p>
    <div class="form">
      <div class="field"><label for="sl-prod">Producto disponible</label><select id="sl-prod"><option value="">Selecciona producto</option>${products.map((p) => `<option value="${esc(p.id)}" ${p.id === productId ? 'selected' : ''}>${esc(p.name)}</option>`).join('')}</select></div>
      <div class="field"><label for="sl-camp">Campaña compatible (opcional)</label><select id="sl-camp"><option value="">Sin campaña</option></select></div>
      <div class="field"><label for="sl-qty">Cantidad</label><input id="sl-qty" type="number" min="1" step="1" value="1"></div>
      <div class="field"><label for="sl-price">Precio unitario</label><input id="sl-price" type="number" min="0" step="0.01"></div>
      <div class="field"><label for="sl-cur">Moneda</label><input id="sl-cur" list="cur-list" maxlength="3" style="text-transform:uppercase">${currencyOptions()}</div>
      <div class="field"><label>Total (vista previa)</label><output id="sl-total" class="sale-total">—</output><p class="hint">El importe definitivo lo calcula el sistema.</p></div>
      <div class="field full"><label for="sl-notes">Observaciones</label><textarea id="sl-notes" rows="3"></textarea></div>
    </div>
    <p class="dlg-msg" role="alert" id="sl-msg"></p>
    <div class="row" style="justify-content:flex-end;margin-top:14px"><button type="button" class="btn" data-close>Cancelar</button><button type="submit" class="btn pri" id="sl-save">Registrar venta</button></div>`)
  const $ = (s) => d.querySelector(s)
  const total = () => { const q = Number($('#sl-qty').value), p = Number($('#sl-price').value); $('#sl-total').textContent = q > 0 && $('#sl-price').value !== '' ? money(q * p, $('#sl-cur').value.toUpperCase() || undefined) : '—' }
  async function onProduct() {
    const p = products.find((x) => x.id === $('#sl-prod').value)
    if (p) { if (p.price != null) $('#sl-price').value = p.price; if (p.currency) $('#sl-cur').value = p.currency }
    $('#sl-camp').innerHTML = '<option value="">Sin campaña</option>'
    if (p) { try { (await listCampaignsForProduct(p.id)).forEach((c) => $('#sl-camp').insertAdjacentHTML('beforeend', `<option value="${esc(c.id)}">${esc(c.name)}</option>`)) } catch { /* campañas opcionales */ } }
    total()
  }
  $('#sl-prod').addEventListener('change', onProduct)
  ;['#sl-qty', '#sl-price', '#sl-cur'].forEach((s) => $(s).addEventListener('input', total))
  onProduct()

  // Un UUID por intento lógico: se reutiliza en reintentos idénticos y cambia si cambian los datos.
  let key = null, sig = null
  d.querySelector('form').addEventListener('submit', async (ev) => {
    ev.preventDefault()
    const msg = $('#sl-msg'), btn = $('#sl-save'); msg.textContent = ''
    if (btn.disabled) return
    const a = { leadId: lead.id, productId: $('#sl-prod').value, quantity: Number($('#sl-qty').value), unitPrice: Number($('#sl-price').value),
      currency: $('#sl-cur').value.trim().toUpperCase(), campaignId: $('#sl-camp').value || null, notes: $('#sl-notes').value.trim() || null }
    if (!a.productId) { msg.textContent = 'Selecciona un producto.'; return }
    if (!(Number.isInteger(a.quantity) && a.quantity > 0)) { msg.textContent = 'La cantidad debe ser un entero mayor que cero.'; return }
    if ($('#sl-price').value === '' || !(a.unitPrice >= 0)) { msg.textContent = 'Indica un precio unitario válido.'; return }
    if (!a.currency) { msg.textContent = 'Indica la moneda.'; return }
    const s = JSON.stringify([a.productId, a.quantity, a.unitPrice, a.currency, a.campaignId, a.notes])
    if (s !== sig || !key) { sig = s; key = newKey() }
    a.key = key
    btn.disabled = true; btn.textContent = 'Registrando…'
    try {
      const res = await registerSale(a)
      const id = typeof res === 'string' ? res : (res?.id || res?.sale_id || (Array.isArray(res) ? res[0]?.id : null))
      let final = null
      if (id) { const { data } = await supabase.from('sales').select('total_amount,currency').eq('id', id).maybeSingle(); final = data }
      d.close()
      sessionStorage.setItem('crm-flash', final ? `Venta registrada. Total confirmado: ${money(final.total_amount, final.currency)}.` : 'Venta registrada.')
      onSaved?.()
    } catch (e) { msg.textContent = explain(e); btn.disabled = false; btn.textContent = 'Registrar venta' }
  })
}

/* ---------- Ventas del expediente ---------- */
export async function renderSales(host, ctx) {
  const { lead, role, name, onChanged } = ctx
  host.innerHTML = 'Cargando…'
  let rows
  try { rows = (await listLeadSales(lead.id)).map((r) => ({ raw: r, ...saleView(r) })) } catch (e) { host.innerHTML = `<p class="hint error-state">${esc(explain(e))}</p>`; return }
  const confirmed = rows.filter((r) => !r.cancelled)
  const byCur = {}; confirmed.forEach((r) => { byCur[r.currency || '—'] = (byCur[r.currency || '—'] || 0) + Number(r.amount || 0) })
  const manager = isManagerRole(role)
  host.innerHTML = `<div class="sec-actions" style="margin-bottom:10px"><button class="btn pri" type="button" id="sale-new">Registrar venta</button></div>` +
    (rows.length ? `<p class="hint">Confirmadas: <b>${confirmed.length}</b> · Importe confirmado (excluye canceladas): <b>${Object.keys(byCur).length ? Object.entries(byCur).map(([c, v]) => money(v, c === '—' ? undefined : c)).join(' · ') : '—'}</b>. Una venta confirmada no implica cobro recibido.</p>
    <div class="tw"><table class="sales-table"><thead><tr><th scope="col">Fecha</th><th scope="col">Producto</th><th scope="col">Cant. × precio</th><th scope="col">Total</th><th scope="col">Vendedor / Registró</th><th scope="col">Estado</th></tr></thead><tbody>${rows.map((r) => `<tr class="${r.cancelled ? 'sale-cancelled' : ''}">
      <td>${fmtDate(r.soldAt)}</td><td><b>${esc(r.product || '—')}</b>${r.campaign ? `<span class="client-meta">Campaña: ${esc(r.campaign)}</span>` : ''}${r.notes ? `<span class="client-meta">${esc(r.notes)}</span>` : ''}</td>
      <td>${esc(r.quantity ?? '—')} × ${r.unit != null ? money(r.unit, r.currency) : '—'}</td><td><b>${money(r.amount, r.currency)}</b></td>
      <td><span class="client-meta">Vendedor: ${esc(r.seller ? name(r.seller) : '—')}</span><span class="client-meta">Registró: ${esc(r.registeredBy ? name(r.registeredBy) : '—')}</span></td>
      <td>${r.cancelled ? `<span class="pill p-bad">Cancelada</span><span class="client-meta">${r.cancelledAt ? fmtDateTime(r.cancelledAt) : ''}${r.cancelledBy ? ' · por ' + esc(name(r.cancelledBy)) : ''}</span><span class="client-meta">Motivo: ${esc(r.cancelReason || '—')}</span><span class="client-meta">Importe original: ${money(r.amount, r.currency)}</span>`
        : `<span class="pill p-good">Confirmada</span>${manager ? `<br><button class="btn sm" type="button" data-cancel="${esc(r.id)}">Cancelar venta</button>` : ''}`}</td></tr>`).join('')}</tbody></table></div>` : '<p class="hint">Sin ventas registradas.</p>')
  if (ctx.unassigned) host.querySelectorAll('button').forEach((b) => { b.disabled = true; b.title = 'Asigna un responsable primero'; })
  host.querySelector('#sale-new').addEventListener('click', () => openSaleDialog({ lead, onSaved: onChanged }))
  host.querySelectorAll('[data-cancel]').forEach((b) => b.addEventListener('click', () => openCancelDialog(rows.find((r) => r.id === b.dataset.cancel), onChanged)))
}

function openCancelDialog(sale, onSaved) {
  if (!sale) return
  const d = dialog('cancel-dlg', 'Cancelar venta', `
    <p>Se cancelará la venta de <b>${esc(sale.product || 'producto')}</b> por <b>${money(sale.amount, sale.currency)}</b>. La venta permanece en el historial y deja de contar como confirmada.</p>
    <div class="field"><label for="cn-reason">Motivo de cancelación (obligatorio)</label><input id="cn-reason" maxlength="300"></div>
    <label style="display:flex;gap:8px;align-items:center;margin-top:10px"><input type="checkbox" id="cn-ok"> Confirmo la cancelación</label>
    <p class="dlg-msg" role="alert" id="cn-msg"></p>
    <div class="row" style="justify-content:flex-end;margin-top:14px"><button type="button" class="btn" data-close>Volver</button><button type="submit" class="btn pri" id="cn-save">Cancelar venta</button></div>`)
  const $ = (s) => d.querySelector(s)
  d.querySelector('form').addEventListener('submit', async (ev) => {
    ev.preventDefault()
    const reason = $('#cn-reason').value.trim(), msg = $('#cn-msg'); msg.textContent = ''
    if (!reason) { msg.textContent = 'El motivo es obligatorio.'; return }
    if (!$('#cn-ok').checked) { msg.textContent = 'Marca la confirmación para continuar.'; return }
    const btn = $('#cn-save'); btn.disabled = true
    try { await cancelSale(sale.id, reason); d.close(); sessionStorage.setItem('crm-flash', 'Venta cancelada.'); onSaved?.() }
    catch (e) { msg.textContent = explain(e); btn.disabled = false }
  })
}
