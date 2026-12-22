/*
 * production/sap-source.js against a fixture of sap.zppfacman (issue #715).
 * MTU_DATABASE_URL points at the dev database, where this file stands schema
 * `sap` up from test/fixtures/sap-schema.sql (same approach as kpi.test.js).
 */
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const { ownerPool, ownerUrl } = require('../helpers/owner');

let pool;
let source;
let closeMtuPool;

const PARAMS = {
  teamLeaderEmployeeNos: ['900170', '900092'],
  workCentrePrefix: 'MTU',
  validFrom: '2026-10-01',
  validTo: null
};

async function seedFile(name, loadedAt) {
  await pool.query('INSERT INTO sap.zppfacman_file (file_name, status, loaded_at) VALUES ($1, $2, $3)', [name, 'ok', loadedAt]);
}
let rowNo = 0;
async function seedRow(file, { confirmation, counter, date, time = '08:00:00', employee = 900170, wc = 'MTU01', qty = 100 }) {
  await pool.query(
    `INSERT INTO sap.zppfacman (file_name, row_no, confirmation, counter, batch, material, uom, sap_user,
       employee_id, work_center, yield, qty_kg, date_cet, time_cet)
     VALUES ($1, $2, $3, $4, 'B1', 'M1', 'PC', 'x', $5, $6, $7, 1.5, $8, $9)`,
    [file, ++rowNo, confirmation, counter, employee, wc, qty, date, time]
  );
}

test.before(async () => {
  process.env.MTU_DATABASE_URL = ownerUrl();
  source = require('../../src/modules/production/sap-source');
  ({ closeMtuPool } = require('../../src/platform/mtu-db'));
  pool = ownerPool();
  await pool.query('DROP SCHEMA IF EXISTS sap CASCADE');
  await pool.query(fs.readFileSync(path.join(__dirname, '..', 'fixtures', 'sap-schema.sql'), 'utf8'));
  await seedFile('daily_a.xlsx', '2026-12-02T01:00:00Z');
  await seedFile('monthly.xlsx', '2026-12-05T01:00:00Z');
  await seedFile('daily_b.xlsx', '2026-12-03T01:00:00Z');
});

test.after(async () => {
  await pool.query('DROP SCHEMA IF EXISTS sap CASCADE');
  await pool.end();
  await closeMtuPool();
});

test('a declaration in two files is one row carrying the earliest loaded_at', async () => {
  await seedRow('monthly.xlsx', { confirmation: 1001, counter: 1, date: '2026-12-01' });
  await seedRow('daily_a.xlsx', { confirmation: 1001, counter: 1, date: '2026-12-01' });
  const rows = await source.poolRows({ ...PARAMS, from: '2026-12-01', to: '2026-12-01' });
  assert.strictEqual(rows.length, 1);
  const [row] = rows;
  assert.strictEqual(row.confirmation, '1001');
  assert.strictEqual(row.counter, '1');
  assert.strictEqual(row.loadedAt.toISOString(), '2026-12-02T01:00:00.000Z');
  assert.deepStrictEqual(
    [row.workCentre, row.productCode, row.batch, row.quantity, row.qtyKg, row.declaredByEmployeeNo],
    ['MTU01', 'M1', 'B1', 100, 1.5, '900170']
  );
});

test('only the pool Team Leaders on the prefix are in the pool', async () => {
  await seedRow('daily_a.xlsx', { confirmation: 2001, counter: 1, date: '2026-12-10', wc: 'FS01' });
  await seedRow('daily_a.xlsx', { confirmation: 2002, counter: 1, date: '2026-12-10', employee: 555555 });
  await seedRow('daily_a.xlsx', { confirmation: 2003, counter: 1, date: '2026-12-10', employee: 900092 });
  const rows = await source.poolRows({ ...PARAMS, from: '2026-12-10', to: '2026-12-10' });
  assert.deepStrictEqual(rows.map((r) => r.confirmation), ['2003']);
});

test('valid_to excludes rows declared after it, inclusive of the day itself', async () => {
  await seedRow('daily_a.xlsx', { confirmation: 3001, counter: 1, date: '2026-12-15' });
  await seedRow('daily_a.xlsx', { confirmation: 3002, counter: 1, date: '2026-12-16' });
  const rows = await source.poolRows({ ...PARAMS, validTo: '2026-12-15', from: '2026-12-15', to: '2026-12-20' });
  assert.deepStrictEqual(rows.map((r) => r.confirmation), ['3001']);
  const before = await source.poolRows({ ...PARAMS, validFrom: '2026-12-16', from: '2026-12-15', to: '2026-12-16' });
  assert.deepStrictEqual(before.map((r) => r.confirmation), ['3002']);
});

test('CET and CEST dates convert to plant time, and the plant date drives the range', async () => {
  // 2026-07-15 is CEST (UTC+2): 20:30 CEST = 18:30Z = 01:30 on the 16th, plant time.
  await seedRow('daily_a.xlsx', { confirmation: 4001, counter: 1, date: '2026-07-15', time: '20:30:00' });
  // 2026-12-15 is CET (UTC+1): 20:30 CET = 19:30Z = 02:30 on the 16th, plant time.
  await seedRow('daily_a.xlsx', { confirmation: 4002, counter: 1, date: '2026-12-15', time: '20:30:00' });
  const params = { ...PARAMS, validFrom: '2026-07-01' };
  const [summer] = await source.poolRows({ ...params, from: '2026-07-16', to: '2026-07-16' });
  assert.strictEqual(summer.confirmation, '4001');
  assert.strictEqual(summer.declaredAt.toISOString(), '2026-07-15T18:30:00.000Z');
  assert.deepStrictEqual(await source.poolRows({ ...params, from: '2026-07-15', to: '2026-07-15' }), []);
  const [winter] = await source.poolRows({ ...params, from: '2026-12-16', to: '2026-12-16' });
  assert.strictEqual(winter.confirmation, '4002');
  assert.strictEqual(winter.declaredAt.toISOString(), '2026-12-15T19:30:00.000Z');
});

