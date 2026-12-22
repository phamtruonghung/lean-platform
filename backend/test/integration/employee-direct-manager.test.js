/*
 * An Employee's direct manager (`employees.manager_employee_id`), over HTTP:
 * set, change and clear it on PATCH /employees/:id, set it on POST /employees,
 * the refusals (itself, an unknown Employee, a loop in the reporting line, a
 * non-integer), the detail view's `manager`, and the PPL_DIRECTORY_CHANGE gate.
 * Same seam as directory.test.js. ("Manager" is also an Account role; this is
 * the reporting line, unrelated to it.)
 *
 * Every Account and Employee this file inserts is deleted again in
 * `test.after()`; shared tables are never truncated.
 *
 * Needs a database with every migration applied. Set DATABASE_URL first.
 */

const test = require('node:test');
const assert = require('node:assert');
const { tokenFor } = require('../helpers/session');

let server;
let base;
let pool;
let closePool;
let adminToken;
let memberToken;

const insertedAccountIds = [];
const insertedEmployeeIds = [];

let counter = 0;
function uniqueCode(prefix) {
  counter += 1;
  return `${prefix}${process.pid}${counter}`;
}

async function authHeader(subject) {
  return { authorization: `Bearer ${await tokenFor(subject)}` };
}

async function insertAccount(role, label) {
  const subject = `direct-manager-${label}-${process.pid}`;
  const { rows: [row] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status)
     VALUES ($1, $2, $3, $4, TRUE, 'approved') RETURNING id`,
    [`${subject}@example.com`, `Direct Manager Test ${label}`, role, subject]
  );
  insertedAccountIds.push(row.id);
  return authHeader(subject);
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

  adminToken = await insertAccount('admin', 'admin');
  memberToken = await insertAccount('operator', 'member');
});

test.after(async () => {
  await pool.query('DELETE FROM employees WHERE id = ANY($1)', [insertedEmployeeIds]);
  await pool.query('DELETE FROM app_users WHERE id = ANY($1)', [insertedAccountIds]);
  await new Promise((resolve) => server.close(resolve));
  await closePool();
});

function post(body, token = adminToken) {
  return fetch(`${base}/api/people/employees`, {
    method: 'POST',
    headers: { ...token, 'content-type': 'application/json' },
    body: JSON.stringify(body)
  });
}

function patch(id, body, token = adminToken) {
  return fetch(`${base}/api/people/employees/${id}`, {
    method: 'PATCH',
    headers: { ...token, 'content-type': 'application/json' },
    body: JSON.stringify(body)
  });
}

async function detail(id) {
  const response = await fetch(`${base}/api/people/employees/${id}`, { headers: adminToken });
  assert.strictEqual(response.status, 200);
  return (await response.json()).employee;
}

async function createEmployee(extra = {}, label = 'Person') {
  const response = await post({
    employeeNo: uniqueCode('DM'), firstName: 'Direct', lastName: label, ...extra
  });
  const body = await response.json();
  assert.strictEqual(response.status, 201, JSON.stringify(body));
  insertedEmployeeIds.push(body.employee.id);
  return body.employee;
}

// Ids come back over the wire as strings (BIGINT); a request names one as an integer.

async function assertRefused(response, fragment) {
  const body = await response.json();
  assert.strictEqual(response.status, 400, JSON.stringify(body));
  assert.match(body.message, fragment);
}

test('PATCH sets an Employee\'s direct manager, and the response carries it', async () => {
  const boss = await createEmployee({}, 'Boss');
  const worker = await createEmployee({}, 'Worker');
  const response = await patch(worker.id, { managerEmployeeId: Number(boss.id) });
  assert.strictEqual(response.status, 200);
  assert.strictEqual((await response.json()).employee.managerEmployeeId, boss.id);
});

test('PATCH changes a direct manager to another Employee', async () => {
  const first = await createEmployee({}, 'First');
  const second = await createEmployee({}, 'Second');
  const worker = await createEmployee({ managerEmployeeId: Number(first.id) }, 'Worker');
  const response = await patch(worker.id, { managerEmployeeId: Number(second.id) });
  assert.strictEqual(response.status, 200);
  assert.strictEqual((await detail(worker.id)).manager.id, second.id);
});

test('PATCH with managerEmployeeId null clears the direct manager; leaving it out leaves it alone', async () => {
  const boss = await createEmployee({}, 'Boss');
  const worker = await createEmployee({ managerEmployeeId: Number(boss.id) }, 'Worker');

  const untouched = await patch(worker.id, { lastName: 'Renamed' });
  assert.strictEqual(untouched.status, 200);
  assert.strictEqual((await detail(worker.id)).manager.id, boss.id);

  const cleared = await patch(worker.id, { managerEmployeeId: null });
  assert.strictEqual(cleared.status, 200);
  assert.strictEqual((await cleared.json()).employee.managerEmployeeId, null);
  assert.strictEqual((await detail(worker.id)).manager, null);
});

test('POST creates an Employee with a direct manager', async () => {
  const boss = await createEmployee({}, 'Boss');
  const worker = await createEmployee({ managerEmployeeId: Number(boss.id) }, 'Worker');
  assert.strictEqual(worker.managerEmployeeId, boss.id);
  assert.strictEqual((await detail(worker.id)).manager.id, boss.id);
});

test('POST refuses an unknown direct manager and creates nothing', async () => {
  const employeeNo = uniqueCode('DMX');
  const response = await post({ employeeNo, firstName: 'No', lastName: 'Boss', managerEmployeeId: 2147483000 });
  await assertRefused(response, /existing Employee/);
  const { rowCount } = await pool.query('SELECT 1 FROM employees WHERE employee_no = $1', [employeeNo]);
  assert.strictEqual(rowCount, 0);
});

test('the detail view returns the direct manager as {id, employeeNo, displayName}, and null when there is none', async () => {
  const boss = await createEmployee({}, 'Boss');
  const worker = await createEmployee({ managerEmployeeId: Number(boss.id) }, 'Worker');
  assert.deepStrictEqual((await detail(worker.id)).manager, {
    id: boss.id, employeeNo: boss.employeeNo, displayName: boss.displayName
  });
  assert.strictEqual((await detail(boss.id)).manager, null);
});

test('PATCH refuses an Employee as their own direct manager', async () => {
  const person = await createEmployee({}, 'Solo');
  await assertRefused(await patch(person.id, { managerEmployeeId: Number(person.id) }), /own direct manager/);
  assert.strictEqual((await detail(person.id)).manager, null);
});

test('PATCH refuses an unknown Employee as direct manager', async () => {
  const person = await createEmployee({}, 'Solo');
  await assertRefused(await patch(person.id, { managerEmployeeId: 2147483000 }), /existing Employee/);
});

test('PATCH refuses a direct manager who already reports to the Employee (A -> B, then B -> A)', async () => {
  const a = await createEmployee({}, 'A');
  const b = await createEmployee({}, 'B');
  assert.strictEqual((await patch(a.id, { managerEmployeeId: Number(b.id) })).status, 200);
  await assertRefused(await patch(b.id, { managerEmployeeId: Number(a.id) }), /report to themselves/);
  assert.strictEqual((await detail(b.id)).manager, null);
});

test('PATCH refuses a three-step loop (A -> B -> C, then C -> A)', async () => {
  const a = await createEmployee({}, 'A');
  const b = await createEmployee({}, 'B');
  const c = await createEmployee({}, 'C');
  assert.strictEqual((await patch(a.id, { managerEmployeeId: Number(b.id) })).status, 200);
  assert.strictEqual((await patch(b.id, { managerEmployeeId: Number(c.id) })).status, 200);
  await assertRefused(await patch(c.id, { managerEmployeeId: Number(a.id) }), /report to themselves/);
  assert.strictEqual((await detail(c.id)).manager, null);
});

test('PATCH refuses a direct manager that is not an integer ("5", 1.5, true)', async () => {
  const boss = await createEmployee({}, 'Boss');
  const worker = await createEmployee({}, 'Worker');
  for (const value of [String(boss.id), 1.5, true]) {
    await assertRefused(await patch(worker.id, { managerEmployeeId: value }), /must be an Employee id/);
  }
  assert.strictEqual((await detail(worker.id)).manager, null);
});

test('POST refuses a direct manager that is not an integer', async () => {
  const response = await post({ employeeNo: uniqueCode('DMS'), firstName: 'A', lastName: 'B', managerEmployeeId: '5' });
  await assertRefused(response, /must be an Employee id/);
});

test('an Account without PPL_DIRECTORY_CHANGE is refused with 403 when setting a direct manager', async () => {
  const boss = await createEmployee({}, 'Boss');
  const worker = await createEmployee({}, 'Worker');
  const response = await patch(worker.id, { managerEmployeeId: Number(boss.id) }, memberToken);
  assert.strictEqual(response.status, 403);
  assert.strictEqual((await detail(worker.id)).manager, null);
});
