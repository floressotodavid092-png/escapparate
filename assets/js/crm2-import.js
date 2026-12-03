// Asistente de importación inteligente: lee Excel (.xlsx/.xlsm, sin ejecutar macros) o CSV en el navegador,
// homologa columnas automáticamente y delega validación, deduplicación e idempotencia al servidor.
import { rpc, esc, dialog, explain, download, flash, options, fmtDateTime } from './crm2.js'
import { detectHeader, mapRows, parseCsv, issuesToCsv } from './crm2-mapper.js'

const SEV = { error: 'p-bad', warning: 'p-warn', info: 'p-mute' }
const STATUS = { staged: 'En preparación', valid: 'Válida', warning: 'Con advertencias', error: 'Con error', conflict: 'Conflicto', skipped: 'Ya importada', committed: 'Importada' }

async function readFileRows(file) {
  const ext = file.name.split('.').pop().toLowerCase()
  if (ext === 'csv') return [{ name: 'CSV', rows: parseCsv(await file.text()) }]
  if (!['xlsx', 'xlsm'].includes(ext)) throw new Error('Formato no admitido. Usa .xlsx, .xlsm o .csv.')
  const { default: readXlsx } = await import('read-excel-file/universal')   // solo datos; las macros nunca se ejecutan
  return (await readXlsx(file)).map((s) => ({ name: s.sheet, rows: s.data }))
}
async function sha256(file) {
  const buf = await file.arrayBuffer()
  return [...new Uint8Array(await crypto.subtle.digest('SHA-256', buf))].map((b) => b.toString(16).padStart(2, '0')).join('')
}

