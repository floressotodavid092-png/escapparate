// Homologación automática de archivos Excel/CSV al formato canónico del CRM (sin mapeo manual, sin ejecutar macros).
// Módulo puro (sin DOM ni Supabase): se usa en el navegador y en pruebas de Node.

export const norm = (s) => String(s ?? '').normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/\s*[—–·•]\s*/g, ' - ').toLowerCase().replace(/\s+/g, ' ').trim()

// encabezado normalizado -> campo canónico
const EXACT = {
  'id registro': 'source_record_id', id: 'source_record_id', 'id origen': 'source_record_id', 'id externo': 'source_record_id', folio: 'source_record_id',
  empresa: 'company', compania: 'company', 'razon social': 'company', organizacion: 'company', 'nombre empresa': 'company',
  sector: 'sector', giro: 'sector', industria: 'sector',
  'motivador esg': 'esg_motivator', motivador: 'esg_motivator',
  'contacto principal': 'contact_name', contacto: 'contact_name', 'nombre contacto': 'contact_name', nombre: 'contact_name',
  'tomador de decision': 'decision_maker', 'tomador de decisiones': 'decision_maker', decisor: 'decision_maker',
  'correo principal': 'email', correo: 'email', email: 'email', 'e-mail': 'email', 'correo electronico': 'email',
  'telefono principal': 'phone', telefono: 'phone', celular: 'phone', movil: 'phone', whatsapp: 'phone',
  lote: 'origin_lot', procedencia: 'origin_lot',
  'sales development representative (sdr)': 'sdr', sdr: 'sdr', prospector: 'sdr',
  closer: 'closer', cerrador: 'closer',
  'estatus comercial': 'stage', etapa: 'stage', estatus: 'stage', 'etapa comercial': 'stage',
  'temperatura comercial': 'temperature', temperatura: 'temperature',
  'proxima accion': 'next_action_text', 'fecha proxima accion': 'next_action_on',
  'alerta manual - motivo': 'alert_reason', 'alerta manual - fecha limite': 'alert_due', 'alerta manual - estado': 'alert_status',
  'interes comercial': 'product_interest', producto: 'product_interest', 'producto de interes': 'product_interest',
  unidades: 'units', cantidad: 'units',
  'base del importe': 'amount_basis', 'estado contrato': 'contract_status', 'estado del contrato': 'contract_status',
  'estado pago': 'payment_status', 'estado de pago': 'payment_status',
  'stand aplicado': 'stand_size', 'modulos comprometidos': 'stand_modules', 'numeros de stand': 'stand_numbers',
  'fecha reunion closer': 'meeting_on', 'estado reunion': 'meeting_status', 'resultado closer': 'closer_result',
  'descarte / rebote': 'decision_status', 'motivo perdida': 'lost_reason', 'ingreso al crm': 'entered_crm_on', 'control / validacion': 'legacy_control',
};
// Columnas calculadas en el Excel: se ignoran (el CRM las deriva; no se trasladan fórmulas ni errores)
const DERIVED = new Set(['alerta automatica', 'alerta vigente', 'toques completos', 'fecha ultimo toque', 'ultima via', 'ultima respuesta']);
const TOUCH = /^(\d+)\s*-\s*(fecha|medio|respuesta|estatus|nota)$/;
const MILESTONE = /^hito comercial\s*-\s*(fecha|estatus|medio|nota)$/;
const WEEK = /^\d{1,2}\s+al\s+\d{1,2}\s+[a-z]+/;
const AMOUNT = /^(importe|monto)\b/;

export function classifyHeader(h) {
  const n = norm(h);
  if (!n) return { kind: 'empty' };
  if (EXACT[n]) return { kind: 'field', field: EXACT[n] };
  if (AMOUNT.test(n)) return { kind: 'field', field: 'amount', currency: /\busd\b/.test(n) ? 'USD' : /\bmxn\b/.test(n) ? 'MXN' : null };
  if (DERIVED.has(n)) return { kind: 'derived' };
  let m = n.match(TOUCH); if (m) return { kind: 'touch', seq: Number(m[1]), part: m[2] };
  m = n.match(MILESTONE); if (m) return { kind: 'milestone', part: m[1] };
  if (WEEK.test(n)) return { kind: 'week' };
  return { kind: 'unknown' };
}

