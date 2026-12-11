/*
 * Anonymising a former Employee over HTTP (ADR-0075), against a real database
 * and a real local session — the same seam as plant.test.js (see that file's
 * header).
 *
 * Everything observable is read back through the API: the directory, the
 * leave-request register (a business record that must survive, now naming the
 * pseudonym), the work-hours summary and the old session. Two assertions read
 * Postgres directly, as the named exception in AGENTS.md: the emptied
 * Signature image and the audit_log scrub, because no endpoint exposes a
 * departed Employee's Signature or the audit trail.
 *
 * Inserts its own rows and removes them in `test.after()`; the audit rows its
 * writes leave behind stay in `audit_log`, as in every other file.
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
let adminHeaders;
let memberHeaders;
let adminId;
let targetEmployeeId;
let targetAccountId;
let targetHeaders;
let leaveRequestId;
let signatureId;
let activeEmployeeId;
let selfEmployeeId;
let selfHeaders;
let first;

const accountIds = [];
const employeeIds = [];
const tag = `anon${process.pid}`;

async function headersFor(subject) {
  return { authorization: `Bearer ${await tokenFor(subject)}` };
}

async function insertAccount(subject, role, employeeId = null) {
  const { rows: [row] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, employee_id)
     VALUES ($1, $2, $3, $4, TRUE, $5) RETURNING id`,
    [`${subject}@example.com`, `Name of ${subject}`, role, subject, employeeId]
  );
  accountIds.push(row.id);
  return row.id;
}

async function insertEmployee(suffix, { active }) {
  const { rows: [row] } = await pool.query(
    `INSERT INTO employees (employee_no, first_name, last_name, work_email, is_active, hired_on, terminated_on)
     VALUES ($1, 'Fiona', $2, $3, $4, '2020-01-01', $5) RETURNING id`,
    [`${tag}-${suffix}`, `Leaver${suffix}`, `${tag}-${suffix}@plant.example`, active, active ? null : '2026-01-31']
  );
  employeeIds.push(row.id);
  return row.id;
}

function anonymise(headers, id) {
  return fetch(`${base}/api/people/employees/${id}/anonymise`, { method: 'POST', headers });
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

  adminId = await insertAccount(`${tag}-admin`, 'admin');
  await insertAccount(`${tag}-member`, 'operator');
  adminHeaders = await headersFor(`${tag}-admin`);
  memberHeaders = await headersFor(`${tag}-member`);

  targetEmployeeId = await insertEmployee('t', { active: false });
  targetAccountId = await insertAccount(`${tag}-leaver`, 'operator', targetEmployeeId);
  targetHeaders = await headersFor(`${tag}-leaver`);
  await pool.query(
    `INSERT INTO account_credentials (app_user_id, password_hash) VALUES ($1, 'x-hash')`,
    [targetAccountId]
  );
  await pool.query(
    `INSERT INTO employee_floor_credentials (employee_id, pin_hash) VALUES ($1, 'pin-hash')`,
    [targetEmployeeId]
  );
  ({ rows: [{ id: signatureId }] } = await pool.query(
    `INSERT INTO employee_signatures (employee_id, image, image_bytes, origin, set_by_account_id)
     VALUES ($1, '\\x89504e47'::bytea, 4, 'upload', $2) RETURNING id`,
    [targetEmployeeId, targetAccountId]
  ));
  ({ rows: [{ id: leaveRequestId }] } = await pool.query(
    `INSERT INTO leave_requests (employee_id, absence_reason_id, starts_on, ends_on, note, requested_by_account_id)
     VALUES ($1, (SELECT id FROM absence_reasons ORDER BY id LIMIT 1), '2025-03-03', '2025-03-04',
             'private medical remark', $2) RETURNING id`,
    [targetEmployeeId, adminId]
  ));
  // A change that writes the personal remark into the audit trail.
  await pool.query(`UPDATE leave_requests SET note = 'private medical remark v2' WHERE id = $1`, [leaveRequestId]);

  activeEmployeeId = await insertEmployee('a', { active: true });
  selfEmployeeId = await insertEmployee('s', { active: false });
  await insertAccount(`${tag}-self`, 'admin', selfEmployeeId);
  selfHeaders = await headersFor(`${tag}-self`);
});

test.after(async () => {
  await pool.query('DELETE FROM leave_requests WHERE employee_id = ANY($1)', [employeeIds]);
  await pool.query('DELETE FROM employee_signatures WHERE employee_id = ANY($1)', [employeeIds]);
  await pool.query('DELETE FROM employee_floor_credentials WHERE employee_id = ANY($1)', [employeeIds]);
  await pool.query('DELETE FROM app_users WHERE id = ANY($1)', [accountIds]);
  await pool.query('DELETE FROM employees WHERE id = ANY($1)', [employeeIds]);
  await closePool();
  await new Promise((resolve) => server.close(resolve));
});

test('a non-administrator gets 403 and nothing changes', async () => {
  const res = await anonymise(memberHeaders, targetEmployeeId);
  assert.strictEqual(res.status, 403);
  const detail = await (await fetch(`${base}/api/people/employees/${targetEmployeeId}`, { headers: adminHeaders })).json();
  assert.strictEqual(detail.employee.firstName, 'Fiona');
});

test('an unknown Employee is 404 and an active one is 409', async () => {
  assert.strictEqual((await anonymise(adminHeaders, 999999999)).status, 404);
  const res = await anonymise(adminHeaders, activeEmployeeId);
  assert.strictEqual(res.status, 409);
  const detail = await (await fetch(`${base}/api/people/employees/${activeEmployeeId}`, { headers: adminHeaders })).json();
  assert.strictEqual(detail.employee.firstName, 'Fiona');
});

test('an administrator cannot anonymise the Employee record of their own Account', async () => {
  const res = await anonymise(selfHeaders, selfEmployeeId);
  assert.strictEqual(res.status, 403);
});

test('a departed Employee is anonymised in place', async () => {
  const res = await anonymise(adminHeaders, targetEmployeeId);
  assert.strictEqual(res.status, 200);
  first = await res.json();
  assert.strictEqual(first.employeeId, String(targetEmployeeId));
  assert.strictEqual(first.reference, `ANON-${targetEmployeeId}`);
  assert.ok(!Number.isNaN(Date.parse(first.anonymisedAt)));

  const { employee } = await (await fetch(`${base}/api/people/employees/${targetEmployeeId}`, { headers: adminHeaders })).json();
  assert.strictEqual(employee.employeeNo, first.reference);
  assert.strictEqual(employee.firstName, first.reference);
  assert.strictEqual(employee.lastName, '');
  assert.strictEqual(employee.workEmail, null);
  assert.strictEqual(employee.isActive, false);
  assert.strictEqual(employee.hiredOn, '2020-01-01');
  assert.strictEqual(employee.terminatedOn, '2026-01-31');

  const list = await (await fetch(`${base}/api/people/employees?search=Leaver`, { headers: adminHeaders })).json();
  assert.ok(!JSON.stringify(list).includes(`${tag}-t@plant.example`));
  assert.ok(!JSON.stringify(list).includes('Leavert'));
});

test('the Employee detail says when an Employee was anonymised', async () => {
  const id = await insertEmployee('d', { active: false });
  const read = async () => (await (await fetch(`${base}/api/people/employees/${id}`, { headers: adminHeaders })).json()).employee;
  assert.strictEqual((await read()).anonymisedAt, null);
  assert.strictEqual((await anonymise(adminHeaders, id)).status, 200);
  const { anonymisedAt } = await read();
  assert.strictEqual(typeof anonymisedAt, 'string');
  assert.ok(!Number.isNaN(Date.parse(anonymisedAt)));
});

test('business records survive and name the pseudonym, without the personal remark', async () => {
  const res = await fetch(`${base}/api/people/leave-requests/${leaveRequestId}`, { headers: adminHeaders });
  assert.strictEqual(res.status, 200);
  const { leaveRequest } = await res.json();
  assert.strictEqual(leaveRequest.employee.employeeNo, first.reference);
  assert.ok(leaveRequest.employee.displayName.startsWith(first.reference));
  assert.strictEqual(leaveRequest.note, null);
  assert.strictEqual(leaveRequest.startsOn.slice(0, 10), '2025-03-03');

  const hours = await fetch(`${base}/api/people/employees/${targetEmployeeId}/work-hours`, { headers: adminHeaders });
  assert.strictEqual(hours.status, 200);
});

test('the former Employee\'s old session no longer works and the Account is switched off', async () => {
  const res = await fetch(`${base}/api/people/employees/${targetEmployeeId}`, { headers: targetHeaders });
  assert.strictEqual(res.status, 401);
  const { rows: [creds] } = await pool.query(
    'SELECT (SELECT count(*) FROM account_credentials WHERE app_user_id = $1) AS n, (SELECT email FROM app_users WHERE id = $1) AS email',
    [targetAccountId]
  );
  assert.strictEqual(creds.n, '0');
  assert.strictEqual(creds.email, `anon-${targetEmployeeId}@anonymised.invalid`);
  const accounts = await (await fetch(`${base}/api/people/accounts`, { headers: adminHeaders })).json();
  const account = accounts.accounts.find((a) => String(a.id) === String(targetAccountId));
  assert.strictEqual(account.isActive, false);
  assert.strictEqual(account.displayName, first.reference);
});

test('the Signature image is emptied and the audit trail holds no personal values', async () => {
  // Direct database reads: no endpoint exposes either (AGENTS.md's named exception).
  const { rows: [sig] } = await pool.query(
    'SELECT octet_length(image) AS bytes, image_bytes, kept FROM employee_signatures WHERE id = $1', [signatureId]
  );
  assert.deepStrictEqual({ ...sig }, { bytes: 0, image_bytes: 0, kept: false });

  const { rows } = await pool.query(
    `SELECT coalesce(old_values::text, '') || coalesce(new_values::text, '') AS blob FROM audit_log
      WHERE (table_name = 'app_users' AND record_id = $1)
         OR (table_name = 'leave_requests' AND record_id = $2)
         OR (table_name = 'employee_signatures' AND record_id = $3)
         OR (table_name = 'employee_floor_credentials' AND record_id IN
             (SELECT record_id FROM audit_log WHERE table_name = 'employee_floor_credentials'
                 AND (old_values ->> 'employee_id' = $4 OR new_values ->> 'employee_id' = $4)))`,
    [targetAccountId, leaveRequestId, signatureId, String(targetEmployeeId)]
  );
  assert.ok(rows.length > 0);
  for (const { blob } of rows) {
    assert.ok(!blob.includes('private medical remark'));
    assert.ok(!blob.includes(`${tag}-leaver@example.com`));
    assert.ok(!blob.includes('pin-hash'));
  }
  const { rows: [event] } = await pool.query(
    `SELECT changed_by, new_values FROM audit_log WHERE table_name = 'employees' AND record_id = $1
      ORDER BY id DESC LIMIT 1`, [targetEmployeeId]
  );
  assert.strictEqual(event.changed_by, String(adminId));
  assert.deepStrictEqual(event.new_values, { event: 'anonymised', ref: first.reference });
});

test('a second call answers 200 with the same body and changes nothing', async () => {
  const res = await anonymise(adminHeaders, targetEmployeeId);
  assert.strictEqual(res.status, 200);
  assert.deepStrictEqual(await res.json(), first);
});
