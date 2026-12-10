/*
 * The pure half of dev/import-nc-history.mjs: CSV parsing (multiline quoted
 * fields), string normalisation, the defect alias table and the per-row
 * mapping. No database, no file access, so backend/test/nc-history-mapping.test.js
 * can import it. Nothing here names a real person or a real record.
 */

// ---------------------------------------------------------------------------
// CSV (RFC-4180, comma-delimited, quoted fields may span lines)
// ---------------------------------------------------------------------------

export function parseCsv(text) {
  const rows = [];
  let row = [];
  let field = '';
  let quoted = false;
  const src = text.replace(/^﻿/, '');
  for (let i = 0; i < src.length; i += 1) {
    const c = src[i];
    if (quoted) {
      if (c === '"' && src[i + 1] === '"') { field += '"'; i += 1; }
      else if (c === '"') quoted = false;
      else field += c;
    } else if (c === '"' && field === '') quoted = true;
    else if (c === ',') { row.push(field); field = ''; }
    else if (c === '\n' || c === '\r') {
      if (c === '\r' && src[i + 1] === '\n') i += 1;
      row.push(field); field = '';
      if (row.some((f) => f !== '')) rows.push(row);
      row = [];
    } else field += c;
  }
  if (quoted) throw new Error('CSV ends inside a quoted field');
  row.push(field);
  if (row.some((f) => f !== '')) rows.push(row);
  return rows;
}

// Header + records -> objects keyed by header. Fails on a short or long record.
export function parseCsvObjects(text, requiredColumns, label) {
  const [header, ...records] = parseCsv(text);
  if (!header) throw new Error(`${label}: the file is empty`);
  const missing = requiredColumns.filter((c) => !header.includes(c));
  if (missing.length > 0) throw new Error(`${label}: missing columns ${missing.join(', ')}`);
  return records.map((fields, index) => {
    if (fields.length !== header.length) throw new Error(`${label}: record ${index + 2} has ${fields.length} fields, expected ${header.length}`);
    return Object.fromEntries(header.map((name, i) => [name, fields[i]]));
  });
}

// ---------------------------------------------------------------------------
// Normalisation
// ---------------------------------------------------------------------------

