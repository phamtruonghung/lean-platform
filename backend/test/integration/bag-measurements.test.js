/*
 * The bag measurement over HTTP (issue #672, spec docs/specs/carton-qc-check.md):
 * an inspector records a measurement of one bag by scanning its tem, and cancels
 * one made in error — against a real database and a real local session, with the
 * same fixtures as carton-qc.test.js (copied, since that file runs its own hooks).
 *
 * Needs a database with every migration applied. Set DATABASE_URL first.
 */

const test = require('node:test');
const assert = require('node:assert');
const { tokenFor } = require('../helpers/session');

const TIMEZONE = 'Asia/Ho_Chi_Minh';
const PRODUCTION_DATE = '2026-06-08';
const OPENED_AT = '2026-06-08T01:15:00Z';

let server;
let base;
let pool;
let closePool;

const insertedAccountIds = [];
const insertedRoleIds = [];
const insertedSiteIds = [];
const insertedOrgUnitIds = [];
const insertedShiftDefinitionIds = [];
const insertedShiftInstanceIds = [];
const insertedCartonIds = [];

let site;
let section;
let shiftInstance;
let recorder; // DISPLAY + RECORD
let viewer; // DISPLAY only
let nobody; // neither

let counter = 0;
function next() {
  counter += 1;
  return `${process.pid}${String(counter).padStart(4, '0')}`;
}

async function json(response) {
  return { status: response.status, body: await response.json() };
}

async function get(account, path) {
  return json(await fetch(`${base}/api/production${path}`, { headers: account.token }));
}

async function post(account, path, body) {
  return json(
    await fetch(`${base}/api/production${path}`, {
      method: 'POST',
      headers: { ...account.token, 'content-type': 'application/json' },
      body: JSON.stringify(body)
    })
  );
}

