/*
 * The SAP output claim routes (issue #715, ADR-0077) against a real database,
 * a real local session, and a fixture of `sap.zppfacman` stood up in the same
 * database (test/fixtures/sap-schema.sql; MTU_DATABASE_URL points at it, as in
 * kpi.test.js). `now` is moved with sap-claims.setClock, not fake timers.
 *
 * The claim log is append-only for every role, so test.after() disables its
 * trigger as the schema owner for the cleanup and enables it again.
 *
 * Calendar (plant time, Asia/Ho_Chi_Minh; 2026-12-22 is a Tuesday): the Section
 * has one day shift (06:00-14:00) on Fri 11, Mon 14 .. Fri 18, Mon 21 .. Thu 24
 * December; none on the weekends. A SAP row declared at "04:00 CET" is 10:00
 * plant time, inside the day shift of the same date.
 */
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const { tokenFor } = require('../helpers/session');
const { ownerPool, ownerUrl } = require('../helpers/owner');

const TIMEZONE = 'Asia/Ho_Chi_Minh';
const PRODUCTION_DAYS = [
  '2026-12-11', '2026-12-14', '2026-12-15', '2026-12-16', '2026-12-17', '2026-12-18',
  '2026-12-21', '2026-12-22', '2026-12-23', '2026-12-24'
];
const TUESDAY = '2026-12-22T03:00:00Z';

let server;
let base;
let pool;
let closePool;
let closeMtuPool;
let claimsService;
let counter = 0;

const accountIds = [];
const employeeIds = [];
const orgUnitIds = [];
const siteIds = [];
const shiftIds = [];
const definitionIds = [];
const poolIds = [];

let site;
let section;
let otherSection;
let shiftOf; // production date -> shift instance id
let sapPool;
let op;
let op2;
let floater;
let reader;
let outsider;
let tl;
let admin;
let opEmp;
let op2Emp;
let tlEmp;
let goneEmp;

const API = '/api/production/sap-output';

async function api(method, account, urlPath, body) {
  const response = await fetch(`${base}${API}${urlPath}`, {
    method,
    headers: { ...(account ? account.token : {}), 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body)
  });
  return { status: response.status, body: await response.json() };
}
const get = (account, urlPath) => api('GET', account, urlPath);
const post = (account, urlPath, body) => api('POST', account, urlPath, body ?? {});

async function insertEmployee(name, { active = true } = {}) {
  const { rows: [row] } = await pool.query(
    `INSERT INTO employees (employee_no, first_name, last_name, default_org_unit_id, is_active)
     VALUES ($1, $2, 'Claimant', $3, $4) RETURNING id, display_name`,
    [`SAPE${process.pid}${(counter += 1)}`, name, section.id, active]
  );
  employeeIds.push(row.id);
  return row;
}