export function openImportDialog({ projects, defaultProject, onDone }) {
  const st = { file: null, det: null, rows: [], batch: null, hash: null, page: 1, status: '', busy: false }
  const d = dialog('Importación inteligente', '', { wide: true })
  const body = d.body
  const view = {}

  function step1() {
    body.innerHTML = `<p class="hint">Excel (.xlsx/.xlsm) o CSV. Se lee en tu navegador, las macros y fórmulas no se ejecutan, y las columnas se reconocen automáticamente (incluido el Excel Maestro de 83 columnas). No necesitas mapear columnas ni elegir un producto.</p>
      <div class="field"><label for="imp-proj">Proyecto destino</label><select id="imp-proj">${options(projects.map((p) => [p.id, p.name]), defaultProject)}</select></div>
      <div class="field"><label for="imp-file">Archivo</label><input id="imp-file" type="file" accept=".xlsx,.xlsm,.csv"></div>
      <div id="imp-det" class="stack"></div>`
    body.querySelector('#imp-file').onchange = async (e) => {
      const f = e.target.files[0]; if (!f) return
      const box = body.querySelector('#imp-det'); box.innerHTML = '<p class="hint">Analizando archivo…</p>'
      try {
        const sheets = await readFileRows(f)
        let best = null
        for (const s of sheets) { const det = detectHeader(s.rows); if (det && (!best || det.recognized > best.det.recognized)) best = { s, det } }
        if (!best) throw new Error('No se encontró una fila de encabezados reconocible.')
        if (best.det.missingRequired.length) throw new Error('Falta la columna obligatoria: ' + best.det.missingRequired.join(', '))
        st.file = f; st.det = best.det; st.rows = mapRows(best.s.rows, best.det); st.hash = await sha256(f)
        const touches = st.rows.reduce((n, r) => n + r.canonical.touches.length, 0)
        const names = new Set(st.rows.filter((r) => r.canonical.company).map((r) => r.canonical.company.toLowerCase().replace(/\s+/g, ' ').trim()))
        box.innerHTML = `<div class="cmp"><div><span>Hoja</span><b>${esc(best.s.name)}</b><small>Encabezados en fila ${best.det.headerRow + 1}</small></div>
          <div><span>Perfil detectado</span><b>${esc(best.det.profile)}</b><small>${best.det.recognized} de ${best.det.columns.filter((c) => c.header).length} columnas reconocidas</small></div>
          <div><span>Filas con datos</span><b>${st.rows.length}</b><small>${names.size} empresas distintas</small></div>
          <div><span>Toques históricos</span><b>${touches}</b><small>Se importan como historial cronológico</small></div></div>
          ${best.det.derived.length ? `<p class="hint">Columnas calculadas ignoradas (el CRM las deriva): ${esc(best.det.derived.join(', '))}.</p>` : ''}
          ${best.det.unknown.length ? `<p class="hint">Columnas no reconocidas (se conservan en un área restringida): ${esc(best.det.unknown.join(', '))}.</p>` : ''}
          <div class="filter-actions"><button type="button" class="btn pri" id="imp-go">Analizar y validar</button></div>`
        box.querySelector('#imp-go').onclick = analyze
      } catch (err) { box.innerHTML = `<p class="dlg-msg">${esc(explain(err))}</p>` }
    }
  }

  async function analyze() {
    const project = body.querySelector('#imp-proj').value
    const box = body.querySelector('#imp-det'); const go = box.querySelector('#imp-go'); go.disabled = true
    try {
      let batch = null, first = true
      for (let i = 0; i < st.rows.length || first; i += 500) {
        box.querySelector('.hint:last-of-type')?.remove()
        const chunk = st.rows.slice(i, i + 500)
        const r = await rpc('crm_import_stage', { p_project: project, p_profile: st.det.profile, p_file_name: st.file.name, p_file_hash: st.hash, p_rows: chunk, p_batch: batch })
        batch = r.batch_id
        if (first && r.existing) {
          if (['committed', 'committing', 'partial'].includes(r.status)) { box.innerHTML = `<p class="dlg-msg">Este archivo ya fue importado (estado: ${esc(r.status)}). La reimportación no duplica registros ni cambia asignaciones.</p>`; st.batch = batch; step3(true); return }
          // lote en preparación: se vuelve a enviar completo (idempotente por fila)
          first = false; i = -500; continue
        }
        first = false
        go.textContent = `Enviando ${Math.min(i + 500, st.rows.length)} de ${st.rows.length}…`
      }
      st.batch = batch
      await rpc('crm_import_validate', { p_batch: batch })
      step2()
    } catch (e) { go.disabled = false; d.msg(explain(e)) }
  }

  async function step2() {
    const p = await rpc('crm_import_preview', { p_batch: st.batch, p_page: st.page, p_size: 25, p_status: st.status || null })
    const c = p.stats || {}
    body.innerHTML = `<div class="cmp">${['valid', 'warning', 'error', 'conflict', 'skipped'].map((k) => `<div><span>${STATUS[k]}</span><b>${c[k] || 0}</b></div>`).join('')}</div>
      <p class="hint">Revisa la vista previa. Las filas con error o conflicto no se importan; las advertencias sí (sin inventar datos). Los responsables no reconocidos quedan disponibles para revisión o asignación.</p>
      <div class="filter-bar"><select id="pv-status" aria-label="Filtrar por estado">${options(Object.entries(STATUS), st.status, 'Todas las filas')}</select>
        <button class="btn" type="button" id="pv-issues">Exportar incidencias (CSV)</button><span class="sp"></span>
        <button class="btn" type="button" id="pv-cancel">Cancelar lote</button><button class="btn pri" type="button" id="pv-commit">Confirmar importación</button></div>
      <div class="tw"><table class="contacts-table"><thead><tr><th>Fila</th><th>ID origen</th><th>Empresa</th><th>Etapa</th><th>SDR / Closer</th><th>Toques</th><th>Estado e incidencias</th></tr></thead><tbody>
      ${p.rows.map((r) => `<tr><td>${r.row_no}</td><td class="mono">${esc(r.source_record_id || '—')}</td><td>${esc(r.company || '—')}<span class="client-meta">${esc(r.contact || '')}</span></td><td>${esc(r.stage || '—')}</td>
        <td>${esc(r.sdr || '—')} / ${esc(r.closer || '—')}</td><td>${r.touches}</td>
        <td>${r.status === 'error' || r.status === 'conflict' ? `<span class="pill p-bad">${STATUS[r.status]}</span>` : `<span class="pill ${r.status === 'warning' ? 'p-warn' : r.status === 'committed' ? 'p-good' : 'p-info'}">${STATUS[r.status] || r.status}</span>`}
        ${r.issues.map((i) => `<span class="client-meta"><span class="pill ${SEV[i.severity]}">${esc(i.severity)}</span> ${esc(i.message)}</span>`).join('')}${r.error_code ? `<span class="client-meta">${esc(r.error_code)}</span>` : ''}</td></tr>`).join('') || '<tr><td colspan="7" class="state-cell">Sin filas</td></tr>'}
      </tbody></table></div><div class="pager"><span>${p.total} filas</span><span class="sp"></span><button class="btn sm" id="pv-prev" ${st.page <= 1 ? 'disabled' : ''}>Anterior</button><span class="hint">Página ${st.page} de ${Math.max(1, Math.ceil(p.total / 25))}</span><button class="btn sm" id="pv-next" ${st.page * 25 >= p.total ? 'disabled' : ''}>Siguiente</button></div>`
    body.querySelector('#pv-status').onchange = (e) => { st.status = e.target.value; st.page = 1; step2() }
    body.querySelector('#pv-prev').onclick = () => { st.page--; step2() }
    body.querySelector('#pv-next').onclick = () => { st.page++; step2() }
    body.querySelector('#pv-issues').onclick = async () => download('incidencias-importacion.csv', issuesToCsv(await rpc('crm_import_issues', { p_batch: st.batch })))
    body.querySelector('#pv-cancel').onclick = async () => { await rpc('crm_import_cancel', { p_batch: st.batch }); d.close() }
    body.querySelector('#pv-commit').onclick = () => step3(false)
  }

  async function step3(summaryOnly) {
    body.innerHTML = `<h3>Importación</h3><p class="hint" id="cm-txt">${summaryOnly ? 'Estado del lote' : 'Confirmando por tandas…'}</p><div class="fn-t"><i id="cm-bar" style="width:0%"></i></div><div id="cm-res"></div>`
    const txt = body.querySelector('#cm-txt'), bar = body.querySelector('#cm-bar'), res = body.querySelector('#cm-res')
    try {
      let total = 0, r = null
      const first = await rpc('crm_import_preview', { p_batch: st.batch, p_page: 1, p_size: 1 }); total = first.total
      if (!summaryOnly) {
        let guard = 0
        do {
          r = await rpc('crm_import_commit', { p_batch: st.batch, p_limit: 100 })
          const done = Object.entries(r.counts).filter(([k]) => ['committed', 'error', 'skipped', 'conflict'].includes(k)).reduce((n, [, v]) => n + v, 0)
          bar.style.width = Math.min(100, Math.round((done / Math.max(1, total)) * 100)) + '%'; txt.textContent = `${done} de ${total} filas procesadas…`
          guard++
        } while (r.remaining > 0 && r.processed > 0 && guard < 200)
      }
      const fin = (await rpc('crm_import_preview', { p_batch: st.batch, p_page: 1, p_size: 1 }))
      const c = fin.stats || {}
      txt.textContent = `Estado del lote: ${fin.status}`
      res.innerHTML = `<div class="cmp">${['committed', 'skipped', 'conflict', 'error'].map((k) => `<div><span>${STATUS[k]}</span><b>${c[k] || 0}</b></div>`).join('')}</div>
        <p class="hint">Conciliación: ${total} filas en el archivo = ${(c.committed || 0) + (c.skipped || 0) + (c.conflict || 0) + (c.error || 0)} resultados. Los conflictos y errores no se importaron; revisa las incidencias.</p>
        <div class="filter-actions"><button class="btn" id="cm-issues">Exportar incidencias</button>${c.error ? '<button class="btn pri" id="cm-retry">Reintentar errores</button>' : ''}<button class="btn" id="cm-close">Cerrar</button></div>`
      res.querySelector('#cm-issues').onclick = async () => download('incidencias-importacion.csv', issuesToCsv(await rpc('crm_import_issues', { p_batch: st.batch })))
      res.querySelector('#cm-retry')?.addEventListener('click', async () => { await rpc('crm_import_retry', { p_batch: st.batch }); step3(false) })
      res.querySelector('#cm-close').onclick = () => { d.close(); onDone?.() }
      flash(`Importación: ${c.committed || 0} registros creados`)
    } catch (e) { d.msg(explain(e)) }
  }
  step1()
}