// An Account holding exactly the named permission codes, through a Role of its
// own that this file deletes again. No Grant: the carton QC routes are not
// scoped to a Section (spec, "Scope of reach").
async function insertAccount({ name = 'QC Test Account', permissions = [] } = {}) {
  const subject = `cqcacct${next()}`;
  const { rows: [account] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status)
     VALUES ($1, $2, 'operator', $3, TRUE, 'approved') RETURNING id`,
    [`${subject}@example.com`, name, subject]
  );
  insertedAccountIds.push(account.id);
  if (permissions.length > 0) {
    const { rows: [role] } = await pool.query(
      `INSERT INTO app_roles (code, name) VALUES ($1, 'Carton QC test role') RETURNING id`,
      [`CQCT${next()}`]
    );
    insertedRoleIds.push(role.id);
    for (const code of permissions) {
      await pool.query('INSERT INTO app_role_permissions (app_role_id, permission_code) VALUES ($1, $2)', [role.id, code]);
    }
    await pool.query('INSERT INTO app_user_roles (app_user_id, app_role_id) VALUES ($1, $2)', [account.id, role.id]);
  }
  return { id: account.id, name, token: { authorization: `Bearer ${await tokenFor(subject)}` } };
}

async function insertSite() {
  const { rows: [row] } = await pool.query(
    `INSERT INTO sites (code, name, timezone) VALUES ($1, 'Carton QC Test Site', $2) RETURNING id`,
    [`CQCS${next()}`, TIMEZONE]
  );
  insertedSiteIds.push(row.id);
  return row;
}

async function insertSection(siteId, name = 'QC Section') {
  const { rows: [department] } = await pool.query(
    `INSERT INTO org_units (site_id, parent_id, code, name, unit_type)
     VALUES ($1, NULL, $2, 'QC Department', 'department') RETURNING id`,
    [siteId, `CQCD${next()}`]
  );
  insertedOrgUnitIds.push(department.id);
  const { rows: [row] } = await pool.query(
    `INSERT INTO org_units (site_id, parent_id, code, name, unit_type)
     VALUES ($1, $2, $3, $4, 'section') RETURNING id`,
    [siteId, department.id, `CQCU${next()}`, name]
  );
  insertedOrgUnitIds.push(row.id);
  return row;
}

async function insertShiftInstance(siteId, orgUnitId, productionDate = PRODUCTION_DATE) {
  const { rows: [definition] } = await pool.query(
    `INSERT INTO shift_definitions (site_id, code, name, start_time, duration_minutes, break_minutes)
     VALUES ($1, $2, 'Day shift', '06:00', 480, 30) RETURNING id`,
    [siteId, `CQCSD${next()}`]
  );
  insertedShiftDefinitionIds.push(definition.id);
  const { rows: [row] } = await pool.query(
    `INSERT INTO shift_instances
       (site_id, org_unit_id, shift_definition_id, production_date, starts_at, ends_at, planned_production_minutes)
     VALUES ($1, $2, $3, $4, ($4::date + time '06:00') AT TIME ZONE $5,
             ($4::date + time '14:00') AT TIME ZONE $5, 450)
     RETURNING id`,
    [siteId, orgUnitId, definition.id, productionDate, TIMEZONE]
  );
  insertedShiftInstanceIds.push(row.id);
  return row;
}

// A carton in the state asked for: 'open', 'complete' (scanned = expected) or
// 'cancelled'. `openedAt` is always explicit.
async function insertCarton({
  shift = shiftInstance,
  status = 'open',
  openedAt = OPENED_AT,
  productCode = 'PLAS8NN005TU120',
  batch = '095L-QC',
  declaredQuantity = 300,
  expectedBags = 3,
  openedBy = recorder
} = {}) {
  const complete = status === 'complete';
  const cancelled = status === 'cancelled';
  const { rows: [row] } = await pool.query(
    `INSERT INTO production_output_cartons
       (site_id, org_unit_id, shift_instance_id, product_code, batch, declared_quantity,
        expected_bags, scanned_bags, status, label_id, label_raw, opened_at, completed_at,
        opened_by_account_id, cancelled_at, cancelled_by_account_id, cancel_reason)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, 'raw', $11::timestamptz,
             CASE WHEN $12::boolean THEN $11::timestamptz + interval '10 minutes' END,
             $13::bigint,
             CASE WHEN $14::boolean THEN $11::timestamptz + interval '20 minutes' END,
             CASE WHEN $14::boolean THEN $13::bigint END,
             CASE WHEN $14::boolean THEN 'scanned by mistake' END)
     RETURNING id`,
    [
      site.id, section.id, shift.id, productCode, batch, declaredQuantity, expectedBags,
      complete ? expectedBags : 0, status, `QCC${next()}`, openedAt, complete, openedBy.id, cancelled
    ]
  );
  insertedCartonIds.push(row.id);
  return row;
}

async function insertBag(carton, { quantity = 100, scannedAt = OPENED_AT, scannedBy = recorder, shift = shiftInstance } = {}) {
  const { rows: [row] } = await pool.query(
    `INSERT INTO production_output_bags
       (carton_id, shift_instance_id, product_code, batch, quantity, label_id, label_raw,
        scanned_at, scanned_by_account_id)
     VALUES ($1, $2, 'PLAS8NN005TU120', '095L-QC', $3, $4, 'raw', $5, $6) RETURNING id, label_id`,
    [carton.id, shift.id, quantity, `QCB${next()}`, scannedAt, scannedBy.id]
  );
  return row;
}

test.before(async () => {
  process.env.BACKEND_PORT = '0';

  ({ server } = require('../../src/index'));
  ({ closePool } = require('../../src/platform/db'));
  pool = require('../../src/platform/db').getPool();

  if (!server.listening) {
    await new Promise((resolve, reject) => {
      server.once('listening', resolve);
      server.once('error', reject);
    });
  }
  base = `http://127.0.0.1:${server.address().port}`;

  site = await insertSite();
  section = await insertSection(site.id);
  shiftInstance = await insertShiftInstance(site.id, section.id);
  recorder = await insertAccount({
    name: 'Quinn Inspector',
    permissions: ['PRD_CARTON_QC_DISPLAY', 'PRD_CARTON_QC_RECORD']
  });
  viewer = await insertAccount({ name: 'Vera Viewer', permissions: ['PRD_CARTON_QC_DISPLAY'] });
  nobody = await insertAccount({ name: 'Nobody' });
});

test.after(async () => {
  await pool.query('DELETE FROM production_bag_measurements WHERE carton_id = ANY($1)', [insertedCartonIds]);
  await pool.query('DELETE FROM production_output_bags WHERE carton_id = ANY($1)', [insertedCartonIds]);
  await pool.query('DELETE FROM production_output_cartons WHERE id = ANY($1)', [insertedCartonIds]);
  await pool.query('DELETE FROM shift_instances WHERE id = ANY($1)', [insertedShiftInstanceIds]);
  await pool.query('DELETE FROM shift_definitions WHERE id = ANY($1)', [insertedShiftDefinitionIds]);
  await pool.query('DELETE FROM app_user_roles WHERE app_user_id = ANY($1)', [insertedAccountIds]);
  await pool.query('DELETE FROM app_role_permissions WHERE app_role_id = ANY($1)', [insertedRoleIds]);
  await pool.query('DELETE FROM app_roles WHERE id = ANY($1)', [insertedRoleIds]);
  await pool.query('DELETE FROM app_users WHERE id = ANY($1)', [insertedAccountIds]);
  await pool.query('DELETE FROM org_units WHERE id = ANY($1)', [[...insertedOrgUnitIds].reverse()]);
  await pool.query('DELETE FROM sites WHERE id = ANY($1)', [insertedSiteIds]);
  await new Promise((resolve) => server.close(resolve));
  await closePool();
});