async function insertAccount({ role = 'operator', grants = [], employeeId = null } = {}) {
  const subject = `sapacct${process.pid}${(counter += 1)}`;
  const { rows: [account] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status, employee_id)
     VALUES ($1, 'SAP Test Account', $2, $3, TRUE, 'approved', $4) RETURNING id`,
    [`${subject}@example.com`, role, subject, employeeId]
  );
  accountIds.push(account.id);
  for (const grant of grants) {
    await pool.query(
      'INSERT INTO app_user_org_units (app_user_id, org_unit_id, can_write) VALUES ($1, $2, $3)',
      [account.id, grant.orgUnitId, grant.write]
    );
  }
  return { id: account.id, token: { authorization: `Bearer ${await tokenFor(subject)}` } };
}

async function insertOrgUnit(parentId, unitType, name) {
  const { rows: [row] } = await pool.query(
    `INSERT INTO org_units (site_id, parent_id, code, name, unit_type) VALUES ($1, $2, $3, $4, $5) RETURNING id`,
    [site.id, parentId, `SAPOU${process.pid}${(counter += 1)}`, name, unitType]
  );
  orgUnitIds.push(row.id);
  return row;
}

function dayBefore(date) {
  return new Date(Date.parse(date) - 86400000).toISOString().slice(0, 10);
}

async function seedFile(name, loadedAt) {
  await pool.query('INSERT INTO sap.zppfacman_file (file_name, status, loaded_at) VALUES ($1, $2, $3)', [name, 'ok', loadedAt]);
}
let rowNo = 0;
async function seedRow(file, { confirmation, counter: ctr = 1, date, time = '04:00:00', employee = 900170, wc = 'MTU01', batch = 'LOT-A', qty = 100 }) {
  await pool.query(
    `INSERT INTO sap.zppfacman (file_name, row_no, confirmation, counter, batch, material, uom, sap_user,
       employee_id, work_center, yield, qty_kg, date_cet, time_cet)
     VALUES ($1, $2, $3, $4, $5, 'M1', 'PC', 'x', $6, $7, $8, 1.5, $9, $10)`,
    [file, ++rowNo, confirmation, ctr, batch, employee, wc, qty, date, time]
  );
}

async function logsOf(claimId) {
  const { rows } = await pool.query(
    'SELECT action, by_account_id, from_employee_id, to_employee_id FROM production_sap_claim_log WHERE claim_id = $1 ORDER BY id',
    [claimId]
  );
  return rows;
}

test.before(async () => {
  process.env.BACKEND_PORT = '0';
  delete process.env.MTU_DATABASE_URL; // the 503 test runs first
  ({ server } = require('../../src/index'));
  ({ closePool } = require('../../src/platform/db'));
  ({ closeMtuPool } = require('../../src/platform/mtu-db'));
  claimsService = require('../../src/modules/production/sap-claims');
  pool = ownerPool();
  if (!server.listening) {
    await new Promise((resolve, reject) => {
      server.once('listening', resolve);
      server.once('error', reject);
    });
  }
  base = `http://127.0.0.1:${server.address().port}`;

  ({ rows: [site] } = await pool.query(
    `INSERT INTO sites (code, name, timezone) VALUES ($1, 'SAP Claim Site', $2) RETURNING id`,
    [`SAPS${process.pid}`, TIMEZONE]
  ));
  siteIds.push(site.id);
  const department = await insertOrgUnit(null, 'department', 'SAP Department');
  section = await insertOrgUnit(department.id, 'section', 'Cutting MTU');
  otherSection = await insertOrgUnit(department.id, 'section', 'Shapping');

  const { rows: [definition] } = await pool.query(
    `INSERT INTO shift_definitions (site_id, code, name, start_time, duration_minutes, break_minutes)
     VALUES ($1, $2, 'Day shift', '06:00', 480, 30) RETURNING id`,
    [site.id, `SAPSD${process.pid}`]
  );
  definitionIds.push(definition.id);
  shiftOf = {};
  for (const day of PRODUCTION_DAYS) {
    const { rows: [row] } = await pool.query(
      `INSERT INTO shift_instances
         (site_id, org_unit_id, shift_definition_id, production_date, starts_at, ends_at, planned_production_minutes)
       VALUES ($1, $2, $3, $4, $5, $6, 450) RETURNING id`,
      [site.id, section.id, definition.id, day, `${dayBefore(day)}T23:00:00Z`, `${day}T07:00:00Z`]
    );
    shiftIds.push(row.id);
    shiftOf[day] = row.id;
  }

  opEmp = await insertEmployee('Opal');
  op2Emp = await insertEmployee('Opera');
  tlEmp = await insertEmployee('Tilda');
  goneEmp = await insertEmployee('Gone', { active: false });
  const readerEmp = await insertEmployee('Rhea');
  const outsiderEmp = await insertEmployee('Oskar');
  op = await insertAccount({ grants: [{ orgUnitId: section.id, write: false }], employeeId: opEmp.id });
  op2 = await insertAccount({ grants: [{ orgUnitId: section.id, write: false }], employeeId: op2Emp.id });
  floater = await insertAccount({ grants: [{ orgUnitId: section.id, write: false }] });
  reader = await insertAccount({ grants: [{ orgUnitId: section.id, write: false }], employeeId: readerEmp.id });
  outsider = await insertAccount({ grants: [{ orgUnitId: otherSection.id, write: true }], employeeId: outsiderEmp.id });
  tl = await insertAccount({ role: 'supervisor', grants: [{ orgUnitId: section.id, write: true }], employeeId: tlEmp.id });
  admin = await insertAccount({ role: 'admin' });

  const { rows: [created] } = await pool.query(
    `INSERT INTO production_sap_pools (site_id, org_unit_id, team_leader_employee_nos, work_centre_prefix, valid_from)
     VALUES ($1, $2, ARRAY['900170'], 'MTU', '2026-10-01') RETURNING id`,
    [site.id, section.id]
  );
  poolIds.push(created.id);
  sapPool = created;
});