// Detecta la fila de encabezados (p. ej. fila 5 del Excel Maestro) y las columnas reconocidas.
export function detectHeader(rows, scan = 40) {
  let best = { row: -1, score: -1, recognized: 0 };
  for (let i = 0; i < Math.min(rows.length, scan); i++) {
    const cells = (rows[i] || []).map((c) => (typeof c === 'string' ? c : c == null ? '' : String(c)));
    const filled = cells.filter((c) => c.trim()).length;
    if (filled < 2) continue;
    const rec = cells.filter((c) => { const k = classifyHeader(c).kind; return k !== 'empty' && k !== 'unknown'; }).length;
    const score = rec * 3 + filled * 0.1;
    if (score > best.score) best = { row: i, score, recognized: rec };
  }
  if (best.row < 0 || best.recognized < 2) return null;
  const header = (rows[best.row] || []).map((c) => (c == null ? '' : String(c).trim()));
  const columns = header.map((h, index) => ({ index, header: h, ...classifyHeader(h) }));
  const has = (f) => columns.some((c) => c.field === f);
  return {
    headerRow: best.row, columns, recognized: best.recognized,
    profile: has('company') && has('stage') && columns.some((c) => c.kind === 'touch') ? 'CRM Maestro ESG' : 'Genérico',
    missingRequired: has('company') ? [] : ['Empresa'],
    unknown: columns.filter((c) => c.kind === 'unknown').map((c) => c.header),
    derived: columns.filter((c) => c.kind === 'derived').map((c) => c.header),
  };
}

const ERR = /^#(REF|ERROR|N\/A|VALUE|DIV\/0|NAME|NULL)[!?]?$/i;
const str = (v) => { if (v == null) return null; if (v instanceof Date) return v.toISOString().slice(0, 10); const s = String(typeof v === 'number' && Number.isFinite(v) && Math.abs(v) >= 1e9 ? Math.round(v) : v).trim(); return s === '' || ERR.test(s) ? null : s; };
const isoDate = (v) => {
  if (v == null || v === '') return { ok: true, v: null };
  if (v instanceof Date) return Number.isNaN(v.getTime()) ? { ok: false } : { ok: true, v: v.toISOString().slice(0, 10) };
  if (typeof v === 'number' && v > 20000 && v < 80000) return { ok: true, v: new Date(Date.UTC(1899, 11, 30) + v * 86400000).toISOString().slice(0, 10) };
  const s = String(v).trim();
  if (!s || ERR.test(s)) return { ok: true, v: null };
  let m = s.match(/^(\d{4})-(\d{2})-(\d{2})/); if (m) return { ok: true, v: `${m[1]}-${m[2]}-${m[3]}` };
  m = s.match(/^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})$/);
  if (m) { const d = +m[1], mo = +m[2]; if (d >= 1 && d <= 31 && mo >= 1 && mo <= 12) return { ok: true, v: `${m[3]}-${String(mo).padStart(2, '0')}-${String(d).padStart(2, '0')}` }; }
  return { ok: false };
};
const CONTRACT = { 'sin enviar': 'not_sent', borrador: 'draft', enviado: 'sent', firmado: 'signed', cancelado: 'cancelled', 'confirmado en base': 'confirmed_in_base' };
const PAYMENT = { 'sin pago': 'none', pendiente: 'pending', 'por confirmar': 'to_confirm', anticipo: 'advance_received', 'anticipo recibido': 'advance_received', 'pago parcial': 'partial', pagado: 'paid' };
const BASIS = { 'importe pactado': 'agreed', pactado: 'agreed', 'referencia de catalogo': 'catalog_reference', 'sin valorar': 'unvalued' };
const MEDIA = { correo: 'email', email: 'email', llamada: 'call', whatsapp: 'whatsapp', reunion: 'meeting', linkedin: 'linkedin', 'formulario web': 'web_form', otro: 'other', 'por confirmar': 'unconfirmed' };
const OUTCOME = { 'sin respuesta registrada': 'no_response', 'sin respuesta': 'no_response', 'interes / conversacion': 'interest', 'respuesta sin calificar': 'unqualified', 'por confirmar': 'unconfirmed',
  'buzon de voz': 'voicemail', ocupado: 'busy', 'fuera de servicio': 'out_of_service', 'con respuesta': 'interest' };