const measurementsPath = '/carton-qc/measurements';
const cancelPath = (measurement) => `${measurementsPath}/${measurement.id}/cancel`;
const detailPath = (carton) => `/carton-qc/cartons/${carton.id}`;

const OVERLAP = [12.5, 13.0];
const LENGTH = [100.5, 100.1, 99.9, 100, 100.2, 100.4, 99.8, 100];

function sheet(serial, overrides = {}) {
  return { serial, overlapMm: OVERLAP, lengthMm: LENGTH, result: 'pass', ...overrides };
}

async function liveBag() {
  const carton = await insertCarton({ status: 'open' });
  const bag = await insertBag(carton);
  return { carton, bag };
}

test('a measurement is 201 and reads back via the carton detail with both arrays intact', async () => {
  const { carton, bag } = await liveBag();
  const { status, body } = await post(recorder, measurementsPath, sheet(bag.label_id, { note: '  edge fold  ' }));
  assert.strictEqual(status, 201, JSON.stringify(body));
  assert.strictEqual(body.bagId, String(bag.id));
  assert.strictEqual(body.cartonId, String(carton.id));
  assert.strictEqual(body.status, 'live');
  assert.strictEqual(body.note, 'edge fold');
  assert.strictEqual(body.measuredByAccountId, String(recorder.id));
  assert.deepStrictEqual(body.overlapMm, OVERLAP);
  assert.deepStrictEqual(body.overlapStats, { min: 12.5, max: 13, avg: 12.8 });
  assert.deepStrictEqual(body.lengthStats, { min: 99.8, max: 100.5, avg: 100.1 });

  const detail = await get(viewer, detailPath(carton));
  assert.strictEqual(detail.status, 200, JSON.stringify(detail.body));
  assert.strictEqual(detail.body.measurements.length, 1);
  const [read] = detail.body.measurements;
  assert.strictEqual(read.id, body.id);
  assert.deepStrictEqual(read.overlapMm, OVERLAP);
  assert.deepStrictEqual(read.lengthMm, LENGTH);
  assert.deepStrictEqual(read.lengthStats, body.lengthStats);
});

test('a bag may be measured more than once', async () => {
  const { bag } = await liveBag();
  assert.strictEqual((await post(recorder, measurementsPath, sheet(bag.label_id))).status, 201);
  assert.strictEqual((await post(recorder, measurementsPath, sheet(bag.label_id))).status, 201);
});

test('1 and 3 overlap values are refused 400', async () => {
  const { bag } = await liveBag();
  for (const overlapMm of [[12.5], [12.5, 13, 13.5], undefined, 'x']) {
    const { status, body } = await post(recorder, measurementsPath, sheet(bag.label_id, { overlapMm }));
    assert.strictEqual(status, 400, JSON.stringify(body));
    assert.strictEqual(body.code, 'OVERLAP_INVALID');
  }
});

test('7 and 9 length values are refused 400', async () => {
  const { bag } = await liveBag();
  for (const lengthMm of [LENGTH.slice(0, 7), [...LENGTH, 100], undefined]) {
    const { status, body } = await post(recorder, measurementsPath, sheet(bag.label_id, { lengthMm }));
    assert.strictEqual(status, 400, JSON.stringify(body));
    assert.strictEqual(body.code, 'LENGTH_INVALID');
  }
});