test.after(async () => {
  claimsService.setClock(null);
  const owner = await pool.connect();
  try {
    await owner.query('ALTER TABLE production_sap_claim_log DISABLE TRIGGER production_sap_claim_log_append_only');
    await owner.query('DELETE FROM production_sap_claim_log WHERE by_account_id = ANY($1)', [accountIds]);
    await owner.query('ALTER TABLE production_sap_claim_log ENABLE TRIGGER production_sap_claim_log_append_only');
  } finally {
    owner.release();
  }
  const { rows: pools } = await pool.query('SELECT id FROM production_sap_pools WHERE org_unit_id = ANY($1)', [orgUnitIds]);
  poolIds.push(...pools.map((r) => r.id));
  await pool.query('DELETE FROM production_sap_claims WHERE pool_id = ANY($1)', [poolIds]);
  await pool.query('DELETE FROM production_sap_pools WHERE id = ANY($1)', [poolIds]);
  await pool.query('DELETE FROM shift_instances WHERE id = ANY($1)', [shiftIds]);
  await pool.query('DELETE FROM shift_definitions WHERE id = ANY($1)', [definitionIds]);
  await pool.query('DELETE FROM app_user_org_units WHERE app_user_id = ANY($1)', [accountIds]);
  await pool.query('DELETE FROM app_users WHERE id = ANY($1)', [accountIds]);
  await pool.query('DELETE FROM employees WHERE id = ANY($1)', [employeeIds]);
  await pool.query('DELETE FROM org_units WHERE id = ANY($1)', [orgUnitIds]);
  await pool.query('DELETE FROM sites WHERE id = ANY($1)', [siteIds]);
  await pool.query('DROP SCHEMA IF EXISTS sap CASCADE');
  await new Promise((resolve) => server.close(resolve));
  await closePool();
  await pool.end();
  await closeMtuPool();
});

// Must run first: the second Pool is created lazily and cached.
test('with no MTU_DATABASE_URL the SAP routes answer 503 after authentication, and the Platform-only routes still work', async () => {
  assert.strictEqual(process.env.MTU_DATABASE_URL, undefined);
  const calls = [
    ['GET', '/pool?date=2026-12-21'], ['POST', '/claims', { confirmation: 1, counter: 1 }],
    ['POST', '/claims/batch', { batch: 'X', date: '2026-12-21' }],
    ['POST', '/claims/assign', { confirmation: 1, counter: 1, employeeId: opEmp.id }],
    ['GET', '/expired?from=2026-12-01&to=2026-12-02'], ['GET', '/void']
  ];
  for (const [method, urlPath, body] of calls) {
    const anonymous = await api(method, null, urlPath, body);
    assert.strictEqual(anonymous.status, 401, `${method} ${urlPath}`);
    const answered = await api(method, tl, urlPath, body);
    assert.strictEqual(answered.status, 503, `${method} ${urlPath}: ${JSON.stringify(answered.body)}`);
    assert.strictEqual(answered.body.error, 'sap_unavailable');
  }
  // The Platform's own totals do not need SAP.
  const mine = await get(op, '/mine?from=2026-12-21&to=2026-12-21');
  assert.strictEqual(mine.status, 200, JSON.stringify(mine.body));
  assert.deepStrictEqual(mine.body.items, []);
  assert.strictEqual(mine.body.totalQuantity, 0);
  assert.strictEqual((await post(tl, '/claims/999999/remove')).status, 404);

  process.env.MTU_DATABASE_URL = ownerUrl();
  await pool.query('DROP SCHEMA IF EXISTS sap CASCADE');
  await pool.query(fs.readFileSync(path.join(__dirname, '..', 'fixtures', 'sap-schema.sql'), 'utf8'));
  await seedFile('mon.xlsx', '2026-12-21T09:00:00Z');
  await seedFile('weekend.xlsx', '2026-12-21T02:00:00Z');
  await seedFile('old.xlsx', '2026-12-11T05:00:00Z');
  const mon = { date: '2026-12-21' };
  await seedRow('mon.xlsx', { ...mon, confirmation: 1001, qty: 100 });
  await seedRow('mon.xlsx', { ...mon, confirmation: 1002, qty: 50 });
  await seedRow('mon.xlsx', { ...mon, confirmation: 1003, batch: 'LOT-B' });
  await seedRow('mon.xlsx', { ...mon, confirmation: 1004, batch: 'LOT-C', wc: 'MTU02' });
  await seedRow('mon.xlsx', { ...mon, confirmation: 1005 });
  await seedRow('mon.xlsx', { ...mon, confirmation: 2001, time: '14:00:00' }); // 20:00 plant: after the shift, unfiled
  await seedRow('mon.xlsx', { ...mon, confirmation: 4999, employee: 555555 }); // not a pool Team Leader
  await seedRow('weekend.xlsx', { confirmation: 3001, date: '2026-12-18' });
  await seedRow('weekend.xlsx', { confirmation: 3002, date: '2026-12-19' }); // Saturday: no shift
  await seedRow('old.xlsx', { confirmation: 4001, date: '2026-12-11' });
  await seedRow('old.xlsx', { confirmation: 4002, date: '2026-12-11' });
  claimsService.setClock(() => new Date(TUESDAY));
});

