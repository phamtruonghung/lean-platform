// Faithful JS port of the Dart tem-reading rules, the single source of truth for
// the decode and e2e sections. Node imports it; the bench page loads the same
// file as an ES module (served at /__bench/halves.mjs).
//
// Mirrors:
//   frontend/lib/widgets/app_scan_field.dart   AppScanField.normalize   (135)
//   frontend/lib/platform/label_scan.dart      LabelScan.parse          (120-213)
//                                              _parseTem                (238-256)
//                                              _looksLikeCode / Qty     (216, 222)
//                                              _cleanValue / _normaliseKey (258-272)
//                                              LabelIdentity.read       (320-332)
//                                              _fieldsOf                (382-396)
//                                              LabelPair.read           (360-377)
//   frontend/lib/widgets/app_camera_scan.dart  _collect                 (292-319)

const PRODUCT_KEYS = new Set([ // label_scan.dart:66
  'material', 'materialnr', 'materialno', 'materialnumber', 'matnr', 'mat', 'artnr',
  'artikel', 'artikelnummer', 'item', 'code', 'mavt', 'mavattu', 'product', 'productno',
  'productcode', 'sanpham', 'mahang',
]);
const BATCH_KEYS = new Set([ // label_scan.dart:89
  'batch', 'batchno', 'batchnumber', 'batchid', 'charge', 'charg', 'lot', 'lotnr', 'lotno',
  'loso', 'solo',
]);
const QUANTITY_KEYS = new Set(['menge', 'qty', 'qnt', 'quantity', 'amount', 'soluong', 'sl']); // :104

// app_scan_field.dart:135
export function normalize(raw) {
  let kept = '';
  for (const ch of raw) {
    const rune = ch.codePointAt(0);
    if (rune < 0x20 || rune === 0x7f) continue;
    if (rune === 0xfeff || rune === 0x200b || rune === 0x200c || rune === 0x200d || rune === 0x2060) continue;
    kept += ch;
  }
  return kept.trim();
}

const looksLikeCode = (value) => value.length > 0 && /[0-9]/.test(value); // :216
const looksLikeQty = (value) => /^\d+(?:[.,]\d+)?$/.test(value.trim()); // :222
const normaliseKey = (key) => key.toLowerCase().replace(/[^a-z0-9]/g, ''); // :258

// :263
function cleanValue(value) {
  let v = value.trim();
  while (v.endsWith(';') || v.endsWith(',') || v.endsWith(')')) v = v.substring(0, v.length - 1).trim();
  if (v.startsWith('"') && v.endsWith('"') && v.length >= 2) v = v.substring(1, v.length - 1).trim();
  return v;
}

const scan = (raw, o = {}) => ({
  raw,
  productCode: o.productCode ?? null,
  batch: o.batch ?? null,
  quantity: o.quantity ?? null,
  guessed: o.guessed ?? false,
  get hasProductCode() { return (this.productCode ?? '') !== ''; },
  get hasBatch() { return (this.batch ?? '') !== ''; },
  get hasQuantity() { return (this.quantity ?? '') !== ''; },
});

// :238
function parseTem(raw) {
  if (raw.length < 3 || !raw.startsWith('*') || !raw.endsWith('*')) return null;
  const fields = raw.split('*').filter((f) => f.trim() !== '').map(cleanValue);
  if (fields.length === 0) return null;
  const productCode = fields[0];
  if (!looksLikeCode(productCode)) return null;
  const batch = fields.length > 1 ? fields[1] : null;
  if (batch !== null && !looksLikeCode(batch)) return null;
  const third = fields.length > 2 ? fields[2] : '';
  return scan(raw, { productCode, batch, quantity: looksLikeQty(third) ? third : null });
}