test('a non-positive, non-numeric, over-precise or oversize value is refused 400', async () => {
  const { bag } = await liveBag();
  for (const bad of [0, -1, '12.5', null, 12.55, 100000]) {
    const overlap = await post(recorder, measurementsPath, sheet(bag.label_id, { overlapMm: [bad, 13] }));
    assert.strictEqual(overlap.status, 400, `${bad} ${JSON.stringify(overlap.body)}`);
    assert.strictEqual(overlap.body.code, 'OVERLAP_INVALID');
  }
  for (const bad of [0, -1, 'abc', null, 100.25, 1000000]) {
    const length = await post(recorder, measurementsPath, sheet(bag.label_id, { lengthMm: [bad, ...LENGTH.slice(1)] }));
    assert.strictEqual(length.status, 400, `${bad} ${JSON.stringify(length.body)}`);
    assert.strictEqual(length.body.code, 'LENGTH_INVALID');
  }
});

test('a result that is neither pass nor fail is refused 400', async () => {
  const { bag } = await liveBag();
  const { status, body } = await post(recorder, measurementsPath, sheet(bag.label_id, { result: 'maybe' }));
  assert.strictEqual(status, 400, JSON.stringify(body));
  assert.strictEqual(body.code, 'RESULT_INVALID');
});

test('a fail without a note is refused 400', async () => {
  const { bag } = await liveBag();
  for (const note of [undefined, '', '   ']) {
    const { status, body } = await post(recorder, measurementsPath, sheet(bag.label_id, { result: 'fail', note }));
    assert.strictEqual(status, 400, JSON.stringify(body));
    assert.strictEqual(body.code, 'NOTE_REQUIRED');
  }
  const ok = await post(recorder, measurementsPath, sheet(bag.label_id, { result: 'fail', note: 'too short' }));
  assert.strictEqual(ok.status, 201, JSON.stringify(ok.body));
});

test('a blank serial is refused 400', async () => {
  const { status, body } = await post(recorder, measurementsPath, sheet('   '));
  assert.strictEqual(status, 400, JSON.stringify(body));
  assert.strictEqual(body.code, 'SERIAL_REQUIRED');
});

test('a carton serial is refused 400 NOT_A_BAG', async () => {
  const carton = await insertCarton({ status: 'open' });
  const { rows: [{ label_id: serial }] } = await pool.query('SELECT label_id FROM production_output_cartons WHERE id = $1', [carton.id]);
  const { status, body } = await post(recorder, measurementsPath, sheet(serial));
  assert.strictEqual(status, 400, JSON.stringify(body));
  assert.strictEqual(body.code, 'NOT_A_BAG');
  assert.match(body.message, /carton/i);
  assert.match(body.message, /bag/i);
});

test('an unknown serial is 404 SERIAL_NOT_FOUND', async () => {
  const { status, body } = await post(recorder, measurementsPath, sheet('NOSUCH-SERIAL-0'));
  assert.strictEqual(status, 404, JSON.stringify(body));
  assert.strictEqual(body.code, 'SERIAL_NOT_FOUND');
});

test('a cancelled bag is refused 409 BAG_CANCELLED', async () => {
  const { bag } = await liveBag();
  await pool.query(
    `UPDATE production_output_bags SET cancelled_at = now(), cancelled_by_account_id = $2, cancel_reason = 'seed' WHERE id = $1`,
    [bag.id, recorder.id]
  );
  const { status, body } = await post(recorder, measurementsPath, sheet(bag.label_id));
  assert.strictEqual(status, 409, JSON.stringify(body));
  assert.strictEqual(body.code, 'BAG_CANCELLED');
});

test('a bag of a cancelled carton is refused 409 CARTON_CANCELLED', async () => {
  const carton = await insertCarton({ status: 'cancelled' });
  const bag = await insertBag(carton);
  const { status, body } = await post(recorder, measurementsPath, sheet(bag.label_id));
  assert.strictEqual(status, 409, JSON.stringify(body));
  assert.strictEqual(body.code, 'CARTON_CANCELLED');
});

test('a cancel is 200 and the row stays, then a second cancel is 409 naming who', async () => {
  const { bag } = await liveBag();
  const made = await post(recorder, measurementsPath, sheet(bag.label_id));
  assert.strictEqual(made.status, 201, JSON.stringify(made.body));

  const first = await post(recorder, cancelPath(made.body), { reason: '  wrong bag  ' });
  assert.strictEqual(first.status, 200, JSON.stringify(first.body));
  assert.strictEqual(first.body.status, 'cancelled');
  assert.strictEqual(first.body.cancelReason, 'wrong bag');
  assert.strictEqual(first.body.cancelledByAccountId, String(recorder.id));
  assert.ok(first.body.cancelledAt);

  const second = await post(recorder, cancelPath(made.body), { reason: 'again' });
  assert.strictEqual(second.status, 409, JSON.stringify(second.body));
  assert.strictEqual(second.body.code, 'MEASUREMENT_ALREADY_CANCELLED');
  assert.ok(second.body.message.includes('Quinn Inspector'), second.body.message);
  assert.ok(second.body.message.includes(new Date(first.body.cancelledAt).toISOString()), second.body.message);
});

