/*
 * The pure half of the historic non-conformance import (dev/nc-history-mapping.mjs):
 * CSV parsing with multiline quoted fields, normalisation, the alias table and
 * the per-row mapping. No database. The rows are synthetic.
 */

const test = require('node:test');
const assert = require('node:assert');

let m;
test.before(async () => {
  m = await import('../../dev/nc-history-mapping.mjs');
});

const CURATED = [
  { car: 'Q26001', defect_en: 'Hole', defect_vi: 'Lủng(VSC)', file_name: 'x' },
  { car: 'Q26044', defect_en: 'Missing a bag', defect_vi: '', file_name: 'x' },
  { car: 'Q26026', defect_en: 'BrokenFrayed yarn raschel', defect_vi: 'sờn', file_name: 'x' },
  { car: 'Q26004', defect_en: 'Wrong\nlabel', defect_vi: 'sai nhãn', file_name: 'x' },
  { car: 'Q26007', defect_en: 'Hole', defect_vi: 'Lủng(SC)', file_name: 'x' },
  { car: 'Q26039', defect_en: 'NG Air blower', defect_vi: '', file_name: 'x' }
];

function row(overrides = {}) {
  return {
    nc_id: '1-A', file_name: 'f.xlsx', label_no: 'L1', issue_date: '2025-09-17', reference: 'BAG1', batch_no: 'B-1',
    qty: '1800', judge: 'NG', defect: 'Hole', description: 'two holes', car: 'OB', machine_raw: 'm1', ng_qty: '3',
    leader: '', operator: '', family: 'SC', source: 'OQC', qty_unit: 'pcs', area: '', ...overrides
  };
}

function ctxFor(rows, extra = {}) {
  const { byKey, qlnc } = m.resolveDefects(rows, CURATED);
  return {
    defects: byKey,
    curatedCodes: new Set(CURATED.map((c) => c.car)),
    codeTexts: m.buildCodeTexts(CURATED, qlnc),
    assets: new Map([['M1', { assetCode: 'M1', orgUnitCode: 'SC-CUTTING-MTU' }]]),
    familyTags: m.buildFamilyTags(CURATED),
    employeesByName: new Map([['An Binh', ['7']], ['Twin', ['8', '9']]]),
    ...extra
  };
}

test('parseCsv keeps newlines and doubled quotes inside quoted fields', () => {
  const rows = m.parseCsv('a,b,c\r\n1,"line one\nline two","say ""hi"""\r\n,,\r\n3,,x\n');
  assert.deepStrictEqual(rows, [['a', 'b', 'c'], ['1', 'line one\nline two', 'say "hi"'], ['3', '', 'x']]);
  assert.throws(() => m.parseCsv('a\n"open'), /quoted/);
});

test('parseCsvObjects checks columns and record width', () => {
  assert.deepStrictEqual(m.parseCsvObjects('a,b\n1,2\n', ['a'], 't'), [{ a: '1', b: '2' }]);
  assert.throws(() => m.parseCsvObjects('a,b\n1,2\n', ['c'], 't'), /missing columns c/);
  assert.throws(() => m.parseCsvObjects('a,b\n1\n', ['a'], 't'), /record 2/);
});

test('normalise strips diacritics, đ, case, punctuation and spacing', () => {
  assert.strictEqual(m.normalise('  Đứt  SỢI (Raschel)! '), 'dut soi raschel');
  assert.strictEqual(m.normalise('NG sealing mouth (Auto)'), m.normalise('ng sealing mouth (auto)'));
  assert.strictEqual(m.normalise(null), '');
});

test('curated code names join English and Vietnamese on one line', () => {
  assert.deepStrictEqual(m.curatedCodeRow(CURATED[0]), { code: 'Q26001', name: 'Hole / Lủng(VSC)' });
  assert.deepStrictEqual(m.curatedCodeRow(CURATED[1]), { code: 'Q26044', name: 'Missing a bag' });
  assert.strictEqual(m.curatedCodeRow(CURATED[3]).name, 'Wrong label / sai nhãn');
});