test('the pool defaults to the previous Production day and lists the rows with their facts', async () => {
  const read = await get(op, '/pool');
  assert.strictEqual(read.status, 200, JSON.stringify(read.body));
  assert.deepStrictEqual(read.body.rows.map((r) => r.confirmation), ['1001', '1002', '1003', '1004', '1005', '2001']);
  const [first] = read.body.rows;
  assert.deepStrictEqual(
    { ...first, declaredAt: undefined, poolId: undefined, orgUnitId: undefined },
    {
      confirmation: '1001', counter: '1', workCentre: 'MTU01', productCode: 'M1', batch: 'LOT-A', quantity: 100,
      qtyKg: 1.5, declaredAt: undefined, shiftInstanceId: shiftOf['2026-12-21'], productionDate: '2026-12-21',
      windowOpen: true, poolId: undefined, orgUnitId: undefined, claim: null
    }
  );
  assert.strictEqual(read.body.rows[5].shiftInstanceId, null); // unfiled
  assert.strictEqual(read.body.rows[5].productionDate, '2026-12-21');

  const byCentre = await get(op, '/pool?date=2026-12-21&workCentre=MTU02');
  assert.deepStrictEqual(byCentre.body.rows.map((r) => r.confirmation), ['1004']);
  const byShift = await get(op, `/pool?date=2026-12-21&shiftInstanceId=${shiftOf['2026-12-21']}`);
  assert.strictEqual(byShift.body.rows.length, 5);
  assert.strictEqual((await get(op, '/pool?date=2026-13-40')).status, 400);
  assert.strictEqual((await get(op, '/pool?shiftInstanceId=abc')).status, 400);
  assert.deepStrictEqual((await get(outsider, '/pool')).body.rows, []);
});

test('a claim credits the Account\'s own Employee, ignores a body employeeId, snapshots the row and logs it', async () => {
  const made = await post(op, '/claims', { confirmation: '1001', counter: '1', employeeId: op2Emp.id });
  assert.strictEqual(made.status, 201, JSON.stringify(made.body));
  assert.strictEqual(made.body.employeeId, opEmp.id);
  assert.strictEqual(made.body.employeeName, opEmp.display_name);
  assert.strictEqual(made.body.state, 'live');
  const { rows: [stored] } = await pool.query('SELECT * FROM production_sap_claims WHERE id = $1', [made.body.id]);
  assert.strictEqual(stored.employee_id, opEmp.id);
  assert.strictEqual(stored.claimed_by_account_id, op.id);
  assert.strictEqual(stored.shift_instance_id, shiftOf['2026-12-21']);
  assert.strictEqual(stored.batch, 'LOT-A');
  assert.strictEqual(Number(stored.quantity), 100);
  assert.strictEqual(stored.pool_id, sapPool.id);
  assert.deepStrictEqual(await logsOf(made.body.id), [
    { action: 'claim', by_account_id: op.id, from_employee_id: null, to_employee_id: opEmp.id }
  ]);
  const listed = (await get(op2, '/pool?date=2026-12-21')).body.rows.find((r) => r.confirmation === '1001');
  assert.deepStrictEqual(listed.claim, { id: made.body.id, employeeId: opEmp.id, employeeName: opEmp.display_name, state: 'live' });
});

