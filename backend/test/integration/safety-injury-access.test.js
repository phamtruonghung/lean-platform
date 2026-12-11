/*
 * ADR-0074: an injury is health data, so who the injury happened to, what it
 * was and where on the body are readable only with a safety permission code
 * (SAF_CLASSIFY) AND a Grant carrying Safety authority reaching the incident's
 * Org Unit — or as the injured person. Measured over HTTP against a real
 * database, the same seam safety-incidents.test.js uses.
 *
 * The permission half is the one ADR-0037 alone did not enforce: SAF_CLASSIFY
 * is removable from a role in the Roles Screen, and before ADR-0074 an Account
 * left without it still read the diagnosis through its Grant.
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

const accountIds = [];
const siteIds = [];
const orgUnitIds = [];
const incidentIds = [];
const employeeIds = [];
const injuryTypeIds = [];
const bodyPartIds = [];

let counter = 0;
function uniqueCode(prefix) {
  counter += 1;
  return `${prefix}${process.pid}${counter}`;
}

async function insertAccount({ role = 'operator', grants = [], employeeId = null } = {}) {
  const subject = uniqueCode('siacct');
  const { rows: [account] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status, employee_id)
     VALUES ($1, $2, $3, $4, TRUE, 'approved', $5) RETURNING id`,
    [`${subject}@example.com`, `Injury Access ${subject}`, role, subject, employeeId]
  );
  accountIds.push(account.id);
  for (const grant of grants) {
    await pool.query(
      `INSERT INTO app_user_org_units (app_user_id, org_unit_id, can_write, safety_authority)
       VALUES ($1, $2, $3, $4)`,
      [account.id, grant.orgUnitId, grant.write ?? false, grant.safety ?? false]
    );
  }
  return { id: account.id, token: { authorization: 'Bearer ' + (await tokenFor(subject)) } };
}

async function call(method, path, token, body) {
  const response = await fetch(`${base}${path}`, {
    method,
    headers: { ...token, 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body)
  });
  return { status: response.status, body: await response.json().catch(() => null) };
}

const RESTRICTED = [
  'employeeId', 'employeeName', 'injuryTypeId', 'injuryTypeCode', 'injuryTypeName',
  'bodyPartId', 'bodyPartCode', 'bodyPartName', 'bodyPartRegion'
];

function assertRedacted(incident, label) {
  for (const key of RESTRICTED) {
    assert.ok(!(key in incident), `${label}: ${key} must be absent`);
  }
  for (const event of incident.events ?? []) {
    assert.notStrictEqual(event.kind, 'classification', `${label}: classification event must be dropped`);
  }
}

function assertIdentified(incident, label) {
  assert.strictEqual(String(incident.employeeId), String(employee.id), `${label}: employeeId`);
  assert.ok(incident.injuryTypeId, `${label}: injuryTypeId`);
  assert.ok(incident.bodyPartId, `${label}: bodyPartId`);
}

let site;
let area;
let employee;
let incidentId;
let admin;
let recorder; // operator, write Grant, NO safety Grant
let authority; // supervisor with Safety authority on the area
let injured; // operator linked to the injured Employee, no safety Grant

async function removeCodeEverywhere(code) {
  const { rows } = await pool.query(
    'SELECT app_role_id FROM app_role_permissions WHERE permission_code = $1',
    [code]
  );
  assert.ok(rows.length > 0);
  await pool.query('DELETE FROM app_role_permissions WHERE permission_code = $1', [code]);
  return rows.map((row) => row.app_role_id);
}

async function restoreCodeEverywhere(roleIds, code) {
  for (const roleId of roleIds) {
    await pool.query(
      'INSERT INTO app_role_permissions (app_role_id, permission_code) VALUES ($1, $2)',
      [roleId, code]
    );
  }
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

  const { rows: [siteRow] } = await pool.query(
    `INSERT INTO sites (code, name, timezone) VALUES ($1, 'Injury Access Site', 'Asia/Ho_Chi_Minh') RETURNING id`,
    [uniqueCode('SIAS')]
  );
  site = siteRow;
  siteIds.push(site.id);
  const { rows: [areaRow] } = await pool.query(
    `INSERT INTO org_units (site_id, code, name, unit_type) VALUES ($1, $2, 'Injury Area', 'area') RETURNING id`,
    [site.id, uniqueCode('SIAO')]
  );
  area = areaRow;
  orgUnitIds.push(area.id);

  const { rows: [emp] } = await pool.query(
    `INSERT INTO employees (employee_no, first_name, last_name, is_active)
     VALUES ($1, 'Hurt', 'Person', TRUE) RETURNING id`,
    [uniqueCode('SIAE')]
  );
  employee = emp;
  employeeIds.push(emp.id);
  const { rows: [type] } = await pool.query(
    `INSERT INTO injury_types (code, name) VALUES ($1, 'Fracture') RETURNING id`,
    [uniqueCode('SIAIT')]
  );
  injuryTypeIds.push(type.id);
  const { rows: [part] } = await pool.query(
    `INSERT INTO body_parts (code, name, region) VALUES ($1, 'Left hand', 'upper_limb') RETURNING id`,
    [uniqueCode('SIABP')]
  );
  bodyPartIds.push(part.id);

  admin = await insertAccount({ role: 'admin' });
  recorder = await insertAccount({ grants: [{ orgUnitId: area.id, write: true }] });
  authority = await insertAccount({ role: 'supervisor', grants: [{ orgUnitId: area.id, write: true, safety: true }] });
  injured = await insertAccount({ employeeId: employee.id, grants: [{ orgUnitId: area.id }] });

  const recorded = await call('POST', `/api/safety/sites/${site.id}/incidents`, authority.token, {
    orgUnitId: area.id,
    occurredAt: '2026-04-10T08:00:00Z',
    incidentType: 'injury',
    severityLevel: 'lost_time',
    description: 'Hand caught in a guard.',
    employeeId: employee.id,
    injuryTypeId: type.id,
    bodyPartId: part.id
  });
  assert.strictEqual(recorded.status, 201, JSON.stringify(recorded.body));
  incidentId = recorded.body.incident.id;
  incidentIds.push(incidentId);
});

test.after(async () => {
  await pool.query('DELETE FROM safety_incidents WHERE id = ANY($1)', [incidentIds]);
  await pool.query('DELETE FROM injury_types WHERE id = ANY($1)', [injuryTypeIds]);
  await pool.query('DELETE FROM body_parts WHERE id = ANY($1)', [bodyPartIds]);
  await pool.query('DELETE FROM app_user_org_units WHERE app_user_id = ANY($1)', [accountIds]);
  await pool.query('DELETE FROM app_users WHERE id = ANY($1)', [accountIds]);
  await pool.query('DELETE FROM employees WHERE id = ANY($1)', [employeeIds]);
  await pool.query('DELETE FROM org_units WHERE id = ANY($1)', [orgUnitIds]);
  await pool.query('DELETE FROM sites WHERE id = ANY($1)', [siteIds]);
  await new Promise((resolve) => server.close(resolve));
  await closePool();
});

async function readEverywhere(token) {
  const list = await call('GET', `/api/safety/sites/${site.id}/incidents`, token);
  const detail = await call('GET', `/api/safety/incidents/${incidentId}`, token);
  assert.strictEqual(list.status, 200, JSON.stringify(list.body));
  assert.strictEqual(detail.status, 200, JSON.stringify(detail.body));
  return {
    list: list.body.incidents.find((row) => row.id === incidentId),
    detail: detail.body.incident
  };
}

test('a holder of the code and a Safety Grant reads the identity, injury type and body part', async () => {
  const { list, detail } = await readEverywhere(authority.token);
  assertIdentified(list, 'list');
  assertIdentified(detail, 'detail');
});

test('the injured person reads their own, without any Grant carrying Safety authority', async () => {
  const { list, detail } = await readEverywhere(injured.token);
  assertIdentified(list, 'list');
  assertIdentified(detail, 'detail');
});

test('an Account with no Safety Grant gets list and detail redacted', async () => {
  const { list, detail } = await readEverywhere(recorder.token);
  assertRedacted(list, 'list');
  assertRedacted(detail, 'detail');
});

test('an administrator with no Safety Grant gets them redacted (ADR-0037)', async () => {
  const { list, detail } = await readEverywhere(admin.token);
  assertRedacted(list, 'list');
  assertRedacted(detail, 'detail');
});

test('write responses are redacted for an Account without the Grant', async () => {
  const recorded = await call('POST', `/api/safety/sites/${site.id}/incidents`, recorder.token, {
    orgUnitId: area.id,
    occurredAt: '2026-04-11T08:00:00Z',
    incidentType: 'property_damage',
    severityLevel: 'near_miss',
    description: 'Guard rail clipped.'
  });
  assert.strictEqual(recorded.status, 201, JSON.stringify(recorded.body));
  incidentIds.push(recorded.body.incident.id);
  assertRedacted(recorded.body.incident, 'record');

  const moved = await call('POST', `/api/safety/incidents/${incidentId}/status`, recorder.token, { status: 'investigating' });
  assert.strictEqual(moved.status, 200, JSON.stringify(moved.body));
  assertRedacted(moved.body.incident, 'status');
});

test('a Safety Grant without the SAF_CLASSIFY code is redacted, and the injured person still reads their own', async () => {
  const roleIds = await removeCodeEverywhere('SAF_CLASSIFY');
  try {
    const held = await readEverywhere(authority.token);
    assertRedacted(held.list, 'list');
    assertRedacted(held.detail, 'detail');

    const own = await readEverywhere(injured.token);
    assertIdentified(own.list, 'own list');
    assertIdentified(own.detail, 'own detail');
  } finally {
    await restoreCodeEverywhere(roleIds, 'SAF_CLASSIFY');
  }
  const restored = await readEverywhere(authority.token);
  assertIdentified(restored.detail, 'restored');
});