test('every alias names a curated code in the real table shape', () => {
  assert.ok(m.ALIASES.length > 0);
  for (const [text, code, why] of m.ALIASES) {
    assert.ok(/^Q26\d{3}$/.test(code), text);
    assert.ok(why.length > 0, text);
  }
});

test('resolveDefects: curated by normalisation, alias, then QLNC numbered by sorted string', () => {
  const rows = [
    row({ defect: 'HOLE' }), row({ defect: 'lủng (vsc)' }), row({ defect: 'Missing bag' }),
    row({ defect: 'Zeta thing' }), row({ defect: 'Alpha thing' }), row({ defect: 'alpha  THING' })
  ];
  const { byKey, qlnc } = m.resolveDefects(rows, CURATED);
  assert.strictEqual(byKey.get('hole').code, 'Q26001'); // lowest; mapRow picks by family
  assert.strictEqual(byKey.get('lung vsc').kind, 'curated');
  assert.deepStrictEqual(qlnc.map((q) => [q.code, q.name]), [['QLNC-001', 'Alpha thing'], ['QLNC-002', 'Zeta thing']]);
  assert.strictEqual(byKey.get('alpha thing').code, 'QLNC-001');
  // a second resolution over the same rows is identical, whatever the row order
  const again = m.resolveDefects([...rows].reverse(), CURATED);
  assert.deepStrictEqual(again.qlnc.map((q) => [q.code, q.key]), qlnc.map((q) => [q.code, q.key]));
});

test('an ambiguous defect goes to the code tagged with the row family, else the lowest code', () => {
  const sc = row({ defect: 'Hole', family: 'SC' });
  const vsc = row({ defect: 'hole', family: 'vsc' });
  const mono = row({ defect: 'Hole', family: 'MONO' });
  const ctx = ctxFor([sc, vsc, mono]);
  assert.strictEqual(m.mapRow(sc, ctx).value.defectCode, 'Q26007');
  assert.strictEqual(m.mapRow(vsc, ctx).value.defectCode, 'Q26001');
  assert.strictEqual(m.mapRow(mono, ctx).value.defectCode, 'Q26001');
  assert.strictEqual(m.familyTag('Lủng(SC)'), 'SC');
  assert.strictEqual(m.familyTag('sai độ rộng'), null);
  const [one] = m.ambiguities([sc, vsc, mono], CURATED);
  assert.deepStrictEqual(one.candidates, ['Q26001', 'Q26007']);
  assert.deepStrictEqual([...one.chosen].map(([f, r]) => [f, r.code]).sort(), [['MONO', 'Q26001'], ['SC', 'Q26007'], ['vsc', 'Q26001']]);
});

test('quantityOf: ng_qty, then qty, then 1', () => {
  assert.deepStrictEqual(m.quantityOf(row({ ng_qty: '3', qty: '50' })), { quantity: 3, rule: 'ng_qty' });
  assert.deepStrictEqual(m.quantityOf(row({ ng_qty: '', qty: '50' })), { quantity: 50, rule: 'qty' });
  assert.deepStrictEqual(m.quantityOf(row({ ng_qty: '0', qty: '-2' })), { quantity: 1, rule: 'default' });
});

test('mapRow maps a plain row and ties it to the machine asset', () => {
  const r = row();
  const out = m.mapRow(r, ctxFor([r]));
  assert.ok(out.ok, out.errors.join());
  assert.strictEqual(out.value.productCode, 'FAM-SC');
  assert.strictEqual(out.value.uomCode, 'EA');
  assert.strictEqual(out.value.detectionPoint, 'final_inspection');
  assert.strictEqual(out.value.assetCode, 'M1');
  assert.strictEqual(out.value.orgUnitCode, 'SC-CUTTING-MTU');
  assert.strictEqual(out.value.defectCode, 'Q26007'); // family SC
  assert.strictEqual(out.value.defectKind, 'curated');
  assert.strictEqual(out.value.lotRef, 'B-1');
  assert.strictEqual(out.value.description, 'two holes · f.xlsx · label L1 · mã bao BAG1');
});