test('claim refusals: unlinked, malformed, not in the pool, taken, outside the Section, unfiled, racing', async () => {
  assert.strictEqual((await post(floater, '/claims', { confirmation: 1002, counter: 1 })).body.code, 'EMPLOYEE_REQUIRED');
  assert.strictEqual((await post(floater, '/claims', { confirmation: 1002, counter: 1 })).status, 400);
  assert.strictEqual((await post(op, '/claims', { confirmation: 'x', counter: 1 })).status, 400);
  const missing = await post(op, '/claims', { confirmation: 9999, counter: 9 });
  assert.deepStrictEqual([missing.status, missing.body.code], [404, 'NOT_IN_POOL']);
  assert.strictEqual((await post(op, '/claims', { confirmation: 4999, counter: 1 })).body.code, 'NOT_IN_POOL');
  const taken = await post(op2, '/claims', { confirmation: 1001, counter: 1 });
  assert.deepStrictEqual([taken.status, taken.body.code], [409, 'ALREADY_CLAIMED']);
  const outside = await post(outsider, '/claims', { confirmation: 1002, counter: 1 });
  assert.deepStrictEqual([outside.status, outside.body.code], [403, 'OUTSIDE_GRANTED_ORG_UNITS']);
  const unfiled = await post(op, '/claims', { confirmation: 2001, counter: 1 });
  assert.deepStrictEqual([unfiled.status, unfiled.body.code], [409, 'SHIFT_NOT_FILED']);

  // Two people at once: exactly one wins (the unique index, mapped to 409).
  const race = await Promise.all([
    post(op, '/claims', { confirmation: 1004, counter: 1 }),
    post(op2, '/claims', { confirmation: 1004, counter: 1 })
  ]);
  assert.deepStrictEqual(race.map((r) => r.status).sort(), [201, 409]);
  assert.strictEqual(race.find((r) => r.status === 409).body.code, 'ALREADY_CLAIMED');
  const { rows } = await pool.query("SELECT 1 FROM production_sap_claims WHERE confirmation = 1004 AND state = 'live'");
  assert.strictEqual(rows.length, 1);
});

test('a batch claim takes every open unclaimed row of the batch for the caller and says why it skipped the rest', async () => {
  const done = await post(op2, '/claims/batch', { batch: 'LOT-A', date: '2026-12-21' });
  assert.strictEqual(done.status, 200, JSON.stringify(done.body));
  assert.deepStrictEqual(done.body.claimed.map((c) => c.confirmation), ['1002', '1005']);
  assert.ok(done.body.claimed.every((c) => c.employeeId === op2Emp.id));
  assert.deepStrictEqual(
    done.body.skipped.map((s) => [s.confirmation, s.reason]),
    [['1001', 'ALREADY_CLAIMED'], ['2001', 'SHIFT_NOT_FILED']]
  );
  assert.strictEqual((await post(op2, '/claims/batch', { batch: '', date: '2026-12-21' })).status, 400);
  assert.strictEqual((await post(op2, '/claims/batch', { batch: 'LOT-A', date: 'soon' })).status, 400);
  assert.strictEqual((await post(floater, '/claims/batch', { batch: 'LOT-B', date: '2026-12-21' })).body.code, 'EMPLOYEE_REQUIRED');
});

test('remove needs an edit Grant, lets the row be claimed again, and logs', async () => {
  const claim = (await get(op, '/pool?date=2026-12-21')).body.rows.find((r) => r.confirmation === '1002').claim;
  assert.strictEqual((await post(reader, `/claims/${claim.id}/remove`)).status, 403);
  assert.strictEqual((await post(outsider, `/claims/${claim.id}/remove`)).status, 403);
  assert.strictEqual((await post(tl, '/claims/999999/remove')).body.code, 'CLAIM_NOT_FOUND');
  const removed = await post(tl, `/claims/${claim.id}/remove`);
  assert.strictEqual(removed.status, 200, JSON.stringify(removed.body));
  assert.deepStrictEqual(await logsOf(claim.id), [
    { action: 'claim', by_account_id: op2.id, from_employee_id: null, to_employee_id: op2Emp.id },
    { action: 'remove', by_account_id: tl.id, from_employee_id: op2Emp.id, to_employee_id: null }
  ]);
  const again = await post(tl, `/claims/${claim.id}/remove`);
  assert.deepStrictEqual([again.status, again.body.code], [409, 'CLAIM_NOT_LIVE']);
  const reclaimed = await post(op, '/claims', { confirmation: 1002, counter: 1 });
  assert.strictEqual(reclaimed.status, 201, JSON.stringify(reclaimed.body));
  assert.notStrictEqual(reclaimed.body.id, claim.id);
});