test('a row just over the CET and plant midnight boundary is still included by the date pre-filter', async () => {
  // 2026-12-20 23:30 CET = 22:30Z = 05:30 on the 21st, plant time: date_cet is the 20th, plant date the 21st.
  await seedRow('daily_a.xlsx', { confirmation: 5001, counter: 1, date: '2026-12-20', time: '23:30:00' });
  // 2026-12-22 03:00 CET = 02:00Z = 09:00 on the 22nd: same date both sides.
  await seedRow('daily_a.xlsx', { confirmation: 5002, counter: 1, date: '2026-12-22', time: '03:00:00' });
  const rows = await source.poolRows({ ...PARAMS, from: '2026-12-21', to: '2026-12-21' });
  assert.deepStrictEqual(rows.map((r) => r.confirmation), ['5001']);
});

test('pool listing requires a bounded range', async () => {
  await assert.rejects(source.poolRows({ ...PARAMS }), /bounded/);
  await assert.rejects(source.poolRows({ ...PARAMS, from: '2026-12-01' }), /bounded/);
});

test('existingKeys omits a key SAP no longer holds', async () => {
  const keys = [{ confirmation: '1001', counter: '1', productionDate: '2026-12-01' },
    { confirmation: '9999', counter: '1', productionDate: '2026-12-01' }];
  const found = await source.existingKeys(keys);
  assert.deepStrictEqual([...found], ['1001:1']);
  assert.deepStrictEqual([...(await source.existingKeys([]))], []);
  await pool.query("DELETE FROM sap.zppfacman WHERE confirmation = 1001");
  assert.strictEqual((await source.existingKeys(keys)).size, 0);
});

test('a failing query is reported as unavailable', async () => {
  await pool.query('ALTER TABLE sap.zppfacman RENAME TO zppfacman_x');
  try {
    await assert.rejects(source.poolRows({ ...PARAMS, from: '2026-12-01', to: '2026-12-02' }), (e) => source.isSapUnavailable(e) && e.status === 503);
    await assert.rejects(source.existingKeys([{ confirmation: '1', counter: '1', productionDate: '2026-12-01' }]), source.isSapUnavailable);
  } finally {
    await pool.query('ALTER TABLE sap.zppfacman_x RENAME TO zppfacman');
  }
});

test('with MTU_DATABASE_URL unset the source is unavailable', async () => {
  const saved = process.env.MTU_DATABASE_URL;
  delete process.env.MTU_DATABASE_URL;
  try {
    await assert.rejects(source.poolRows({ ...PARAMS, from: '2026-12-01', to: '2026-12-02' }), (e) => source.isSapUnavailable(e) && e.code === 'sap_unavailable');
  } finally {
    process.env.MTU_DATABASE_URL = saved;
  }
});

test('poolRowsByKeys finds a row by its key within the date bound', async () => {
  const keys = [{ confirmation: '5002', counter: '1' }, { confirmation: '9', counter: '9' }];
  const rows = await source.poolRowsByKeys({ ...PARAMS, sinceDate: '2026-12-01', keys });
  assert.deepStrictEqual(rows.map((r) => r.confirmation), ['5002']);
  assert.deepStrictEqual(await source.poolRowsByKeys({ ...PARAMS, sinceDate: '2026-12-01', keys: [] }), []);
  await assert.rejects(source.poolRowsByKeys({ ...PARAMS, keys }), /sinceDate/);
});

test('poolRowsByKeys does not match a row whose date_cet is before the bound (intended trade-off)', async () => {
  // 5002 has date_cet 2026-12-22: sinceDate 2026-12-24 gives a floor of 2026-12-23, so it is out of reach.
  const keys = [{ confirmation: '5002', counter: '1' }];
  assert.deepStrictEqual(await source.poolRowsByKeys({ ...PARAMS, sinceDate: '2026-12-24', keys }), []);
  // The floor is sinceDate - 1 (CET vs plant date): sinceDate 2026-12-23 still finds it.
  assert.strictEqual((await source.poolRowsByKeys({ ...PARAMS, sinceDate: '2026-12-23', keys })).length, 1);
});

test('existingKeys is bounded by the keys production dates (intended trade-off)', async () => {
  await seedRow('daily_a.xlsx', { confirmation: 6001, counter: 1, date: '2026-12-10' });
  const at = (productionDate) => [{ confirmation: '6001', counter: '1', productionDate }];
  assert.deepStrictEqual([...(await source.existingKeys(at('2026-12-10')))], ['6001:1']);
  assert.deepStrictEqual([...(await source.existingKeys(at('2026-12-12')))], ['6001:1']); // min - 2
  assert.deepStrictEqual([...(await source.existingKeys(at('2026-12-09')))], ['6001:1']); // max + 1
  // A key whose row sits outside [min - 2, max + 1] is not matched, so it would read as void.
  assert.strictEqual((await source.existingKeys(at('2026-12-13'))).size, 0);
  assert.strictEqual((await source.existingKeys(at('2026-12-08'))).size, 0);
});
