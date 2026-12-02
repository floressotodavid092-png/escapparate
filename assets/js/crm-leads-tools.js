// Importación masiva (Excel/CSV, procesado localmente), asignación individual/masiva y autoasignación de clientes.
// Toda escritura va por RPC (crm_import_leads, crm_assign_lead, crm_assign_leads_bulk, crm_claim_lead).
import { esc, explain, friendly, newKey, listProductsLite, listCampaigns, listSellers, importLeads, assignLead, assignLeadsBulk, claimLead } from './crm-api.js'
import { dialog } from './crm-opportunities.js'

const MAX = 500
const FIELDS = [
  ['name', 'Nombre *', ['nombre', 'name', 'cliente', 'nombre completo', 'contacto', 'full name']],
  ['company', 'Empresa', ['empresa', 'company', 'compania', 'organizacion']],
  ['email', 'Correo', ['correo', 'email', 'e-mail', 'correo electronico', 'mail']],
  ['phone', 'Teléfono', ['telefono', 'tel', 'celular', 'movil', 'whatsapp', 'phone', 'numero', 'telefono celular']],
  ['acquisition_channel', 'Canal de adquisición', ['canal', 'canal de adquisicion', 'canal adquisicion', 'acquisition channel', 'channel', 'medio']],
  ['notes', 'Notas', ['notas', 'observaciones', 'comentarios', 'notes']],
  ['source', 'Tipo (nuevo / referido)', ['source', 'tipo', 'tipo de cliente']],
  ['product', 'Producto (nombre, código o UUID)', ['producto', 'product']],
  ['campaign', 'Campaña (nombre o UUID)', ['campana', 'campaign']]
]
const norm = (s) => String(s ?? '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim()
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

/* ---------- Lectura de archivos ---------- */
function parseCsv(text) {
  text = text.replace(/^﻿/, '')
  const first = text.split(/\r?\n/, 1)[0] || ''
  const d = [';', '\t', ','].map((c) => [c, first.split(c).length]).sort((a, b) => b[1] - a[1])[0][0]
  const rows = []; let row = [], cell = '', q = false
  for (let i = 0; i < text.length; i++) {
    const c = text[i]
    if (q) { if (c === '"') { if (text[i + 1] === '"') { cell += '"'; i++ } else q = false } else cell += c }
    else if (c === '"') q = true
    else if (c === d) { row.push(cell); cell = '' }
    else if (c === '\n' || c === '\r') { if (c === '\r' && text[i + 1] === '\n') i++; row.push(cell); rows.push(row); row = []; cell = '' }
    else cell += c
  }
  if (cell !== '' || row.length) { row.push(cell); rows.push(row) }
  return rows
}
const cellText = (v) => {
  if (v === null || v === undefined) return ''
  if (v instanceof Date) return v.toISOString().slice(0, 10)
  if (typeof v === 'number') return Number.isInteger(v) ? v.toLocaleString('fullwide', { useGrouping: false }) : String(v)
  return String(v).trim()
}
async function readFile(file) {
  if (file.size > 10 * 1024 * 1024) throw new Error('El archivo supera 10 MB.')
  const ext = file.name.split('.').pop().toLowerCase()
  if (ext === 'csv') return [{ name: 'CSV', rows: parseCsv(await file.text()) }]
  if (ext !== 'xlsx') throw new Error('Formato no admitido. Usa .xlsx o .csv.')
  const { default: readXlsx } = await import('read-excel-file/universal')
  const sheets = await readXlsx(file)
  return sheets.map((s) => ({ name: s.sheet, rows: s.data }))
}

/* ---------- Validación ---------- */
function buildRows(sheet, map, gProduct, gCampaign, prodIdx, campIdx) {
  const body = sheet.rows.slice(1).filter((r) => r.some((c) => cellText(c) !== ''))
  const seen = new Map()
  return body.map((r, i) => {
    const get = (f) => (map[f] >= 0 ? cellText(r[map[f]]) : '')
    const o = {}, errs = []
    const name = get('name'); if (!name) errs.push('Falta el nombre'); else o.name = name
    for (const f of ['company', 'email', 'phone', 'acquisition_channel', 'notes']) { const v = get(f); if (v) o[f] = v }
    if (o.email) { o.email = o.email.toLowerCase(); if (!EMAIL.test(o.email)) errs.push('Correo no válido') }
    const src = norm(get('source'))
    if (src) { const s = { new: 'new', nuevo: 'new', referred: 'referred', referido: 'referred' }[src]; if (s) o.source = s; else errs.push('Tipo no válido (new o referred)') }
    const resolve = (f, idx, label, general) => {
      const v = get(f)
      if (!v) { if (general) o[f === 'product' ? 'product_id' : 'campaign_id'] = general; return }
      const id = UUID.test(v) && idx.byId.has(v.toLowerCase()) ? v.toLowerCase() : idx.byKey.get(norm(v))
      if (id) o[f === 'product' ? 'product_id' : 'campaign_id'] = id; else errs.push(`${label} no reconocido: ${v}`)
    }
    resolve('product', prodIdx, 'Producto', gProduct); resolve('campaign', campIdx, 'Campaña', gCampaign)
    const key = o.email || (o.phone && o.phone.replace(/\D/g, '').length >= 7 ? o.phone.replace(/\D/g, '') : null)
    let dup = false
    if (key && !errs.length) { dup = seen.has(key); if (!dup) seen.set(key, i + 2) }
    return { line: i + 2, o, errs, dup }
  })
}
const indexOf = (list, extra) => {
  const byId = new Set(list.map((x) => x.id)), byKey = new Map()
  list.forEach((x) => { byKey.set(norm(x.name), x.id); if (extra && x[extra]) byKey.set(norm(x[extra]), x.id) })
  return { byId, byKey }
}
// Neutraliza inyección de fórmulas en Excel/Sheets: prefija con apóstrofo las celdas que empiezan con = + - @ tab o CR.
const csvCell = (v) => { let s = String(v ?? ''); if (/^[=+\-@\t\r]/.test(s)) s = "'" + s; return `"${s.replace(/"/g, '""')}"` }
function download(name, rows) {
  const blob = new Blob(['﻿' + rows.map((r) => r.map(csvCell).join(';')).join('\r\n')], { type: 'text/csv;charset=utf-8;' })
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = name; a.click(); URL.revokeObjectURL(a.href)
}

/* ---------- Asistente de importación ---------- */
export async function openImportDialog({ onDone }) {
  let products = [], campaigns = [], catErr = null
  try { [products, campaigns] = await Promise.all([listProductsLite().then((p) => p.filter((x) => x.is_active)), listCampaigns()]) } catch (e) { catErr = explain(e) }
  const prodIdx = indexOf(products, 'code'), campIdx = indexOf(campaigns)
  const st = { step: 1, sheets: [], sheet: 0, map: {}, gProduct: '', gCampaign: '', rows: [], batches: null, busy: false, localInvalid: [], results: [], fileName: '' }
  const d = dialog('imp-dlg', 'Importar clientes', '<div id="imp-body"></div>')
  d.style.width = 'min(860px,95vw)'
  d.querySelector('form').addEventListener('submit', (e) => e.preventDefault())
  const body = d.querySelector('#imp-body')
  const guard = (e) => { if (st.busy) e.preventDefault() }
  d.addEventListener('cancel', guard)
  const hb = d.querySelector('.dlg-head [data-close]'), nb = hb.cloneNode(true)
  hb.replaceWith(nb); nb.addEventListener('click', () => { if (!st.busy) d.close() })

  const steps = () => `<ol class="steps">${['Archivo', 'Columnas', 'Vista previa', 'Importar'].map((t, i) => `<li class="${i + 1 === st.step ? 'on' : i + 1 < st.step ? 'done' : ''}">${i + 1}. ${t}</li>`).join('')}</ol>`
  const nav = (back, next, nextLabel) => `<div class="row" style="justify-content:space-between;margin-top:14px"><span>${back ? '<button type="button" class="btn" id="imp-back">Atrás</button>' : ''}</span><span class="row"><button type="button" class="btn" data-close ${st.busy ? 'disabled' : ''}>Cerrar</button>${next ? `<button type="button" class="btn pri" id="imp-next">${nextLabel}</button>` : ''}</span></div>`
  const rebind = () => d.querySelectorAll('[data-close]').forEach((b) => b.addEventListener('click', () => { if (!st.busy) d.close() }))

  function autoMap(header) {
    const h = header.map(norm)
    FIELDS.forEach(([f, , al]) => { const i = h.findIndex((x) => al.includes(x)); st.map[f] = i })
  }

  function render() {
    if (st.step === 1) {
      body.innerHTML = `${steps()}<p class="hint">Archivos .xlsx o .csv. Se procesan en tu navegador; el archivo no se sube a ningún servidor y las fórmulas no se ejecutan. Máximo ${MAX} registros por lote (se divide automáticamente).</p>
        ${catErr ? `<p class="hint error-state">No se pudo cargar productos/campañas: ${esc(catErr)}</p>` : ''}
        <div class="field"><label for="imp-file">Archivo</label><input id="imp-file" type="file" accept=".xlsx,.csv"></div>
        ${st.sheets.length > 1 ? `<div class="field"><label for="imp-sheet">Hoja</label><select id="imp-sheet">${st.sheets.map((s, i) => `<option value="${i}" ${i === st.sheet ? 'selected' : ''}>${esc(s.name)}</option>`).join('')}</select></div>` : ''}
        ${st.sheets.length ? `<p class="hint">Archivo: <b>${esc(st.fileName)}</b> · ${st.sheets[st.sheet].rows.length - 1 > 0 ? st.sheets[st.sheet].rows.length - 1 : 0} filas en la hoja.</p>` : ''}
        <p><a href="#" id="imp-tpl">Descargar plantilla CSV</a></p><p class="dlg-msg" id="imp-msg" role="alert"></p>${nav(false, st.sheets.length, 'Siguiente')}`
      body.querySelector('#imp-file').addEventListener('change', async (e) => {
        const f = e.target.files[0]; if (!f) return
        const m = body.querySelector('#imp-msg'); m.textContent = 'Leyendo archivo…'
        try {
          const sheets = (await readFile(f)).filter((s) => s.rows.length > 1)
          if (!sheets.length) throw new Error('El archivo no contiene filas de datos.')
          Object.assign(st, { sheets, sheet: 0, fileName: f.name }); autoMap(sheets[0].rows[0].map(cellText)); render()
        } catch (err) { st.sheets = []; render(); body.querySelector('#imp-msg').textContent = err.message || 'No se pudo leer el archivo.' }
      })
      body.querySelector('#imp-sheet')?.addEventListener('change', (e) => { st.sheet = Number(e.target.value); autoMap(st.sheets[st.sheet].rows[0].map(cellText)); render() })
      body.querySelector('#imp-tpl').addEventListener('click', (e) => { e.preventDefault(); download('plantilla-clientes.csv', [FIELDS.map((f) => f[1].replace(' *', ''))]) })
      body.querySelector('#imp-next')?.addEventListener('click', () => { st.step = 2; render() })
    } else if (st.step === 2) {
      const head = st.sheets[st.sheet].rows[0].map(cellText)
      const opts = (sel) => `<option value="-1">— No usar —</option>${head.map((h, i) => `<option value="${i}" ${i === sel ? 'selected' : ''}>${esc(h || 'Columna ' + (i + 1))}</option>`).join('')}`
      body.innerHTML = `${steps()}<div class="form">${FIELDS.map(([f, l]) => `<div class="field"><label for="m-${f}">${l}</label><select id="m-${f}" data-f="${f}">${opts(st.map[f])}</select></div>`).join('')}
        <div class="field"><label for="g-prod">Producto general (si la fila no lo indica)</label><select id="g-prod"><option value="">Sin producto</option>${products.map((p) => `<option value="${esc(p.id)}" ${p.id === st.gProduct ? 'selected' : ''}>${esc(p.name)}</option>`).join('')}</select></div>
        <div class="field"><label for="g-camp">Campaña general (si la fila no la indica)</label><select id="g-camp"><option value="">Sin campaña</option>${campaigns.map((p) => `<option value="${esc(p.id)}" ${p.id === st.gCampaign ? 'selected' : ''}>${esc(p.name)}</option>`).join('')}</select></div></div>
        <p class="hint">Los teléfonos se leen como texto. Los productos y campañas se vinculan solo con los existentes; no se crean nuevos.</p><p class="dlg-msg" id="imp-msg" role="alert"></p>${nav(true, true, 'Vista previa')}`
      body.querySelectorAll('select[data-f]').forEach((s) => s.addEventListener('change', () => { st.map[s.dataset.f] = Number(s.value) }))
      body.querySelector('#g-prod').addEventListener('change', (e) => { st.gProduct = e.target.value })
      body.querySelector('#g-camp').addEventListener('change', (e) => { st.gCampaign = e.target.value })
      body.querySelector('#imp-back').addEventListener('click', () => { st.step = 1; render() })
      body.querySelector('#imp-next').addEventListener('click', () => {
        if (st.map.name < 0 || st.map.name === undefined) { body.querySelector('#imp-msg').textContent = 'Indica la columna del nombre (obligatoria).'; return }
        st.rows = buildRows(st.sheets[st.sheet], st.map, st.gProduct, st.gCampaign, prodIdx, campIdx); st.batches = null; st.results = []; st.step = 3; render()
      })
    } else if (st.step === 3) {
      const ok = st.rows.filter((r) => !r.errs.length), bad = st.rows.filter((r) => r.errs.length), dup = ok.filter((r) => r.dup)
      const pn = (id) => products.find((p) => p.id === id)?.name || '—', cn = (id) => campaigns.find((p) => p.id === id)?.name || '—'
      body.innerHTML = `${steps()}<div class="kpi-grid" style="grid-template-columns:repeat(auto-fit,minmax(150px,1fr))">
        <article class="kpi-card"><div class="kh">Total de filas</div><div class="kv">${st.rows.length}</div></article>
        <article class="kpi-card"><div class="kh">Válidos</div><div class="kv">${ok.length}</div></article>
        <article class="kpi-card"><div class="kh">Inválidos</div><div class="kv">${bad.length}</div></article>
        <article class="kpi-card"><div class="kh">Repetidos en el archivo</div><div class="kv">${dup.length}</div></article></div>
        <p class="hint">Responsable: <b>Sin asignar</b>. Los duplicados contra la base de datos se informarán solo después de importar (no están verificados).</p>
        <div class="tw" style="max-height:260px;overflow:auto"><table><thead><tr><th>Fila</th><th>Nombre</th><th>Correo</th><th>Teléfono</th><th>Producto</th><th>Campaña</th><th>Estado</th></tr></thead><tbody>${st.rows.slice(0, 50).map((r) => `<tr><td>${r.line}</td><td>${esc(r.o.name || '—')}</td><td>${esc(r.o.email || '—')}</td><td>${esc(r.o.phone || '—')}</td><td>${esc(r.o.product_id ? pn(r.o.product_id) : '—')}</td><td>${esc(r.o.campaign_id ? cn(r.o.campaign_id) : '—')}</td>
          <td>${r.errs.length ? `<span class="pill p-bad" title="${esc(r.errs.join('; '))}">${esc(r.errs[0])}</span>` : r.dup ? '<span class="pill p-warn">Repetido en archivo</span>' : '<span class="pill p-good">Válido</span>'}</td></tr>`).join('')}</tbody></table></div>
        ${st.rows.length > 50 ? `<p class="hint">Se muestran las primeras 50 filas.</p>` : ''}${ok.length ? '' : '<p class="dlg-msg">No hay registros válidos para importar.</p>'}
        ${nav(true, ok.length > 0, `Importar ${ok.length} registros`)}`
      body.querySelector('#imp-back').addEventListener('click', () => { st.step = 2; render() })
      body.querySelector('#imp-next')?.addEventListener('click', () => { st.step = 4; st.localInvalid = bad; run() })
    } else {
      const done = st.batches?.every((b) => b.res || b.reconcile), failed = st.batches?.filter((b) => b.err && !b.reconcile), recon = st.batches?.filter((b) => b.reconcile)
      const T = { total: 0, imported: 0, duplicates: 0, invalid: 0 }
      st.batches?.forEach((b) => { if (b.res) for (const k in T) T[k] += Number(b.res[k]) || 0 })
      const prog = st.batches ? st.batches.filter((b) => b.res).length : 0
      body.innerHTML = `${steps()}<p><b>${st.busy ? 'Importando…' : done ? 'Importación finalizada' : 'Importación incompleta'}</b> — lotes procesados ${prog}/${st.batches?.length || 0}</p>
        <progress max="${st.batches?.length || 1}" value="${prog}" style="width:100%"></progress>
        <div class="kpi-grid" style="grid-template-columns:repeat(auto-fit,minmax(140px,1fr));margin-top:12px">${Object.entries({ Total: T.total, Importados: T.imported, Duplicados: T.duplicates, Inválidos: T.invalid + st.localInvalid.length }).map(([l, v]) => `<article class="kpi-card"><div class="kh">${l}</div><div class="kv">${v}</div></article>`).join('')}</div>
        ${st.localInvalid.length ? `<p class="hint">${st.localInvalid.length} filas se excluyeron por validación local (incluidas en inválidos).</p>` : ''}
        ${failed?.length ? `<p class="dlg-msg" role="alert">${failed.map((b) => `Lote ${b.n}: ${esc(b.err)}`).join('<br>')}</p>` : ''}
        ${recon?.length ? `<p class="dlg-msg" role="alert">${recon.map((b) => `Lote ${b.n} (${b.rows.length} filas): fue procesado previamente. No se contabiliza como importado; requiere reconciliar sus resultados en el listado de clientes.`).join('<br>')}</p>` : ''}
        <p class="hint">Lotes: ${(st.batches || []).map((b) => `${b.n}=${b.id.slice(0, 8)}`).join(', ')}</p>
        <div class="row" style="justify-content:space-between;margin-top:14px"><span class="row">${!st.busy && failed?.length ? '<button type="button" class="btn pri" id="imp-retry">Reintentar lotes fallidos</button>' : ''}<button type="button" class="btn" id="imp-report" ${st.busy ? 'disabled' : ''}>Descargar rechazados</button></span><button type="button" class="btn" data-close ${st.busy ? 'disabled' : ''}>Cerrar</button></div>`
      body.querySelector('#imp-retry')?.addEventListener('click', run)
      body.querySelector('#imp-report').addEventListener('click', report)
    }
    rebind()
  }

  async function run() {
    if (st.busy) return
    st.busy = true
    if (!st.batches) { // los UUID de lote se generan una sola vez y se conservan para reintentos
      const ok = st.rows.filter((r) => !r.errs.length)
      st.batches = []
      for (let i = 0; i < ok.length; i += MAX) st.batches.push({ n: st.batches.length + 1, id: newKey(), rows: ok.slice(i, i + MAX), res: null, err: null })
    }
    render()
    for (const b of st.batches) {
      if (b.res || b.reconcile) continue
      try {
        let r = await importLeads(b.rows.map((x) => x.o), b.id); if (Array.isArray(r)) r = r[0]
        if (!r || typeof r !== 'object') throw new Error('invalid_import_data')
        b.res = r; b.err = null
      } catch (e) {
        if (e?.message === 'import_batch_already_processed') { b.reconcile = true; b.err = explain(e) } // no se reenvía con otro UUID
        else b.err = explain(e)
      }
      render()
    }
    st.busy = false; render(); onDone?.()
  }

  function report() {
    const ST = { duplicate: 'Duplicado', invalid: 'Inválido' }
    const out = [['Fila en el archivo', 'Nombre', 'Estado', 'Motivo', 'Origen']]
    st.localInvalid.forEach((r) => out.push([r.line, r.o.name || '', 'Inválido', r.errs.join('; '), 'Validación local']))
    st.batches?.forEach((b) => {
      // details.row es 1-based dentro del lote enviado; se traduce a la fila original del archivo.
      if (Array.isArray(b.res?.details)) b.res.details.forEach((x) => out.push([b.rows[Number(x.row) - 1]?.line ?? `lote ${b.n}, fila ${x.row}`, x.name ?? b.rows[Number(x.row) - 1]?.o.name ?? '', ST[x.status] || x.status || '', friendly(x.reason), `Lote ${b.n}`]))
      if (b.reconcile) out.push(['', '', 'Pendiente de reconciliar', `Lote ${b.n} (${b.rows.length} filas) procesado previamente`, `Lote ${b.n}`])
      else if (b.err) out.push(['', '', 'No procesado', b.err, `Lote ${b.n}`])
    })
    if (out.length === 1) out.push(['', '', '', 'Sin registros rechazados', ''])
    download('rechazados-importacion.csv', out)
  }
  render()
}

/* ---------- Asignación ---------- */
export async function openAssignDialog({ ids, onDone }) {
  let sellers = []
  try { sellers = await listSellers() } catch (e) { alert(explain(e)); return }
  if (ids.length > MAX) { alert(`Máximo ${MAX} clientes por operación.`); return }
  const d = dialog('asg-dlg', ids.length > 1 ? `Asignar ${ids.length} clientes` : 'Asignar cliente', `
    <div class="field"><label for="as-sel">Vendedor</label><select id="as-sel"><option value="">Selecciona vendedor</option>${sellers.map((s) => `<option value="${esc(s.id)}">${esc(s.nombre)}</option>`).join('')}</select></div>
    <div class="field" style="margin-top:10px"><label for="as-reason">Motivo (obligatorio)</label><input id="as-reason" maxlength="300"></div>
    ${sellers.length ? '' : '<p class="hint">No hay vendedores activos disponibles.</p>'}
    <p class="dlg-msg" id="as-msg" role="alert"></p>
    <div class="row" style="justify-content:flex-end;margin-top:14px"><button type="button" class="btn" data-close>Cancelar</button><button type="submit" class="btn pri" id="as-save">Asignar</button></div>`)
  const $ = (s) => d.querySelector(s)
  d.querySelector('form').addEventListener('submit', async (ev) => {
    ev.preventDefault()
    const sel = $('#as-sel').value, reason = $('#as-reason').value.trim()
    if (!sel) { $('#as-msg').textContent = 'Elige un vendedor.'; return }
    if (!reason) { $('#as-msg').textContent = 'El motivo es obligatorio.'; return }
    const btn = $('#as-save'); btn.disabled = true
    try {
      if (ids.length === 1) await assignLead(ids[0], sel, reason, newKey()); else await assignLeadsBulk(ids, sel, reason)
      d.close(); onDone?.(`${ids.length === 1 ? 'Cliente asignado' : ids.length + ' clientes asignados'}.`)
    } catch (e) { $('#as-msg').textContent = explain(e); btn.disabled = false }
  })
}

/** Autoasignación con confirmación. onDone siempre se invoca para refrescar ambas bandejas (también tras un error). */
export async function claimFlow(lead, onDone) {
  if (!confirm(`¿Tomar a “${lead.name}” como tu cliente? Pasará a tu cartera.`)) return
  try { await claimLead(lead.id); onDone?.('Cliente asignado a tu cartera.') }
  catch (e) { onDone?.(null, `${explain(e)} Si otro vendedor lo tomó, la lista ya se actualizó.`) }
}