test('mapRow: org unit falls back to area then family, unknown machine goes into the description', () => {
  const a = row({ machine_raw: 'ZZ9', area: 'Raschel', family: 'VSC' });
  const out = m.mapRow(a, ctxFor([a]));
  assert.strictEqual(out.value.orgUnitCode, 'SC-RASCHEL');
  assert.strictEqual(out.value.assetCode, null);
  assert.match(out.value.description, /máy ZZ9/);
  const b = row({ machine_raw: '', area: '', family: 'MONO', qty_unit: 'm' });
  const outB = m.mapRow(b, ctxFor([b]));
  assert.strictEqual(outB.value.orgUnitCode, 'TX');
  assert.strictEqual(outB.value.uomCode, 'M');
});

test('mapRow: a curated code in car wins; the original defect text is kept', () => {
  const r = row({ car: 'Q26004', defect: 'Some other words' });
  const out = m.mapRow(r, ctxFor([r]));
  assert.strictEqual(out.value.defectCode, 'Q26004');
  assert.match(out.value.description, /lỗi gốc: Some other words/);
});

test('mapRow: an aliased spelling keeps its original text, an exact one does not', () => {
  const aliased = row({ defect: 'Missing bag' });
  assert.match(m.mapRow(aliased, ctxFor([aliased])).value.description, /lỗi gốc: Missing bag/);
  assert.strictEqual(m.mapRow(aliased, ctxFor([aliased])).value.defectKind, 'alias');
  const exact = row({ defect: 'Hole' });
  assert.doesNotMatch(m.mapRow(exact, ctxFor([exact])).value.description, /lỗi gốc/);
});

test('mapRow: leader must match exactly one Employee; operator is always in the description', () => {
  const one = row({ leader: 'An Binh', operator: 'Op Eight' });
  const outOne = m.mapRow(one, ctxFor([one]));
  assert.strictEqual(outOne.value.detectedBy, '7');
  assert.match(outOne.value.description, /operator Op Eight/);
  assert.doesNotMatch(outOne.value.description, /leader/);
  for (const leader of ['Twin', 'Nobody']) {
    const r = row({ leader });
    const out = m.mapRow(r, ctxFor([r]));
    assert.strictEqual(out.value.detectedBy, null);
    assert.match(out.value.description, new RegExp(`leader ${leader}`));
  }
});

test('mapRow: no quantity gives 1 and says so', () => {
  const r = row({ qty: '', ng_qty: '' });
  const out = m.mapRow(r, ctxFor([r]));
  assert.strictEqual(out.value.quantity, 1);
  assert.match(out.value.description, /\(file gốc không ghi số lượng\)/);
});

test('mapRow reports every reason a row cannot be mapped', () => {
  const r = row({ family: 'ZZ', qty_unit: 'kg', source: 'XX', issue_date: '17/09/2025', defect: 'Unseen' });
  const ctx = ctxFor([r]);
  ctx.defects = new Map();
  const out = m.mapRow(r, ctx);
  assert.strictEqual(out.ok, false);
  assert.strictEqual(out.errors.length, 5);
});

test('selectRows drops OK rows and orders by date then nc_id', () => {
  const picked = m.selectRows([
    row({ nc_id: 'b', issue_date: '2025-01-02' }), row({ nc_id: 'z', judge: 'OK' }),
    row({ nc_id: 'a', issue_date: '2025-01-02' }), row({ nc_id: 'c', issue_date: '2025-01-01' })
  ]);
  assert.deepStrictEqual(picked.map((r) => r.nc_id), ['c', 'a', 'b']);
});

// ---------------------------------------------------------------------------
// Incremental QLNC numbering
// ---------------------------------------------------------------------------

const incRows = () => [
  row({ defect: 'Sensor phát hiện mở bao' }),
  row({ defect: 'Không dọn quang' }),
  row({ defect: 'Áp suất' }),
  row({ defect: 'Appearance' })
];

test('resolveDefects: without opts the QLNC numbering is unchanged', () => {
  const { byKey, qlnc } = m.resolveDefects(incRows(), CURATED);
  assert.deepStrictEqual(qlnc.map((q) => q.code), ['QLNC-001', 'QLNC-002', 'QLNC-003', 'QLNC-004']);
  assert.deepStrictEqual(qlnc.map((q) => q.key), ['ap suat', 'appearance', 'khong don quang', 'sensor phat hien mo bao']);
  assert.strictEqual(byKey.get('appearance').kind, 'qlnc');
  const partial = m.resolveDefects(incRows(), CURATED, {});
  assert.deepStrictEqual(partial.qlnc.map((q) => q.code), qlnc.map((q) => q.code));
});