// :120
export function parseLabel(text) {
  const raw = text.trim();
  if (raw === '') return scan('');
  let productCode = null, batch = null, quantity = null;
  const marked = raw
    .replaceAll('?', ';')
    .replace(/\s+(?=[A-Za-zÀ-ỹ][A-Za-zÀ-ỹ0-9_\-.]{0,20}\s*[:=])/g, ';');
  const segments = [];
  for (const part of marked.split(/[;&|\r\n\t]+/)) {
    const segment = part.trim();
    if (segment === '') continue;
    segments.push(segment);
    const m = /^([A-Za-zÀ-ỹ][A-Za-zÀ-ỹ0-9 _\-./]{0,24})\s*[:=]\s*(.+)$/.exec(segment);
    if (m === null) continue;
    const key = normaliseKey(m[1]);
    const value = cleanValue(m[2]);
    if (value === '') continue;
    if (PRODUCT_KEYS.has(key) && productCode === null) productCode = value;
    if (BATCH_KEYS.has(key) && batch === null) batch = value;
    if (QUANTITY_KEYS.has(key) && quantity === null && looksLikeQty(value)) quantity = value;
  }
  if (productCode !== null || batch !== null || quantity !== null) {
    return scan(raw, { productCode, batch, quantity });
  }
  const tem = parseTem(raw);
  if (tem !== null) return tem;

  const tokens = segments.filter((s) => !s.includes('://'));
  if (tokens.length === 1 && tokens[0].includes('/')) {
    const parts = tokens[0].split('/');
    if (parts.length === 2 && parts[0].trim() !== '' && parts[1].trim() !== '') {
      return scan(raw, { productCode: cleanValue(parts[0]), batch: cleanValue(parts[1]), guessed: true });
    }
  }
  if (tokens.length === 1) {
    const value = cleanValue(tokens[0]);
    if (!looksLikeCode(value)) return scan(raw);
    return scan(raw, { batch: value, guessed: true });
  }
  if (tokens.length >= 2) {
    const product = cleanValue(tokens[0]);
    const lot = cleanValue(tokens[1]);
    if (!looksLikeCode(product) || !looksLikeCode(lot)) return scan(raw);
    const third = tokens.length > 2 ? cleanValue(tokens[2]) : '';
    return scan(raw, { productCode: product, batch: lot, quantity: looksLikeQty(third) ? third : null, guessed: true });
  }
  return scan(raw);
}

// :382
function fieldsOf(text) {
  const trimmed = text.trim();
  if (trimmed === '') return null;
  const parts = trimmed.split('*').map((p) => p.trim());
  while (parts.length > 0 && parts[0] === '') parts.shift();
  while (parts.length > 0 && parts[parts.length - 1] === '') parts.pop();
  if (parts.length === 0 || parts.some((p) => p === '')) return null;
  return parts;
}

// :320. `kind` is an addition (not in Dart): 'printed' for S<serial>, 'dm' for the two-field symbol.
export function readIdentity(text) {
  const trimmed = text.replace('﻿', '').trim();
  const printed = /^S([0-9]{4,})$/.exec(trimmed);
  if (printed !== null) return { raw: trimmed, description: null, id: printed[1], kind: 'printed' };
  const fields = fieldsOf(text);
  if (fields === null || fields.length !== 2) return null;
  const id = fields[1];
  if (!/^[0-9]{4,}$/.test(id)) return null;
  if (fields[0] === '') return null;
  return { raw: text.trim(), description: fields[0], id, kind: 'dm' };
}

// :360
export function readPair(codes) {
  let fields = null, identity = null;
  for (const code of codes) {
    if (fields === null) {
      const s = parseLabel(code);
      if (s.hasProductCode && s.hasQuantity) { fields = s; continue; }
    }
    if (identity === null) {
      const r = readIdentity(code);
      if (r !== null) identity = r;
    }
  }
  return { fields, identity, isComplete: fields !== null && identity !== null };
}