test('reassign needs an edit Grant and an active Employee, and logs from and to', async () => {
  const claim = (await get(op, '/pool?date=2026-12-21')).body.rows.find((r) => r.confirmation === '1005').claim;
  assert.strictEqual((await post(reader, `/claims/${claim.id}/reassign`, { employeeId: opEmp.id })).status, 403);
  assert.strictEqual((await post(tl, '/claims/999999/reassign', { employeeId: opEmp.id })).body.code, 'CLAIM_NOT_FOUND');
  for (const employeeId of [goneEmp.id, '999999', undefined, 'x']) {
    const bad = await post(tl, `/claims/${claim.id}/reassign`, { employeeId });
    assert.deepStrictEqual([bad.status, bad.body.code], [400, 'EMPLOYEE_INVALID'], String(employeeId));
  }
  const moved = await post(tl, `/claims/${claim.id}/reassign`, { employeeId: opEmp.id });
  assert.strictEqual(moved.status, 200, JSON.stringify(moved.body));
  assert.strictEqual(moved.body.employeeId, opEmp.id);
  assert.deepStrictEqual((await logsOf(claim.id)).pop(), {
    action: 'reassign', by_account_id: tl.id, from_employee_id: op2Emp.id, to_employee_id: opEmp.id
  });
  await post(tl, `/claims/${claim.id}/remove`);
  const dead = await post(tl, `/claims/${claim.id}/reassign`, { employeeId: op2Emp.id });
  assert.deepStrictEqual([dead.status, dead.body.code], [409, 'CLAIM_NOT_LIVE']);
});

test('the claim window closes after 3 Production days; the Team Leader reassigns, lists and assigns expired rows', async () => {
  // Row 4001/4002 were loaded Friday 11 December. Tuesday 15th is Production day 3.
  claimsService.setClock(() => new Date('2026-12-15T03:00:00Z'));
  const open = await get(op, '/pool?date=2026-12-11');
  assert.deepStrictEqual(open.body.rows.map((r) => r.windowOpen), [true, true]);
  const first = await post(op, '/claims', { confirmation: 4001, counter: 1 });
  assert.strictEqual(first.status, 201, JSON.stringify(first.body));

  claimsService.setClock(() => new Date('2026-12-16T03:00:00Z'));
  const closed = await get(op, '/pool?date=2026-12-11');
  assert.deepStrictEqual(closed.body.rows.map((r) => r.windowOpen), [false, false]);
  const refused = await post(op, '/claims', { confirmation: 4002, counter: 1 });
  assert.deepStrictEqual([refused.status, refused.body.code], [409, 'CLAIM_WINDOW_CLOSED']);
  const batch = await post(op, '/claims/batch', { batch: 'LOT-A', date: '2026-12-11' });
  assert.deepStrictEqual(batch.body.skipped.map((s) => [s.confirmation, s.reason]), [
    ['4001', 'ALREADY_CLAIMED'], ['4002', 'CLAIM_WINDOW_CLOSED']
  ]);

  // Reassign after the window is allowed.
  const moved = await post(tl, `/claims/${first.body.id}/reassign`, { employeeId: op2Emp.id });
  assert.strictEqual(moved.status, 200, JSON.stringify(moved.body));

  // The expired view: closed and unclaimed, and a manager-only door.
  assert.strictEqual((await get(reader, '/expired?from=2026-12-11&to=2026-12-11')).status, 403);
  assert.strictEqual((await get(tl, '/expired?from=2026-12-11')).status, 400);
  assert.strictEqual((await get(tl, '/expired?from=2026-12-12&to=2026-12-11')).status, 400);
  const expired = await get(tl, '/expired?from=2026-12-11&to=2026-12-11');
  assert.strictEqual(expired.status, 200, JSON.stringify(expired.body));
  assert.deepStrictEqual(expired.body.rows.map((r) => r.confirmation), ['4002']);

  // Assign it.
  assert.strictEqual((await post(reader, '/claims/assign', { confirmation: 4002, counter: 1, employeeId: opEmp.id })).status, 403);
  assert.strictEqual((await post(tl, '/claims/assign', { confirmation: 9999, counter: 1, employeeId: opEmp.id })).body.code, 'NOT_IN_POOL');
  assert.strictEqual((await post(tl, '/claims/assign', { confirmation: 4002, counter: 1, employeeId: goneEmp.id })).body.code, 'EMPLOYEE_INVALID');
  const assigned = await post(tl, '/claims/assign', { confirmation: 4002, counter: 1, employeeId: opEmp.id });
  assert.strictEqual(assigned.status, 201, JSON.stringify(assigned.body));
  assert.strictEqual(assigned.body.employeeId, opEmp.id);
  assert.deepStrictEqual(await logsOf(assigned.body.id), [
    { action: 'claim', by_account_id: tl.id, from_employee_id: null, to_employee_id: opEmp.id }
  ]);
  assert.strictEqual((await post(tl, '/claims/assign', { confirmation: 4002, counter: 1, employeeId: opEmp.id })).body.code, 'ALREADY_CLAIMED');
  assert.deepStrictEqual((await get(tl, '/expired?from=2026-12-11&to=2026-12-11')).body.rows, []);
  claimsService.setClock(() => new Date(TUESDAY));
});