const DECISION = { 'sin decision': 'undecided', descartado: 'discarded', rebote: 'bounced' };
const ALERT_STATUS = { pendiente: 'pending', resuelta: 'resolved' };

export function mapRows(rows, det, now = new Date()) {
  const out = [];
  const minOk = Date.UTC(2020, 0, 1), maxOk = now.getTime() + 400 * 86400000;
  const cols = det.columns;
  for (let i = det.headerRow + 1; i < rows.length; i++) {
    const r = rows[i] || [];
    const raw = {}; let any = false;
    cols.forEach((c) => { if (!c.header) return; const v = r[c.index]; const s = str(v); if (s != null) { raw[c.header] = s; any = true; } });
    if (!any) continue;
    const issues = []; const issue = (severity, code, field, message) => issues.push({ severity, code, field, message });
    const c = { issues, touches: [] };
    const touches = new Map(); const ms = {};
    const checkDate = (d, field) => { if (d.v) { const t = Date.parse(d.v); if (t < minOk || t > maxOk) issue('warning', 'date_outlier', field, `Fecha atípica (${d.v}); se conserva sin corregir`); } };
    for (const col of cols) {
      const v = r[col.index];
      if (col.kind === 'field') {
        const f = col.field;
        if (['next_action_on', 'meeting_on', 'entered_crm_on', 'alert_due'].includes(f)) {
          const d = isoDate(v);
          if (!d.ok) { issue('warning', 'date_invalid', col.header, `Fecha no interpretable: "${str(v)}"`); if (f === 'next_action_on') c.next_action_raw = str(v); }
          else { checkDate(d, col.header); if (f === 'alert_due') (c.alert ||= {}).due_on = d.v; else if (f === 'meeting_on') c.meeting_on = d.v; else c[f] = d.v; }
          continue;
        }
        const s = str(v);
        if (s == null) continue;
        switch (f) {
          case 'email': {
            const parts = s.split(/[;,\s\n]+/).filter(Boolean);
            c.emails = parts.filter((p) => /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(p));
            parts.filter((p) => !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(p)).forEach((p) => issue('warning', 'email_invalid', col.header, `Correo con formato inválido: "${p}"`));
            break; }
          case 'phone': c.phones = s.split(/[;\n]+/).map((p) => p.trim()).filter(Boolean); break;
          case 'units': c.units = Number.parseInt(s, 10) || null; break;
          case 'amount': { const n = Number(String(s).replace(/[^0-9.-]/g, '')); if (Number.isFinite(n)) { c.amount = n; if (col.currency) c.currency = col.currency; } else issue('warning', 'amount_invalid', col.header, `Importe no numérico: "${s}"`); break; }
          case 'amount_basis': { const k = BASIS[norm(s)]; if (k) c.amount_basis = k; else issue('warning', 'basis_unknown', col.header, `Base de importe desconocida: "${s}"`); break; }
          case 'contract_status': { const k = CONTRACT[norm(s)]; if (k) c.contract_status = k; else issue('warning', 'contract_status_unknown', col.header, `Estado de contrato fuera de catálogo: "${s}"`); break; }
          case 'payment_status': { const k = PAYMENT[norm(s)]; if (k) c.payment_status = k; else issue('warning', 'payment_status_unknown', col.header, `Estado de pago fuera de catálogo: "${s}"`); if (norm(s) === 'anticipo') issue('info', 'payment_status_mapped', col.header, '"Anticipo" interpretado como "Anticipo recibido"'); break; }
          case 'decision_status': { const k = DECISION[norm(s)]; if (k) c.decision_status = k; break; }
          case 'stand_size': (c.stand ||= {}).size = norm(s) === 'sin stand' ? null : s; break;
          case 'stand_modules': (c.stand ||= {}).modules = Number.parseInt(s, 10); if (Number.isNaN(c.stand.modules)) c.stand.modules = null; break;
          case 'stand_numbers': (c.stand ||= {}).numbers = s.split(/[,;]+/).map((x) => x.trim()).filter(Boolean); break;
          case 'alert_reason': (c.alert ||= {}).reason = s; break;
          case 'alert_status': (c.alert ||= {}).status = ALERT_STATUS[norm(s)] || 'pending'; break;
          case 'meeting_status': c.meeting_status = s; break;
          case 'temperature': if (['congelador', 'frio', 'tibio', 'comal'].includes(norm(s))) c.temperature = s; break;
          case 'source_record_id': c.source_record_id = s; break;
          default: c[f] = s;
        }
      } else if (col.kind === 'touch') {
        const t = touches.get(col.seq) || { seq: col.seq }; touches.set(col.seq, t);
        if (col.part === 'fecha') { const d = isoDate(v); if (!d.ok) issue('warning', 'date_invalid', col.header, `Fecha no interpretable: "${str(v)}"`); else { t.date = d.v; checkDate(d, col.header); } }
        else { const s = str(v); if (s == null) continue;
          if (col.part === 'medio') { const k = MEDIA[norm(s)]; if (k) t.media = k; else { t.media = 'other'; issue('warning', 'media_unknown', col.header, `Medio fuera de catálogo: "${s}" (se registra como Otro)`); } if (k === 'unconfirmed') issue('info', 'media_unconfirmed', col.header, 'Medio "Por confirmar": se conserva como no confirmado'); }
          else if (col.part === 'respuesta') { const k = OUTCOME[norm(s)]; if (k) t.outcome = k; else issue('warning', 'outcome_unknown', col.header, `Respuesta no homologada: "${s}"`); }
          else if (col.part === 'estatus') t.stage = s; else if (col.part === 'nota') t.note = s; }
      } else if (col.kind === 'milestone') {
        if (col.part === 'fecha') { const d = isoDate(v); if (d.ok) ms.date = d.v; } else { const s = str(v); if (s) ms[({ estatus: 'stage', medio: 'media', nota: 'note' })[col.part]] = s; }
      }
    }
    for (const t of [...touches.values()].sort((a, b) => a.seq - b.seq)) {
      if (!(t.date || t.media || t.outcome || t.stage || t.note)) continue;
      if (!t.date) issue('warning', 'touch_no_date', `Toque ${t.seq}`, `Toque ${t.seq} sin fecha: se importa sin fecha (no se inventa)`);
      if (t.media && !t.outcome) issue('info', 'touch_incomplete', `Toque ${t.seq}`, `Toque ${t.seq} con medio y sin respuesta (incompleto)`);
      c.touches.push(t);
    }
    if (ms.date || ms.stage || ms.media || ms.note) c.milestone = ms;
    const sid = c.source_record_id || null; delete c.source_record_id;
    if (c.product_interest && !c.units && false) c.units = null;
    out.push({ row_no: i + 1, source_record_id: sid, canonical: c, raw });
  }
  return out;
}