test('a reason of 2 characters is refused 400', async () => {
  const { bag } = await liveBag();
  const made = await post(recorder, measurementsPath, sheet(bag.label_id));
  for (const reason of [undefined, '  ab  ', 'x'.repeat(201)]) {
    const { status, body } = await post(recorder, cancelPath(made.body), { reason });
    assert.strictEqual(status, 400, JSON.stringify(body));
    assert.strictEqual(body.code, 'REASON_INVALID');
  }
});

test('cancelling an unknown or non-numeric measurement id is 404', async () => {
  for (const id of ['999999999999', 'abc']) {
    const { status, body } = await post(recorder, `${measurementsPath}/${id}/cancel`, { reason: 'no such one' });
    assert.strictEqual(status, 404, JSON.stringify(body));
    assert.strictEqual(body.code, 'MEASUREMENT_NOT_FOUND');
  }
});

test('a caller without RECORD is refused 403 on both writes', async () => {
  const { bag } = await liveBag();
  const made = await post(recorder, measurementsPath, sheet(bag.label_id));
  for (const account of [viewer, nobody]) {
    const record = await post(account, measurementsPath, sheet(bag.label_id));
    assert.strictEqual(record.status, 403);
    assert.strictEqual(record.body.permission, 'PRD_CARTON_QC_RECORD');
    const cancel = await post(account, cancelPath(made.body), { reason: 'not allowed' });
    assert.strictEqual(cancel.status, 403);
    assert.strictEqual(cancel.body.permission, 'PRD_CARTON_QC_RECORD');
  }
});

// ---- the list and its CSV ----

async function getText(account, path) {
  const response = await fetch(`${base}/api/production${path}`, { headers: account.token });
  return { status: response.status, headers: response.headers, text: await response.text() };
}

// A measurement of a bag of a carton with its own product code, so a filter on
// that code isolates this test's rows from anything else in the database.
async function measured({ at, productCode = `P${next()}`, batch = `B${next()}`, note, result = 'pass' } = {}) {
  const carton = await insertCarton({ productCode, batch });
  const bag = await insertBag(carton);
  const made = await post(recorder, measurementsPath, sheet(bag.label_id, { note, result }));
  assert.strictEqual(made.status, 201, JSON.stringify(made.body));
  if (at) {
    await pool.query('UPDATE production_bag_measurements SET measured_at = $2::timestamptz WHERE id = $1', [made.body.id, at]);
  }
  return { carton, bag, measurement: made.body, productCode, batch };
}

const ids = (rows) => rows.map((row) => row.id);

test('a measurement reads back via the list with both arrays intact', async () => {
  const { carton, bag, measurement, productCode, batch } = await measured({ note: 'edge fold' });
  const { status, body } = await get(viewer, `${measurementsPath}?from=2000-01-01&productCode=${productCode}`);
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.strictEqual(body.rows.length, 1);
  const [row] = body.rows;
  assert.strictEqual(row.id, measurement.id);
  assert.deepStrictEqual(row.overlapMm, OVERLAP);
  assert.deepStrictEqual(row.lengthMm, LENGTH);
  assert.deepStrictEqual(row.overlapStats, { min: 12.5, max: 13, avg: 12.8 });
  assert.strictEqual(row.cartonId, String(carton.id));
  assert.strictEqual(row.bagSerial, bag.label_id);
  assert.ok(row.cartonSerial.startsWith('QCC'));
  assert.strictEqual(row.productCode, productCode);
  assert.strictEqual(row.batch, batch);
  assert.strictEqual(row.measuredByName, 'Quinn Inspector');
});

test('a caller without DISPLAY is refused 403 on the list', async () => {
  const { status, body } = await get(nobody, `${measurementsPath}?from=2000-01-01`);
  assert.strictEqual(status, 403);
  assert.strictEqual(body.permission, 'PRD_CARTON_QC_DISPLAY');
});

