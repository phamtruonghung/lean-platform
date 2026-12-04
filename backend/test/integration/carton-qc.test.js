/*
 * The carton QC check over HTTP (issue #671, spec docs/specs/carton-qc-check.md):
 * a QC inspector reads a carton's detail, confirms it Đạt or Không đạt, and
 * cancels a confirmation made in error — against a real database and a real
 * local session, the same seam as outputs.test.js (see that file's header).
 *
 * The fixtures below insert straight into the tables the output declaration
 * writes (a carton is declared by scanning, which is outputs.test.js's concern,
 * not this file's), with every time-dependent value explicit: a shift instance
 * has a stated production date and a carton a stated `opened_at`, so nothing
 * here depends on what day the suite runs. Later slices (the matrix, the lookup)
 * add their tests to this file and reuse these helpers: insertSite,
 * insertSection, insertShiftInstance, insertAccount, insertCarton, insertBag,
 * insertMeasurement, insertCheck.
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

async function insertCheck(carton, { result = 'pass', note = null, by = recorder, cancelled = false } = {}) {
  const { rows: [row] } = await pool.query(
    `INSERT INTO production_carton_qc_checks
       (carton_id, result, note, checked_by_account_id, status, cancelled_at,
        cancelled_by_account_id, cancel_reason)
     VALUES ($1, $2, $3, $4::bigint, $5, CASE WHEN $6::boolean THEN now() END,
             CASE WHEN $6::boolean THEN $4::bigint END, CASE WHEN $6::boolean THEN 'seed' END)
     RETURNING id`,
    [carton.id, result, note, by.id, cancelled ? 'cancelled' : 'live', cancelled]
  );
  return row;
}

async function insertMeasurement(carton, bag, { by = recorder } = {}) {
  const { rows: [row] } = await pool.query(
    `INSERT INTO production_bag_measurements
       (bag_id, carton_id, overlap_mm, length_mm, result, measured_by_account_id)
     VALUES ($1, $2, '{10.5,11.0}', '{100,100.1,100,99.9,100,100,100.2,100}', 'pass', $3) RETURNING id`,
    [bag.id, carton.id, by.id]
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
  await pool.query('DELETE FROM production_carton_qc_checks WHERE carton_id = ANY($1)', [insertedCartonIds]);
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

const checksPath = (carton) => `/carton-qc/cartons/${carton.id}/checks`;
const detailPath = (carton) => `/carton-qc/cartons/${carton.id}`;
const cancelPath = (check) => `/carton-qc/checks/${check.id}/cancel`;

// ---------------------------------------------------------------------------
// Recording a confirmation.
// ---------------------------------------------------------------------------

test('a pass on an open carton is refused 409', async () => {
  const carton = await insertCarton({ status: 'open' });
  const { status, body } = await post(recorder, checksPath(carton), { result: 'pass' });
  assert.strictEqual(status, 409, JSON.stringify(body));
  assert.strictEqual(body.code, 'CARTON_NOT_COMPLETE');
});

test('a pass on a complete carton is recorded, with who and when', async () => {
  const carton = await insertCarton({ status: 'complete' });
  const { status, body } = await post(recorder, checksPath(carton), { result: 'pass', note: 'counted twice' });
  assert.strictEqual(status, 201, JSON.stringify(body));
  assert.strictEqual(body.cartonId, String(carton.id));
  assert.strictEqual(body.result, 'pass');
  assert.strictEqual(body.status, 'live');
  assert.strictEqual(body.note, 'counted twice');
  assert.strictEqual(body.checkedByAccountId, String(recorder.id));
  assert.ok(body.checkedAt);

  const { rows: [row] } = await pool.query(
    'SELECT checked_by_account_id, created_by FROM production_carton_qc_checks WHERE id = $1',
    [body.id]
  );
  assert.strictEqual(row.checked_by_account_id, String(recorder.id));
  assert.strictEqual(row.created_by, String(recorder.id));
});

test('a result that is neither pass nor fail is refused 400', async () => {
  const carton = await insertCarton({ status: 'complete' });
  const { status, body } = await post(recorder, checksPath(carton), { result: 'maybe' });
  assert.strictEqual(status, 400, JSON.stringify(body));
  assert.strictEqual(body.code, 'RESULT_INVALID');
});

test('a fail without a note is refused 400, and a blank note counts as none', async () => {
  const carton = await insertCarton({ status: 'open' });
  for (const note of [undefined, '', '   ']) {
    const { status, body } = await post(recorder, checksPath(carton), { result: 'fail', note });
    assert.strictEqual(status, 400, JSON.stringify(body));
    assert.strictEqual(body.code, 'NOTE_REQUIRED');
  }
});

test('a fail with a note is recorded on an open carton', async () => {
  const carton = await insertCarton({ status: 'open' });
  const { status, body } = await post(recorder, checksPath(carton), { result: 'fail', note: 'a bag is short' });
  assert.strictEqual(status, 201, JSON.stringify(body));
  assert.strictEqual(body.result, 'fail');
  assert.strictEqual(body.note, 'a bag is short');
});

test('a check on a cancelled carton is refused CARTON_CANCELLED', async () => {
  const carton = await insertCarton({ status: 'cancelled' });
  const { status, body } = await post(recorder, checksPath(carton), { result: 'fail', note: 'x' });
  assert.strictEqual(status, 409, JSON.stringify(body));
  assert.strictEqual(body.code, 'CARTON_CANCELLED');
});

test('a check on an unknown carton is a 404', async () => {
  const { status, body } = await post(recorder, '/carton-qc/cartons/999999999999/checks', { result: 'fail', note: 'x' });
  assert.strictEqual(status, 404, JSON.stringify(body));
  assert.strictEqual(body.code, 'CARTON_NOT_FOUND');
});

test('a second live check on one carton is refused 409, and a new one is allowed once the first is cancelled', async () => {
  const carton = await insertCarton({ status: 'complete' });
  const first = await post(recorder, checksPath(carton), { result: 'pass' });
  assert.strictEqual(first.status, 201, JSON.stringify(first.body));

  const second = await post(recorder, checksPath(carton), { result: 'fail', note: 'changed my mind' });
  assert.strictEqual(second.status, 409, JSON.stringify(second.body));
  assert.strictEqual(second.body.code, 'CHECK_ALREADY_LIVE');

  const cancelled = await post(recorder, `/carton-qc/checks/${first.body.id}/cancel`, { reason: 'wrong carton' });
  assert.strictEqual(cancelled.status, 200, JSON.stringify(cancelled.body));

  const third = await post(recorder, checksPath(carton), { result: 'fail', note: 'changed my mind' });
  assert.strictEqual(third.status, 201, JSON.stringify(third.body));
});

// ---------------------------------------------------------------------------
// Cancelling a confirmation.
// ---------------------------------------------------------------------------

test('a cancel writes the reason, the account and the time, and the row stays', async () => {
  const carton = await insertCarton({ status: 'complete' });
  const check = await insertCheck(carton);
  const { status, body } = await post(recorder, cancelPath(check), { reason: '  recorded on the wrong carton  ' });
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.strictEqual(body.status, 'cancelled');
  assert.strictEqual(body.cancelReason, 'recorded on the wrong carton');
  assert.strictEqual(body.cancelledByAccountId, String(recorder.id));
  assert.ok(body.cancelledAt);

  const { rows: [row] } = await pool.query(
    'SELECT status, cancelled_at, cancelled_by_account_id, cancel_reason FROM production_carton_qc_checks WHERE id = $1',
    [check.id]
  );
  assert.strictEqual(row.status, 'cancelled');
  assert.ok(row.cancelled_at);
  assert.strictEqual(row.cancelled_by_account_id, String(recorder.id));
  assert.strictEqual(row.cancel_reason, 'recorded on the wrong carton');
});

test('a reason under 3 or over 200 characters is refused 400', async () => {
  const carton = await insertCarton({ status: 'complete' });
  const check = await insertCheck(carton);
  for (const reason of [undefined, '', '  ab  ', 'x'.repeat(201)]) {
    const { status, body } = await post(recorder, cancelPath(check), { reason });
    assert.strictEqual(status, 400, JSON.stringify(body));
    assert.strictEqual(body.code, 'REASON_INVALID');
  }
  const exact = await post(recorder, cancelPath(check), { reason: 'x'.repeat(200) });
  assert.strictEqual(exact.status, 200, JSON.stringify(exact.body));
});

test('a second cancel is refused 409 naming who and when', async () => {
  const carton = await insertCarton({ status: 'complete' });
  const check = await insertCheck(carton);
  const first = await post(recorder, cancelPath(check), { reason: 'first reason' });
  assert.strictEqual(first.status, 200, JSON.stringify(first.body));

  const second = await post(recorder, cancelPath(check), { reason: 'second reason' });
  assert.strictEqual(second.status, 409, JSON.stringify(second.body));
  assert.strictEqual(second.body.code, 'CHECK_ALREADY_CANCELLED');
  assert.ok(second.body.message.includes('Quinn Inspector'), second.body.message);
  assert.ok(second.body.message.includes(new Date(first.body.cancelledAt).toISOString()), second.body.message);
});

test('cancelling an unknown check is a 404', async () => {
  const { status, body } = await post(recorder, '/carton-qc/checks/999999999999/cancel', { reason: 'no such check' });
  assert.strictEqual(status, 404, JSON.stringify(body));
  assert.strictEqual(body.code, 'CHECK_NOT_FOUND');
});

// ---------------------------------------------------------------------------
// The carton's detail.
// ---------------------------------------------------------------------------

test('the detail of an unknown carton is a 404 with a clear message', async () => {
  const { status, body } = await get(recorder, '/carton-qc/cartons/999999999999');
  assert.strictEqual(status, 404, JSON.stringify(body));
  assert.strictEqual(body.code, 'CARTON_NOT_FOUND');
  assert.match(body.message, /carton/i);
});

test('the detail of a cancelled carton is refused CARTON_CANCELLED', async () => {
  const carton = await insertCarton({ status: 'cancelled' });
  const { status, body } = await get(recorder, detailPath(carton));
  assert.strictEqual(status, 409, JSON.stringify(body));
  assert.strictEqual(body.code, 'CARTON_CANCELLED');
});

test('the detail lists the carton, its live bags, its checks and its measurements', async () => {
  const carton = await insertCarton({ status: 'complete', batch: '095L-DETAIL' });
  const bag = await insertBag(carton, { quantity: 100, scannedAt: '2026-06-08T01:20:00Z' });
  await insertBag(carton, { quantity: 200, scannedAt: '2026-06-08T01:25:00Z', scannedBy: viewer });
  // A cancelled bag is history, not part of the carton's contents.
  const gone = await insertBag(carton, { quantity: 50 });
  await pool.query(
    `UPDATE production_output_bags
        SET cancelled_at = now(), cancelled_by_account_id = $2, cancel_reason = 'rescanned' WHERE id = $1`,
    [gone.id, recorder.id]
  );
  const cancelledCheck = await insertCheck(carton, { result: 'pass', cancelled: true });
  const liveCheck = await insertCheck(carton, { result: 'fail', note: 'one bag torn' });
  const liveMeasurement = await insertMeasurement(carton, bag);

  const { status, body } = await get(viewer, detailPath(carton));
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.strictEqual(body.carton.id, String(carton.id));
  assert.strictEqual(body.carton.productCode, 'PLAS8NN005TU120');
  assert.strictEqual(body.carton.batch, '095L-DETAIL');
  assert.strictEqual(body.carton.declaredQuantity, 300);
  assert.strictEqual(body.carton.expectedBags, 3);
  assert.strictEqual(body.carton.scannedBags, 3);
  assert.strictEqual(body.carton.status, 'complete');
  assert.strictEqual(body.carton.openedByAccountId, String(recorder.id));
  assert.strictEqual(body.carton.openedByName, 'Quinn Inspector');
  assert.strictEqual(new Date(body.carton.openedAt).toISOString(), '2026-06-08T01:15:00.000Z');

  assert.strictEqual(body.bags.length, 2);
  assert.deepStrictEqual(body.bags.map((entry) => entry.quantity), [100, 200]);
  assert.strictEqual(body.bags[0].serial, bag.label_id);
  assert.strictEqual(body.bags[0].scannedByName, 'Quinn Inspector');
  assert.strictEqual(body.bags[1].scannedByName, 'Vera Viewer');
  assert.ok(body.bags[0].scannedAt);
  assert.ok('employeeId' in body.bags[0] && 'employeeName' in body.bags[0]);

  assert.strictEqual(body.checks.length, 2);
  const live = body.checks.find((entry) => entry.id === String(liveCheck.id));
  const cancelled = body.checks.find((entry) => entry.id === String(cancelledCheck.id));
  assert.strictEqual(live.status, 'live');
  assert.strictEqual(live.note, 'one bag torn');
  assert.strictEqual(live.checkedByName, 'Quinn Inspector');
  assert.strictEqual(cancelled.status, 'cancelled');
  assert.strictEqual(cancelled.cancelReason, 'seed');
  assert.strictEqual(cancelled.cancelledByName, 'Quinn Inspector');

  assert.strictEqual(body.measurements.length, 1);
  assert.strictEqual(body.measurements[0].id, String(liveMeasurement.id));
  assert.strictEqual(body.measurements[0].bagId, String(bag.id));
  assert.deepStrictEqual(body.measurements[0].overlapMm, [10.5, 11]);
  assert.strictEqual(body.measurements[0].lengthMm.length, 8);
});

// ---------------------------------------------------------------------------
// Who may.
// ---------------------------------------------------------------------------

test('an Account with DISPLAY but not RECORD reads the detail and is refused both writes', async () => {
  const carton = await insertCarton({ status: 'complete' });
  const check = await insertCheck(carton);

  const read = await get(viewer, detailPath(carton));
  assert.strictEqual(read.status, 200, JSON.stringify(read.body));

  const record = await post(viewer, checksPath(carton), { result: 'pass' });
  assert.strictEqual(record.status, 403);
  assert.strictEqual(record.body.permission, 'PRD_CARTON_QC_RECORD');

  const cancel = await post(viewer, cancelPath(check), { reason: 'not allowed' });
  assert.strictEqual(cancel.status, 403);
  assert.strictEqual(cancel.body.permission, 'PRD_CARTON_QC_RECORD');
});

test('an Account without DISPLAY is refused the detail', async () => {
  const carton = await insertCarton({ status: 'open' });
  const { status, body } = await get(nobody, detailPath(carton));
  assert.strictEqual(status, 403);
  assert.strictEqual(body.permission, 'PRD_CARTON_QC_DISPLAY');
});

// ---------------------------------------------------------------------------
// The lookup by one scan.
// ---------------------------------------------------------------------------

async function serialOf(carton) {
  const { rows: [row] } = await pool.query('SELECT label_id FROM production_output_cartons WHERE id = $1', [carton.id]);
  return row.label_id;
}

const lookupPath = (serial) => `/carton-qc/lookup?serial=${encodeURIComponent(serial)}`;

test('a lookup by the carton serial and by a bag serial open the same carton, the bag one naming the bag', async () => {
  const carton = await insertCarton({ status: 'open' });
  const bag = await insertBag(carton);

  const byCarton = await get(viewer, lookupPath(await serialOf(carton)));
  assert.strictEqual(byCarton.status, 200, JSON.stringify(byCarton.body));
  assert.strictEqual(byCarton.body.carton.id, String(carton.id));
  assert.strictEqual(byCarton.body.scannedBag, undefined);

  const byBag = await get(viewer, lookupPath(bag.label_id));
  assert.strictEqual(byBag.status, 200, JSON.stringify(byBag.body));
  assert.strictEqual(byBag.body.carton.id, String(carton.id));
  assert.strictEqual(byBag.body.scannedBag, String(bag.id));
  assert.strictEqual(byBag.body.bags.length, 1);
});

test('a lookup reads the pair form and ignores surrounding whitespace', async () => {
  const carton = await insertCarton({ status: 'open' });
  const serial = await serialOf(carton);

  const pair = await get(viewer, lookupPath(`*CX-40 X 30 X26*${serial}*`));
  assert.strictEqual(pair.status, 200, JSON.stringify(pair.body));
  assert.strictEqual(pair.body.carton.id, String(carton.id));

  const padded = await get(viewer, lookupPath(`  ${serial}\n`));
  assert.strictEqual(padded.status, 200, JSON.stringify(padded.body));
  assert.strictEqual(padded.body.carton.id, String(carton.id));
});

test('a lookup of a missing or blank serial is 400', async () => {
  assert.strictEqual((await get(viewer, '/carton-qc/lookup')).status, 400);
  const blank = await get(viewer, lookupPath('   '));
  assert.strictEqual(blank.status, 400);
  assert.strictEqual(blank.body.code, 'SERIAL_REQUIRED');
});

test('a lookup of an unknown serial is 404 SERIAL_NOT_FOUND', async () => {
  const { status, body } = await get(viewer, lookupPath('NOSUCH-SERIAL-0'));
  assert.strictEqual(status, 404);
  assert.strictEqual(body.code, 'SERIAL_NOT_FOUND');
});

test('a lookup of a cancelled carton, or of a bag of one, is refused 409 CARTON_CANCELLED', async () => {
  const carton = await insertCarton({ status: 'cancelled' });
  const bag = await insertBag(carton);

  const byCarton = await get(viewer, lookupPath(await serialOf(carton)));
  assert.strictEqual(byCarton.status, 409);
  assert.strictEqual(byCarton.body.code, 'CARTON_CANCELLED');

  const byBag = await get(viewer, lookupPath(bag.label_id));
  assert.strictEqual(byBag.status, 409);
  assert.strictEqual(byBag.body.code, 'CARTON_CANCELLED');
});

test('a lookup of a cancelled bag in a live carton is refused 409 CARTON_CANCELLED', async () => {
  const carton = await insertCarton({ status: 'open' });
  const bag = await insertBag(carton);
  await pool.query(
    `UPDATE production_output_bags SET cancelled_at = now(), cancelled_by_account_id = $2, cancel_reason = 'seed' WHERE id = $1`,
    [bag.id, recorder.id]
  );
  const { status, body } = await get(viewer, lookupPath(bag.label_id));
  assert.strictEqual(status, 409);
  assert.strictEqual(body.code, 'CARTON_CANCELLED');
});

test('an Account without DISPLAY is refused the lookup and the matrix', async () => {
  const lookup = await get(nobody, lookupPath('anything'));
  assert.strictEqual(lookup.status, 403);
  assert.strictEqual(lookup.body.permission, 'PRD_CARTON_QC_DISPLAY');
  const matrix = await get(nobody, `/carton-qc/cartons?date=${PRODUCTION_DATE}`);
  assert.strictEqual(matrix.status, 403);
  assert.strictEqual(matrix.body.permission, 'PRD_CARTON_QC_DISPLAY');
});

// ---------------------------------------------------------------------------
// The matrix.
// ---------------------------------------------------------------------------

// A day of its own in a Section of its own, so assertions are about these
// cartons only, whatever else is in the scratch database.
async function freshDay(date, { shifts = 1 } = {}) {
  const ownSection = await insertSection(site.id, 'Matrix Section');
  // The helper's shift hours are fixed and a Section cannot hold two shifts at
  // once, so each further shift (a definition of its own) sits in a Section of its own.
  const instances = [await insertShiftInstance(site.id, ownSection.id, date)];
  const sections = [ownSection];
  for (let i = 1; i < shifts; i += 1) {
    const extra = await insertSection(site.id, 'Matrix Section');
    sections.push(extra);
    instances.push(await insertShiftInstance(site.id, extra.id, date));
  }
  return { section: ownSection, sections, instances };
}

async function inSection(ownSection, fn) {
  const saved = section;
  section = ownSection;
  try {
    return await fn();
  } finally {
    section = saved;
  }
}

const tilesOf = (body) => [...body.carryOver, ...body.shifts.flatMap((entry) => entry.cartons)];
const idsOf = (tiles) => tiles.map((tile) => tile.id);

test('the matrix shows status, scanned/expected bags, qc and measurement on each tile and hides cancelled cartons', async () => {
  const day = await freshDay('2026-07-01');
  const [shift] = day.instances;
  const { open, complete, passed, failed, measured, cancelled } = await inSection(day.section, async () => ({
    open: await insertCarton({ shift, status: 'open', expectedBags: 4 }),
    complete: await insertCarton({ shift, status: 'complete' }),
    passed: await insertCarton({ shift, status: 'complete' }),
    failed: await insertCarton({ shift, status: 'open' }),
    measured: await insertCarton({ shift, status: 'complete' }),
    cancelled: await insertCarton({ shift, status: 'cancelled' })
  }));
  await insertCheck(passed, { result: 'pass' });
  await insertCheck(passed, { result: 'fail', note: 'old', cancelled: true });
  await insertCheck(failed, { result: 'fail', note: 'torn' });
  const bag = await insertBag(measured, { shift });
  await insertMeasurement(measured, bag);
  const bag2 = await insertBag(open, { shift });
  await insertMeasurement(open, bag2);
  await pool.query(`UPDATE production_bag_measurements SET status = 'cancelled', cancelled_at = now(), cancelled_by_account_id = $2, cancel_reason = 'seed' WHERE carton_id = $1`, [open.id, recorder.id]);

  const { status, body } = await get(viewer, `/carton-qc/cartons?date=2026-07-01&sectionId=${day.section.id}`);
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.strictEqual(body.date, '2026-07-01');
  const byId = new Map(tilesOf(body).map((tile) => [tile.id, tile]));

  assert.strictEqual(byId.has(String(cancelled.id)), false);
  const tile = (carton) => byId.get(String(carton.id));
  assert.strictEqual(tile(open).status, 'open');
  assert.strictEqual(tile(open).expectedBags, 4);
  assert.strictEqual(tile(open).productCode, 'PLAS8NN005TU120');
  assert.strictEqual(tile(open).batch, '095L-QC');
  assert.strictEqual(tile(open).qc, null);
  assert.strictEqual(tile(open).hasMeasurement, false);
  assert.strictEqual(tile(complete).status, 'complete');
  assert.strictEqual(tile(complete).scannedBags, 3);
  assert.strictEqual(tile(passed).qc, 'pass');
  assert.strictEqual(tile(failed).qc, 'fail');
  assert.strictEqual(tile(measured).hasMeasurement, true);
});

test('an open carton from an earlier date is carried over to the top; a complete one is not shown', async () => {
  const day = await freshDay('2026-07-02');
  const old = await freshDay('2026-07-01');
  const [today] = day.instances;
  const [yesterday] = old.instances;
  const { todays, staleOpen, staleDone } = await inSection(day.section, async () => ({
    todays: await insertCarton({ shift: today, status: 'open', openedAt: '2026-07-02T01:00:00Z' }),
    staleOpen: await inSection(old.section, () => insertCarton({ shift: yesterday, status: 'open', openedAt: '2026-07-01T01:00:00Z' })),
    staleDone: await inSection(old.section, () => insertCarton({ shift: yesterday, status: 'complete', openedAt: '2026-07-01T02:00:00Z' }))
  }));

  const { status, body } = await get(viewer, `/carton-qc/cartons?date=2026-07-02`);
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.ok(idsOf(body.carryOver).includes(String(staleOpen.id)));
  assert.strictEqual(idsOf(tilesOf(body)).includes(String(staleDone.id)), false);
  const todaysTiles = body.shifts.flatMap((entry) => entry.cartons);
  assert.ok(idsOf(todaysTiles).includes(String(todays.id)));
  assert.strictEqual(idsOf(todaysTiles).includes(String(staleOpen.id)), false);
  // carry-over comes first in reading order
  assert.ok(Object.keys(body).indexOf('carryOver') < Object.keys(body).indexOf('shifts'));
});

test('the matrix groups cartons by shift and orders each group by opened_at', async () => {
  const day = await freshDay('2026-07-03', { shifts: 2 });
  const [first, second] = day.instances;
  const { late, early, other } = {
    late: await inSection(day.sections[0], () => insertCarton({ shift: first, openedAt: '2026-07-03T03:00:00Z' })),
    early: await inSection(day.sections[0], () => insertCarton({ shift: first, openedAt: '2026-07-03T01:00:00Z' })),
    other: await inSection(day.sections[1], () => insertCarton({ shift: second, openedAt: '2026-07-03T00:30:00Z' }))
  };

  const { body } = await get(viewer, '/carton-qc/cartons?date=2026-07-03');
  const groupOf = (carton) => body.shifts.find((entry) => idsOf(entry.cartons).includes(String(carton.id)));
  assert.strictEqual(groupOf(late), groupOf(early));
  assert.notStrictEqual(groupOf(late), groupOf(other));
  const mine = new Set([String(early.id), String(late.id)]);
  assert.deepStrictEqual(idsOf(groupOf(late).cartons).filter((id) => mine.has(id)), [String(early.id), String(late.id)]);
  assert.ok(groupOf(late).shift.name);
});

test('the matrix filters by section and by shift', async () => {
  const dayA = await freshDay('2026-07-04');
  const dayB = await freshDay('2026-07-04');
  const a = await inSection(dayA.section, () => insertCarton({ shift: dayA.instances[0] }));
  const b = await inSection(dayB.section, () => insertCarton({ shift: dayB.instances[0] }));

  const all = await get(viewer, '/carton-qc/cartons?date=2026-07-04');
  assert.ok(idsOf(tilesOf(all.body)).includes(String(a.id)));
  assert.ok(idsOf(tilesOf(all.body)).includes(String(b.id)));

  const bySection = await get(viewer, `/carton-qc/cartons?date=2026-07-04&sectionId=${dayA.section.id}`);
  assert.deepStrictEqual(idsOf(tilesOf(bySection.body)), [String(a.id)]);

  const { rows: [{ shift_definition_id: definitionId }] } = await pool.query(
    'SELECT shift_definition_id FROM shift_instances WHERE id = $1', [dayB.instances[0].id]
  );
  const byShift = await get(viewer, `/carton-qc/cartons?date=2026-07-04&shiftId=${definitionId}`);
  assert.deepStrictEqual(idsOf(tilesOf(byShift.body)), [String(b.id)]);
});

test('the matrix refuses a malformed date or filter with 400, and defaults the date to a plant day', async () => {
  for (const query of ['date=tomorrow', 'date=2026-13-45', 'date=2026-07-04&sectionId=abc', 'date=2026-07-04&shiftId=0']) {
    const { status, body } = await get(viewer, `/carton-qc/cartons?${query}`);
    assert.strictEqual(status, 400, query);
    assert.ok(body.code, query);
  }
  const { status, body } = await get(viewer, '/carton-qc/cartons');
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.match(body.date, /^\d{4}-\d{2}-\d{2}$/);
});

test('an Account with DISPLAY but not RECORD reads the matrix and the lookup', async () => {
  const carton = await insertCarton({ status: 'open' });
  const matrix = await get(viewer, `/carton-qc/cartons?date=${PRODUCTION_DATE}`);
  assert.strictEqual(matrix.status, 200, JSON.stringify(matrix.body));
  assert.ok(idsOf(tilesOf(matrix.body)).includes(String(carton.id)));
  const lookup = await get(viewer, lookupPath(await serialOf(carton)));
  assert.strictEqual(lookup.status, 200);
});