// lowercase, no diacritics (đ -> d), punctuation and whitespace collapsed to one space.
export function normalise(value) {
  return String(value ?? '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/đ/g, 'd')
    .replace(/Đ/g, 'd')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

export const oneLine = (value) => String(value ?? '').replace(/\s*[\r\n]+\s*/g, ' ').replace(/\s{2,}/g, ' ').trim();

// ---------------------------------------------------------------------------
// The catalogue decisions
// ---------------------------------------------------------------------------

export const UOM = { pcs: 'EA', m: 'M' };
export const DETECTION_POINT = { OQC: 'final_inspection', IPQC: 'in_process', CUS: 'customer', PROD: 'in_process', WH: 'incoming' };
export const FAMILY_PRODUCT = { SC: 'FAM-SC', VSC: 'FAM-VSC', MONO: 'FAM-MONO', DURA: 'FAM-DURA' };
export const FAMILY_NAME = { SC: 'SC', VSC: 'VSC', MONO: 'MONO', DURA: 'DURA' };
export const AREA_ORG_UNIT = {
  Cutting: 'SC-CUTTING-MTU', Shaping: 'SC-SHAPING', Raschel: 'SC-RASCHEL', Warping: 'SC-WARPING',
  Coating: 'TX-COATING', Kho: 'WH', Packaging: 'WH'
};
export const FAMILY_ORG_UNIT = { SC: 'SC', VSC: 'TX', MONO: 'TX', DURA: 'TX' };
export const NO_QUANTITY_NOTE = '(file gốc không ghi số lượng)';

// Curated code row -> what is inserted into defect_codes.
export function curatedCodeRow(r) {
  const en = oneLine(r.defect_en);
  const vi = oneLine(r.defect_vi);
  return { code: r.car.trim(), name: vi ? `${en} / ${vi}` : en };
}

/*
 * The alias table: normalised source string -> curated code. Static and
 * reviewable. Only strings whose meaning is the same as the curated code's;
 * anything doubtful is left out and becomes its own QLNC code.
 * Case, brackets and punctuation are already handled by normalise(), so this
 * table holds only what normalisation cannot: typos, word order, synonyms and
 * Vietnamese wording.
 */
export const ALIASES = [
  // [source string as found, curated code, why]
  ['Missing bag', 'Q26044', 'the curated "Missing a bag" without the article'],
  ['Broken/Frayed yarn (Raschel)', 'Q26026', 'the curated "BrokenFrayed yarn raschel" (a slash lost in the curated text); same Raschel yarn failure'],
  ['NG Air blower (MTU23-4 lanes)', 'Q26039', 'the curated "NG Air blower"; the bracket only names the machine and lanes, which the description keeps'],
];

// ---------------------------------------------------------------------------
// Defect resolution
// ---------------------------------------------------------------------------

// normalised text -> every curated code whose defect_en or defect_vi has that text, lowest code first.
export function buildCuratedIndex(curated) {
  const byKey = new Map();
  for (const c of [...curated].sort((x, y) => (x.car < y.car ? -1 : x.car > y.car ? 1 : 0))) {
    for (const text of [c.defect_en, c.defect_vi]) {
      const key = normalise(text);
      if (!key) continue;
      const list = byKey.get(key) ?? [];
      if (!list.includes(c.car.trim())) list.push(c.car.trim());
      byKey.set(key, list);
    }
  }
  return byKey;
}

// The family tag a curated defect_vi ends with, e.g. "Lủng(SC)" -> "SC"; null when it has none.
export function familyTag(defectVi) {
  const m = /\(([^()]+)\)\s*$/.exec(oneLine(defectVi));
  return m ? m[1].trim().toUpperCase() : null;
}

// Among ambiguous candidates: the one tagged with the row's family, else the lowest code.
export function chooseCandidate(candidates, family, tags) {
  const f = String(family ?? '').trim().toUpperCase();
  return (f && candidates.find((c) => tags.get(c) === f)) || candidates[0];
}

export function aliasIndex(curatedCodes) {
  const known = new Set(curatedCodes);
  const map = new Map();
  for (const [text, code] of ALIASES) {
    if (!known.has(code)) throw new Error(`alias "${text}" names unknown curated code ${code}`);
    const key = normalise(text);
    if (map.has(key) && map.get(key) !== code) throw new Error(`alias "${text}" is mapped twice`);
    map.set(key, code);
  }
  return map;
}

/*
 * Every distinct source defect string -> { kind, code }. kind is
 * 'curated' (equal to a curated defect_en/vi after normalisation), 'alias',
 * 'qlnc' (own code, numbered by sorted normalised string, 3 digits) or
 * 'existing' (already a QLNC code in the app, see opts).
 * The variants of one normalised string share one code; the first spelling
 * (sorted) is its name.
 *
 * Incremental import: opts = { existing, nextQlnc }. existing is
 * Map(normalised name -> code) of the QLNC codes already in defect_codes; such
 * a string reuses its code (kind 'existing') and is not in the returned qlnc
 * list (the codes to create). Other strings are numbered from nextQlnc
 * (default 1) in sorted-key order. Without opts the numbering is QLNC-001...
 */
export function resolveDefects(rows, curated, opts = {}) {
  const existing = opts?.existing instanceof Map ? opts.existing : new Map();
  let next = Number.isInteger(opts?.nextQlnc) && opts.nextQlnc >= 1 ? opts.nextQlnc : 1;
  const direct = buildCuratedIndex(curated);
  const aliases = aliasIndex(curated.map((c) => c.car));
  const byKey = new Map(); // normalised -> { kind, code, spellings:Set }
  const pending = new Map();
  for (const row of rows) {
    const text = oneLine(row.defect);
    const key = normalise(text);
    if (!key) continue;
    if (direct.has(key)) byKey.set(key, { kind: 'curated', code: direct.get(key)[0], candidates: direct.get(key) });
    else if (aliases.has(key)) byKey.set(key, { kind: 'alias', code: aliases.get(key) });
    else {
      if (!pending.has(key)) pending.set(key, new Set());
      pending.get(key).add(String(row.defect).trim());
    }
  }
  const qlnc = [];
  for (const key of [...pending.keys()].sort()) {
    if (existing.has(key)) {
      byKey.set(key, { kind: 'existing', code: existing.get(key) });
      continue;
    }
    const code = `QLNC-${String(next++).padStart(3, '0')}`;
    const spellings = [...pending.get(key)].sort();
    byKey.set(key, { kind: 'qlnc', code });
    qlnc.push({ code, key, name: oneLine(spellings[0]), spellings });
  }
  return { byKey, qlnc };
}

/*
 * The QLNC codes already in defect_codes, as resolveDefects' opts need them.
 * rows: [{ code, name }]. Two codes with one normalised name -> the lowest code
 * wins, whatever the input order. nextQlnc = highest numeric suffix + 1 (codes
 * whose suffix is not all digits are ignored). names: Map(code -> name).
 */
export function existingQlncIndex(rows) {
  const existing = new Map();
  const names = new Map();
  let max = 0;
  for (const r of rows) {
    const code = String(r.code ?? '').trim();
    const m = /^QLNC-(\d+)$/.exec(code);
    if (!m) continue;
    names.set(code, r.name);
    max = Math.max(max, Number(m[1]));
    const key = normalise(oneLine(r.name));
    if (!key) continue;
    const have = existing.get(key);
    if (have === undefined || Number(m[1]) < Number(/\d+$/.exec(have)[0])) existing.set(key, code);
  }
  return { existing, nextQlnc: max + 1, names };
}

// New codes whose number is already taken in the database by a different name.
export function qlncCollisions(newCodes, dbRows) {
  const db = new Map(dbRows.map((r) => [r.code, r.name]));
  return newCodes
    .filter((c) => db.has(c.code) && normalise(oneLine(db.get(c.code))) !== normalise(oneLine(c.name)))
    .map((c) => ({ ...c, dbName: db.get(c.code) }));
}

// ---------------------------------------------------------------------------
// One row
// ---------------------------------------------------------------------------

const num = (v) => {
  const n = Number(String(v ?? '').trim());
  return String(v ?? '').trim() !== '' && Number.isFinite(n) ? n : null;
};

// ng_qty is the defective count (the pieces found not to conform in the
// sample or the lot); qty is the lot size inspected, so it is only the fallback.
export function quantityOf(row) {
  const ng = num(row.ng_qty);
  if (ng !== null && ng > 0) return { quantity: ng, rule: 'ng_qty' };
  const q = num(row.qty);
  if (q !== null && q > 0) return { quantity: q, rule: 'qty' };
  return { quantity: 1, rule: 'default' };
}

const isoDate = (v) => (/^\d{4}-\d{2}-\d{2}$/.test(String(v ?? '').trim()) ? String(v).trim() : null);

/*
 * ctx: { familyTags: Map(code -> family tag of its defect_vi), defects: resolveDefects(...).byKey, curatedCodes:Set, codeTexts:Map(code -> Set of verbatim
 *        strings that are the code's own name), assets:Map(CODE->{assetCode, orgUnitCode}),
 *        employeesByName:Map(display_name -> [ids]) }
 * Returns { ok, errors, value } where value holds code-level references only
 * (product code, org unit code, asset code, defect code, employee id) so the
 * database layer resolves ids.
 */
export function mapRow(row, ctx) {
  const errors = [];
  const nc = String(row.nc_id ?? '').trim();
  if (!nc) errors.push('nc_id is empty');
  const date = isoDate(row.issue_date);
  if (!date) errors.push(`issue_date "${row.issue_date}" is not YYYY-MM-DD`);
  const productCode = FAMILY_PRODUCT[row.family];
  if (!productCode) errors.push(`family "${row.family}" has no product`);
  const uom = UOM[row.qty_unit];
  if (!uom) errors.push(`qty_unit "${row.qty_unit}" has no unit`);
  const detectionPoint = DETECTION_POINT[row.source];
  if (!detectionPoint) errors.push(`source "${row.source}" has no detection point`);

  // Defect code: a curated Q26xxx in `car` wins, then the resolved string.
  const car = String(row.car ?? '').trim();
  const defectText = oneLine(row.defect);
  let defect = null;
  if (ctx.curatedCodes.has(car)) defect = { kind: 'curated', code: car, viaCar: true };
  else {
    const hit = ctx.defects.get(normalise(defectText));
    if (hit) {
      defect = { kind: hit.kind, code: hit.code };
      if (hit.candidates && hit.candidates.length > 1) defect.code = chooseCandidate(hit.candidates, row.family, ctx.familyTags);
    }
  }
  if (!defect) errors.push(`defect "${row.defect}" has no code`);

  // Org unit: the machine's asset, else the area, else the family.
  const machine = String(row.machine_raw ?? '').trim();
  const assetOrgUnit = machine ? ctx.assets.get(machine.toUpperCase()) : undefined;
  let orgUnitCode = null;
  let assetCode = null;
  if (assetOrgUnit) { orgUnitCode = assetOrgUnit.orgUnitCode; assetCode = assetOrgUnit.assetCode; }
  else if (AREA_ORG_UNIT[String(row.area ?? '').trim()]) orgUnitCode = AREA_ORG_UNIT[String(row.area).trim()];
  else orgUnitCode = FAMILY_ORG_UNIT[row.family] ?? null;
  if (!orgUnitCode) errors.push('no org unit');

  const leader = String(row.leader ?? '').trim();
  const matches = leader ? (ctx.employeesByName.get(leader) ?? []) : [];
  const detectedBy = matches.length === 1 ? matches[0] : null;

  const { quantity, rule } = quantityOf(row);

  const parts = [oneLine(row.description)];
  parts.push(`${row.file_name} · label ${row.label_no}`);
  // The verbatim source string is kept whenever it is not already the code's own name.
  if (defect && defectText && !(ctx.codeTexts.get(defect.code) ?? new Set()).has(defectText)) parts.push(`lỗi gốc: ${defectText}`);
  if (String(row.reference ?? '').trim()) parts.push(`mã bao ${String(row.reference).trim()}`);
  if (machine && !assetCode) parts.push(`máy ${machine}`);
  if (leader && detectedBy === null) parts.push(`leader ${leader}`);
  if (String(row.operator ?? '').trim()) parts.push(`operator ${String(row.operator).trim()}`);
  if (rule === 'default') parts.push(NO_QUANTITY_NOTE);
  const description = parts.filter((p) => p !== '').join(' · ');

  return {
    ok: errors.length === 0,
    errors,
    value: {
      ncId: nc,
      productCode,
      orgUnitCode,
      assetCode,
      defectCode: defect?.code ?? null,
      defectKind: defect ? (defect.viaCar ? 'curated' : defect.kind) : null,
      detectionPoint,
      uomCode: uom,
      quantity,
      quantityRule: rule,
      lotRef: String(row.batch_no ?? '').trim() || null,
      detectedDate: date,
      detectedBy,
      description
    }
  };
}

// Per code, the verbatim strings that already are its name (no 'lỗi gốc' needed).
export function buildCodeTexts(curated, qlnc) {
  const map = new Map();
  for (const c of curated) {
    map.set(c.car.trim(), new Set([oneLine(c.defect_en), oneLine(c.defect_vi), curatedCodeRow(c).name].filter(Boolean)));
  }
  for (const q of qlnc) map.set(q.code, new Set([q.name]));
  return map;
}

// code -> family tag, for chooseCandidate.
export function buildFamilyTags(curated) {
  return new Map(curated.map((c) => [c.car.trim(), familyTag(c.defect_vi)]));
}

// Normalised strings that match more than one curated code, with the code chosen per family.
export function ambiguities(rows, curated) {
  const direct = buildCuratedIndex(curated);
  const tags = buildFamilyTags(curated);
  const seen = new Map();
  for (const r of rows) {
    const key = normalise(oneLine(r.defect));
    const cands = direct.get(key);
    if (!cands || cands.length < 2) continue;
    const entry = seen.get(key) ?? { key, spellings: new Set(), candidates: cands, chosen: new Map() };
    entry.spellings.add(oneLine(r.defect));
    const f = String(r.family ?? '');
    const rec = entry.chosen.get(f) ?? { code: chooseCandidate(cands, f, tags), rows: 0 };
    rec.rows += 1;
    entry.chosen.set(f, rec);
    seen.set(key, entry);
  }
  return [...seen.values()].sort((a, b) => (a.key < b.key ? -1 : 1));
}

// Rows the importer takes, in issue-number order: NG only, (date, nc_id).
export function selectRows(rows) {
  return rows
    .filter((r) => String(r.judge).trim() === 'NG')
    .sort((a, b) => (a.issue_date < b.issue_date ? -1 : a.issue_date > b.issue_date ? 1 : a.nc_id < b.nc_id ? -1 : a.nc_id > b.nc_id ? 1 : 0));
}