// CSV mínimo (comillas, ; o , como separador)
export function parseCsv(text) {
  const t = text.replace(/^﻿/, '');
  const sep = (t.split('\n', 1)[0].match(/;/g) || []).length > (t.split('\n', 1)[0].match(/,/g) || []).length ? ';' : ',';
  const rows = []; let row = [], cell = '', q = false;
  for (let i = 0; i < t.length; i++) {
    const ch = t[i];
    if (q) { if (ch === '"') { if (t[i + 1] === '"') { cell += '"'; i++; } else q = false; } else cell += ch; }
    else if (ch === '"') q = true;
    else if (ch === sep) { row.push(cell); cell = ''; }
    else if (ch === '\n') { row.push(cell.replace(/\r$/, '')); rows.push(row); row = []; cell = ''; }
    else cell += ch;
  }
  if (cell !== '' || row.length) { row.push(cell.replace(/\r$/, '')); rows.push(row); }
  return rows;
}

export const issuesToCsv = (issues) => {
  const cell = (v) => { let s = String(v ?? ''); if (/^[=+\-@\t\r]/.test(s)) s = "'" + s; return `"${s.replace(/"/g, '""')}"`; };
  const head = ['Fila', 'ID origen', 'Empresa', 'Severidad', 'Código', 'Campo', 'Mensaje'];
  return '﻿' + [head, ...issues.map((i) => [i.row, i.source_id, i.company, i.severity, i.code, i.field, i.message])].map((r) => r.map(cell).join(';')).join('\r\n');
};