test('resolveDefects: a name already in the app reuses its code and is not created', () => {
  const existing = new Map([['khong don quang', 'QLNC-005']]);
  const { byKey, qlnc } = m.resolveDefects(incRows(), CURATED, { existing, nextQlnc: 72 });
  assert.deepStrictEqual(byKey.get('khong don quang'), { kind: 'existing', code: 'QLNC-005' });
  assert.ok(!qlnc.some((q) => q.key === 'khong don quang'));
  assert.strictEqual(qlnc.length, 3);
});

test('resolveDefects: new names continue after the highest existing code', () => {
  const rows = [row({ defect: 'Không dọn quang' }), row({ defect: 'Sensor phát hiện mở bao' })];
  const { byKey, qlnc } = m.resolveDefects(rows, CURATED, { existing: new Map([['appearance', 'QLNC-071']]), nextQlnc: 72 });
  assert.deepStrictEqual(qlnc.map((q) => q.code), ['QLNC-072', 'QLNC-073']);
  assert.strictEqual(byKey.get('khong don quang').code, 'QLNC-072');
  assert.strictEqual(byKey.get('sensor phat hien mo bao').code, 'QLNC-073');
});

test('resolveDefects: incremental allocation is deterministic and in sorted-key order', () => {
  const opts = { existing: new Map([['appearance', 'QLNC-010']]), nextQlnc: 11 };
  const a = m.resolveDefects(incRows(), CURATED, opts);
  const b = m.resolveDefects(incRows(), CURATED, opts);
  const c = m.resolveDefects([...incRows()].reverse(), CURATED, opts);
  const codes = (r) => r.qlnc.map((q) => `${q.key}=${q.code}`);
  assert.deepStrictEqual(codes(a), ['ap suat=QLNC-011', 'khong don quang=QLNC-012', 'sensor phat hien mo bao=QLNC-013']);
  assert.deepStrictEqual(codes(b), codes(a));
  assert.deepStrictEqual(codes(c), codes(a));
});

test('existingQlncIndex: max + 1, lowest code per name, diacritics-insensitive, junk suffix ignored', () => {
  const idx = m.existingQlncIndex([
    { code: 'QLNC-009', name: 'Áp suất' },
    { code: 'QLNC-003', name: 'ap suat' },
    { code: 'QLNC-071', name: 'Appearance' },
    { code: 'QLNC-999X', name: 'Không dọn quang' },
    { code: 'Q26001', name: 'Hole' }
  ]);
  assert.strictEqual(idx.nextQlnc, 72);
  assert.strictEqual(idx.existing.get('ap suat'), 'QLNC-003');
  assert.strictEqual(idx.existing.get('appearance'), 'QLNC-071');
  assert.ok(!idx.existing.has('khong don quang'));
  assert.strictEqual(idx.names.get('QLNC-009'), 'Áp suất');
  assert.strictEqual(m.existingQlncIndex([]).nextQlnc, 1);
  const rev = m.existingQlncIndex([{ code: 'QLNC-003', name: 'ap suat' }, { code: 'QLNC-009', name: 'Áp suất' }]);
  assert.strictEqual(rev.existing.get('ap suat'), 'QLNC-003');
});

test('qlncCollisions: only a different name on a taken code collides', () => {
  const db = [{ code: 'QLNC-001', name: 'Áp suất' }, { code: 'QLNC-002', name: 'Appearance' }];
  const out = m.qlncCollisions([
    { code: 'QLNC-001', name: 'AP SUAT' },
    { code: 'QLNC-002', name: 'Không dọn quang' },
    { code: 'QLNC-003', name: 'Sensor phát hiện mở bao' }
  ], db);
  assert.deepStrictEqual(out, [{ code: 'QLNC-002', name: 'Không dọn quang', dbName: 'Appearance' }]);
});