test('a Friday to Sunday load that reached the database on Monday counts its window from Monday', async () => {
  // Wednesday 23rd: counted from the Friday declaration the window would be shut
  // (18, 21, 22, 23); counted from the Monday load it is Production day 3.
  claimsService.setClock(() => new Date('2026-12-23T03:00:00Z'));
  const fri = await get(op, '/pool?date=2026-12-18');
  assert.deepStrictEqual(fri.body.rows.map((r) => [r.confirmation, r.windowOpen, r.shiftInstanceId]), [['3001', true, shiftOf['2026-12-18']]]);
  const sat = await get(op, '/pool?date=2026-12-19');
  assert.deepStrictEqual(sat.body.rows.map((r) => [r.confirmation, r.windowOpen, r.shiftInstanceId]), [['3002', true, null]]);
  assert.strictEqual((await post(op, '/claims', { confirmation: 3001, counter: 1 })).status, 201);

  claimsService.setClock(() => new Date('2026-12-24T03:00:00Z'));
  assert.strictEqual((await get(op, '/pool?date=2026-12-18')).body.rows[0].windowOpen, false);
  claimsService.setClock(() => new Date(TUESDAY));
});

test('a claimed row SAP no longer holds is void, for its claimant and for the Section\'s Team Leader', async () => {
  const before = await get(op, '/void');
  assert.deepStrictEqual(before.body.claims, []);
  await pool.query('DELETE FROM sap.zppfacman WHERE confirmation = 1001');
  const own = await get(op, '/void');
  assert.strictEqual(own.status, 200, JSON.stringify(own.body));
  assert.deepStrictEqual(own.body.claims.map((c) => [c.confirmation, c.employeeId, c.state]), [['1001', opEmp.id, 'live']]);
  assert.deepStrictEqual((await get(op2, '/void')).body.claims.map((c) => c.confirmation), []);
  const section = await get(tl, '/void');
  assert.ok(section.body.claims.some((c) => c.confirmation === '1001'));
  assert.deepStrictEqual((await get(reader, '/void')).body.claims, []);
  assert.strictEqual((await get(admin, '/void')).status, 200);
});

test('/mine sums the caller\'s live claims per Production day and Shift', async () => {
  const mine = await get(op, '/mine?from=2026-12-11&to=2026-12-22');
  assert.strictEqual(mine.status, 200, JSON.stringify(mine.body));
  // op holds: 1001 (100), 1002 (50, re-claimed), 1004 (100, won the race or not), 4002 (100, assigned), 3001 (100)
  const { rows } = await pool.query(
    `SELECT to_char(production_date, 'YYYY-MM-DD') AS day, sum(quantity)::float AS qty, count(*)::int AS n
       FROM production_sap_claims WHERE employee_id = $1 AND state = 'live' GROUP BY production_date ORDER BY 1`,
    [opEmp.id]
  );
  assert.deepStrictEqual(
    mine.body.items.map((i) => [i.productionDate, i.quantity, i.claims]),
    rows.map((r) => [r.day, r.qty, r.n])
  );
  assert.ok(mine.body.items.every((i) => i.shiftName === 'Day shift' && i.shiftInstanceId === shiftOf[i.productionDate]));
  assert.strictEqual(mine.body.totalQuantity, rows.reduce((s, r) => s + r.qty, 0));
  const monday = mine.body.items.find((i) => i.productionDate === '2026-12-21');
  assert.ok(monday.quantity >= 150);
  assert.strictEqual((await get(op, '/mine?from=2026-12-11')).status, 400);
  assert.deepStrictEqual((await get(op, '/mine?from=2026-11-01&to=2026-11-02')).body.items, []);
  assert.strictEqual((await get(floater, '/mine?from=2026-12-11&to=2026-12-22')).body.code, 'EMPLOYEE_REQUIRED');
});