// app_camera_scan.dart:292 `_collect`, as a small accumulator. add(payloads) returns
// true when the tem is complete. `codes` is the kept list (_codes).
export function newCollector() {
  const codes = [];
  return {
    codes,
    complete: false,
    add(payloads) {
      let added = false;
      for (const raw of payloads) {
        const code = normalize(raw);
        if (code === '' || codes.includes(code)) continue;
        const probe = readPair([code]);
        if (probe.fields === null && probe.identity === null) continue;
        codes.push(code);
        added = true;
      }
      if (!added) return this.complete;
      if (readPair(codes).isComplete) this.complete = true;
      return this.complete;
    },
  };
}

// What one frame's payloads amount to, for hit rates (no payload text is returned).
export function frameHalves(payloads) {
  const codes = [];
  for (const raw of payloads) {
    const code = normalize(raw);
    if (code === '' || codes.includes(code)) continue;
    const probe = readPair([code]);
    if (probe.fields === null && probe.identity === null) continue;
    codes.push(code);
  }
  const pair = readPair(codes);
  return {
    fields: pair.fields !== null,
    identity: pair.identity !== null,
    both: pair.isComplete,
    // Independent of which payload came first: did any kept payload read as the identity DataMatrix / the printed serial?
    idDm: codes.some((c) => readIdentity(c)?.kind === 'dm'),
    idSerial: codes.some((c) => readIdentity(c)?.kind === 'printed'),
  };
}

// Startup self-check against the Dart examples (label_pair_test.dart, camera_pair_test.dart).
export function selfCheck() {
  const F = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
  const I = '*CX-40 X 30 X26*15987259*';
  const fail = (m) => { throw new Error('halves.mjs self-check failed: ' + m); };
  const half = (s) => { const p = readPair([s]); return p.fields ? 'fields' : p.identity ? 'identity' : 'neither'; };
  const expectHalf = (s, want) => { const got = half(s); if (got !== want) fail(`${JSON.stringify(s)} -> ${got}, want ${want}`); };
  expectHalf(F, 'fields');
  expectHalf(I, 'identity');
  expectHalf('S15987259', 'identity');
  expectHalf('Q1800', 'neither');
  expectHalf('Q100', 'neither');
  expectHalf('7194-3475-3A', 'neither');
  expectHalf('not a tem', 'neither');
  if (readIdentity(F) !== null) fail('fields payload read as identity');
  if (readIdentity('*PLAS8NN010T0195.*095L-21614*') !== null) fail('material-and-lot read as identity');
  const id = readIdentity(I);
  if (!id || id.description !== 'CX-40 X 30 X26' || id.id !== '15987259') fail('identity fields');
  const p = readPair([I, F]);
  if (!p.isComplete || p.fields.productCode !== 'PLAS8NN005TU120' || p.fields.batch !== '095L-32824' ||
      p.fields.quantity !== '1800' || p.identity.id !== '15987259') fail('pair [identity, fields]');
  if (!readPair([F, 'S15987259']).isComplete) fail('pair [fields, S-serial]');
  if (readPair([F]).identity !== null || readPair([I]).fields !== null || readPair([]).isComplete) fail('half pairs');
  if (readPair([F, 'Q1800']).isComplete || readPair(['Q1800', 'Q100']).isComplete) fail('linear codes made a pair');
  const bag = readPair(['*PLAS8NN005T0245.*095L-32775*100*PC*09*', '*ABAG-34X45*15986227*']);
  if (!bag.isComplete || bag.fields.productCode !== 'PLAS8NN005T0245.' || bag.identity.description !== 'ABAG-34X45') fail('bag pair');
  // _collect: [S-serial, Q1800] is not a tem; decoys are dropped, order independent.
  const c = newCollector();
  if (c.add(['Q1800', '7194-3475-3A', 'S15987259'])) fail('collect completed on identity + decoys');
  if (!c.add(['​' + F + '\r\n']) || c.codes.length !== 2) fail('collect did not complete / keep exactly two halves');
  if (normalize(' ﻿A\u001d12​ ') !== 'A12') fail('normalize');
}