test('the list filters by from only, to only and both, on the plant date', async () => {
  // 2026-03-10 18:00Z is 2026-03-11 01:00 in Ho Chi Minh: the plant date is a day after the UTC date.
  const productCode = `P${next()}`;
  const late = await measured({ productCode, at: '2026-03-10T18:00:00Z' });
  const early = await measured({ productCode, at: '2026-03-10T10:00:00Z' });
  const q = (extra) => `${measurementsPath}?productCode=${productCode}&${extra}`;

  const both = await get(viewer, q('from=2026-03-11&to=2026-03-11'));
  assert.deepStrictEqual(ids(both.body.rows), [late.measurement.id]);
  const day10 = await get(viewer, q('from=2026-03-10&to=2026-03-10'));
  assert.deepStrictEqual(ids(day10.body.rows), [early.measurement.id]);
  const fromOnly = await get(viewer, q('from=2026-03-11'));
  assert.deepStrictEqual(ids(fromOnly.body.rows), [late.measurement.id]);
  const toOnly = await get(viewer, q('to=2026-03-10'));
  assert.deepStrictEqual(ids(toOnly.body.rows), [early.measurement.id]);
  const span = await get(viewer, q('from=2026-03-10&to=2026-03-11'));
  assert.deepStrictEqual(ids(span.body.rows), [early.measurement.id, late.measurement.id]);
});

test('no date at all is 400 DATE_RANGE_REQUIRED and a malformed date is 400', async () => {
  const none = await get(viewer, `${measurementsPath}?productCode=x`);
  assert.strictEqual(none.status, 400);
  assert.strictEqual(none.body.code, 'DATE_RANGE_REQUIRED');
  for (const bad of ['from=2026-3-1', 'from=2026-02-30', 'to=yesterday', 'from=2026-01-01&to=nope']) {
    const { status, body } = await get(viewer, `${measurementsPath}?${bad}`);
    assert.strictEqual(status, 400, `${bad} ${JSON.stringify(body)}`);
  }
});

test('the list filters by productCode and batch, and includes cancelled rows marked by status', async () => {
  const a = await measured();
  const b = await measured({ productCode: a.productCode, batch: `B${next()}` });
  await post(recorder, cancelPath(b.measurement), { reason: 'wrong bag' });

  const byProduct = await get(viewer, `${measurementsPath}?from=2000-01-01&productCode=${a.productCode}`);
  assert.deepStrictEqual(ids(byProduct.body.rows), [a.measurement.id, b.measurement.id]);
  assert.deepStrictEqual(byProduct.body.rows.map((row) => row.status), ['live', 'cancelled']);
  const byBatch = await get(viewer, `${measurementsPath}?from=2000-01-01&productCode=${a.productCode}&batch=${b.batch}`);
  assert.deepStrictEqual(ids(byBatch.body.rows), [b.measurement.id]);
  const none = await get(viewer, `${measurementsPath}?from=2000-01-01&productCode=${a.productCode}&batch=nope`);
  assert.deepStrictEqual(none.body.rows, []);
});

test('a format other than json or csv is refused 400', async () => {
  const { status } = await get(viewer, `${measurementsPath}?from=2000-01-01&format=xml`);
  assert.strictEqual(status, 400);
  const json = await get(viewer, `${measurementsPath}?from=2000-01-01&productCode=none&format=json`);
  assert.strictEqual(json.status, 200);
});

test('the CSV has one header and one line per JSON row, and a note is escaped', async () => {
  const productCode = `P${next()}`;
  const note = 'edge, "folded"\nsecond line';
  await measured({ productCode, note, result: 'fail' });
  await measured({ productCode });
  const query = `from=2000-01-01&productCode=${productCode}`;

  const asJson = await get(viewer, `${measurementsPath}?${query}`);
  const csv = await getText(viewer, `${measurementsPath}?${query}&format=csv`);
  assert.strictEqual(csv.status, 200);
  assert.strictEqual(csv.headers.get('content-type'), 'text/csv; charset=utf-8');
  assert.match(csv.headers.get('content-disposition'), /^attachment; filename="[^"]+\.csv"$/);

  const text = csv.text.replace(/^﻿/, '');
  // Strip the quoted note, then every remaining line is one record.
  const escaped = '"edge, ""folded""\nsecond line"';
  assert.ok(text.includes(escaped), text);
  const lines = text.replace(escaped, 'NOTE').split('\r\n').filter((line) => line !== '');
  assert.strictEqual(lines.length, 1 + asJson.body.rows.length);
  const header = lines[0].split(',');
  for (const name of ['overlap_1', 'overlap_2', 'length_1', 'length_8', 'overlap_avg', 'length_min', 'length_max']) {
    assert.ok(header.includes(name), name);
  }
  for (const line of lines) assert.strictEqual(line.split(',').length, header.length, line);
});