test('pool configuration: an edit Grant or an administrator may read and write it', async () => {
  const body = { orgUnitId: otherSection.id, teamLeaderEmployeeNos: ['111', '222'], workCentrePrefix: 'ZZ', validFrom: '2026-12-01' };
  assert.strictEqual((await post(reader, '/pools', { ...body, orgUnitId: section.id })).status, 403);
  assert.strictEqual((await post(tl, '/pools', body)).status, 403); // no Grant on the other Section
  assert.strictEqual((await post(admin, '/pools', { ...body, teamLeaderEmployeeNos: [] })).status, 400);
  assert.strictEqual((await post(admin, '/pools', { ...body, validTo: '2026-11-01' })).status, 400);
  assert.strictEqual((await post(admin, '/pools', { ...body, orgUnitId: '999999' })).status, 404);
  const created = await post(admin, '/pools', body);
  assert.strictEqual(created.status, 201, JSON.stringify(created.body));
  assert.deepStrictEqual(
    { ...created.body, id: undefined, siteId: undefined },
    { id: undefined, siteId: undefined, orgUnitId: otherSection.id, orgUnitName: 'Shapping', teamLeaderEmployeeNos: ['111', '222'],
      workCentrePrefix: 'ZZ', validFrom: '2026-12-01', validTo: null }
  );
  const updated = await api('PUT', admin, `/pools/${created.body.id}`, { ...body, validTo: '2026-12-31' });
  assert.strictEqual(updated.status, 200, JSON.stringify(updated.body));
  assert.strictEqual(updated.body.validTo, '2026-12-31');
  assert.strictEqual((await api('PUT', tl, `/pools/${created.body.id}`, body)).status, 403);
  assert.strictEqual((await api('PUT', admin, '/pools/999999', body)).status, 404);
  const mineOnly = await get(tl, '/pools');
  assert.deepStrictEqual(mineOnly.body.pools.map((p) => p.id), [sapPool.id]);
  assert.strictEqual((await get(reader, '/pools')).body.pools.length, 0);
  assert.ok((await get(admin, '/pools')).body.pools.some((p) => p.id === created.body.id));
});

test('every act wrote its claim log row', async () => {
  const { rows } = await pool.query(
    `SELECT action, count(*)::int AS n FROM production_sap_claim_log WHERE by_account_id = ANY($1) GROUP BY action ORDER BY action`,
    [accountIds]
  );
  const counts = Object.fromEntries(rows.map((r) => [r.action, r.n]));
  assert.ok(counts.claim >= 8 && counts.remove >= 2 && counts.reassign >= 2, JSON.stringify(counts));
});

test('a row older than the 21-day key lookup can no longer be assigned', async () => {
  claimsService.setClock(() => new Date('2027-01-20T03:00:00Z')); // 4001/4002 date_cet 2026-12-11 is 40 days back
  const gone = await post(tl, '/claims/assign', { confirmation: 4001, counter: 1, employeeId: opEmp.id });
  assert.strictEqual(gone.body.code, 'NOT_IN_POOL');
  claimsService.setClock(() => new Date(TUESDAY));
});

test('expired: 403 only for a non-admin with no edit Grant on a configured pool; an empty list when no pools exist', async () => {
  const bare = await insertOrgUnit(section.id, 'section', 'No pool here');
  const manager = await insertAccount({ role: 'supervisor', grants: [{ orgUnitId: bare.id, write: true }] });
  assert.strictEqual((await get(manager, '/expired?from=2026-12-11&to=2026-12-11')).status, 403);
  // Remove every pool (FK and append-only triggers off for this session only).
  const owner = await pool.connect();
  try {
    await owner.query('SET session_replication_role = replica');
    await owner.query('DELETE FROM production_sap_claim_log');
    await owner.query('DELETE FROM production_sap_claims');
    await owner.query('DELETE FROM production_sap_pools');
    await owner.query('SET session_replication_role = DEFAULT');
  } finally {
    owner.release();
  }
  const empty = await get(admin, '/expired?from=2026-12-11&to=2026-12-11');
  assert.deepStrictEqual([empty.status, empty.body.rows], [200, []]);
});
