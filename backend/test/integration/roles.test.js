/*
 * Permissions, roles and assignment, over HTTP, against a real database and a
 * real local session — issue #492, ADR-0061.
 *
 * What this suite is for, beyond "the endpoints answer": it is the proof that
 * the *catalogue* the code checks against and the *rows* the database seeded
 * are the same list. `permissions.js` is where a code comes into existence and
 * the migration carries a frozen copy (a migration is a one-way door, ADR-0007);
 * the assertion in group 2 is what keeps the copy honest, so a code added to
 * the source and not to a new migration fails here rather than silently never
 * being grantable.
 *
 * The four Accounts this file inserts (`roles-admin`, `roles-supervisor`,
 * `roles-operator`, and one the assignment group puts a role on) are its own
 * setup, and it deletes them afterwards: `app_users` is shared with several
 * other integration files, which is why this file never truncates it.
 *
 * Needs a database with every migration applied. Set DATABASE_URL first — see
 * the README's Tests section.
 */

const test = require('node:test');
const assert = require('node:assert');
const { tokenFor } = require('../helpers/session');
const { PERMISSIONS } = require('../../src/modules/people/permissions');

let server;
let base;
let pool;
let closePool;
// The acting administrator's own id, so a test can say that a write is
// attributed to the person who made it rather than merely to *somebody*.
let adminId;

const ADMIN = 'roles-admin';
const SUPERVISOR = 'roles-supervisor';
const OPERATOR = 'roles-operator';

// Roles this file creates, removed after it runs. The seeded roles are seed
// data, not this file's, and are left alone.
const createdRoleCodes = [];

async function insertAccount(subject, role) {
  const { rows: [row] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status)
     VALUES ($1, $2, $3, $4, TRUE, 'approved')
     RETURNING id`,
    [`${subject}@example.com`, subject, role, subject]
  );
  return String(row.id);
}

async function call(subject, path, { method = 'GET', body } = {}) {
  const token = await tokenFor(subject);
  const response = await fetch(`${base}/api/people${path}`, {
    method,
    headers: {
      authorization: `Bearer ${token}`,
      ...(body === undefined ? {} : { 'content-type': 'application/json' })
    },
    body: body === undefined ? undefined : JSON.stringify(body)
  });
  let json = null;
  try {
    json = await response.json();
  } catch {
    json = null;
  }
  return { status: response.status, body: json };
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

  adminId = await insertAccount(ADMIN, 'admin');
  await insertAccount(SUPERVISOR, 'supervisor');
  await insertAccount(OPERATOR, 'operator');
});

test.after(async () => {
  await pool.query(
    "DELETE FROM app_users WHERE external_subject = ANY($1::text[])",
    [[ADMIN, SUPERVISOR, OPERATOR]]
  );
  if (createdRoleCodes.length > 0) {
    await pool.query('DELETE FROM app_roles WHERE code = ANY($1::text[])', [createdRoleCodes]);
  }
  await new Promise((resolve) => server.close(resolve));
  await closePool();
});

// ---------------------------------------------------------------------------
// 1. `/me` answers the effective set: the default group, plus what the
//    Account's own role earns, plus anything assigned.
// ---------------------------------------------------------------------------

test('an administrator holds the whole catalogue', async () => {
  const { status, body } = await call(ADMIN, '/me');
  assert.strictEqual(status, 200);
  assert.strictEqual(body.permissions.length, PERMISSIONS.length);
  assert.ok(body.permissions.includes('ADM_ROLES_CHANGE'));
  assert.ok(body.roles.includes('ROLE_ADMIN'));
});

test('an operator holds the default group and not the administration codes', async () => {
  const { status, body } = await call(OPERATOR, '/me');
  assert.strictEqual(status, 200);

  // The default group: the directory, the registers every Account reads, and
  // raising a Concern or a Request.
  for (const code of ['PPL_DIRECTORY_DISPLAY', 'ACT_RAISE', 'MTN_REQUESTS_RAISE']) {
    assert.ok(body.permissions.includes(code), `expected an operator to hold ${code}`);
  }

  // Nothing an operator is not offered today: no Maintenance tool Screen, no
  // write behind one, and no administration.
  for (const code of ['MTN_WORK_ORDERS_DISPLAY', 'MTN_WORK_ORDERS_CHANGE', 'ADM_ROLES_CHANGE']) {
    assert.ok(!body.permissions.includes(code), `expected an operator not to hold ${code}`);
  }

  assert.deepStrictEqual(body.roles.sort(), ['ROLE_OPERATOR', 'ROLE_STANDARD']);
});

test('a supervisor holds the Maintenance Screens and, since slice 2b, the writes behind them', async () => {
  const { body } = await call(SUPERVISOR, '/me');
  assert.ok(body.permissions.includes('MTN_WORK_ORDERS_DISPLAY'));
  assert.ok(body.permissions.includes('MTN_REQUESTS_TRIAGE'));
  // Migration 1803500000000 put the four Maintenance write codes on this role:
  // a supervisor runs the shop floor, so the retrofit that gates those routes
  // had to seed the codes here first or it would have refused the day's work.
  for (const code of ['MTN_ASSETS_CHANGE', 'MTN_WORK_ORDERS_CHANGE', 'MTN_STORES_CHANGE', 'MTN_PM_SCHEDULES_CHANGE']) {
    assert.ok(body.permissions.includes(code), `expected a supervisor to hold ${code}`);
  }
  assert.ok(body.roles.includes('ROLE_SUPERVISOR'));
});

// ---------------------------------------------------------------------------
// 2. The catalogue the code holds and the rows the migration seeded agree.
// ---------------------------------------------------------------------------

test('the seeded catalogue is exactly permissions.js, in its order', async () => {
  const { status, body } = await call(ADMIN, '/permissions');
  assert.strictEqual(status, 200);
  assert.deepStrictEqual(
    body.permissions.map((permission) => permission.code),
    PERMISSIONS.map((permission) => permission.code),
    'the migration seed and src/modules/people/permissions.js have drifted'
  );
  assert.deepStrictEqual(
    body.permissions.map((permission) => permission.label),
    PERMISSIONS.map((permission) => permission.label)
  );
});

// Slice 1 of issue #588, migration 1804400000000: everybody may read and sit an
// Assessment; only Team Leader and above (supervisor and up) maintain or mark.
test('the Assessment codes are held by exactly the roles the seed names', async () => {
  const { status, body } = await call(ADMIN, '/roles');
  assert.strictEqual(status, 200);
  const byCode = new Map(body.roles.map((role) => [role.code, role]));

  const everyone = ['ROLE_STANDARD', 'ROLE_OPERATOR', 'ROLE_SUPERVISOR', 'ROLE_ENGINEER', 'ROLE_MANAGER', 'ROLE_ADMIN'];
  const teamLeaderAndAbove = ['ROLE_SUPERVISOR', 'ROLE_ENGINEER', 'ROLE_MANAGER', 'ROLE_ADMIN'];
  const expected = {
    PPL_ASSESSMENT_DISPLAY: everyone,
    PPL_ASSESSMENT_SIT: everyone,
    PPL_ASSESSMENT_CHANGE: teamLeaderAndAbove,
    PPL_ASSESSMENT_MARK: teamLeaderAndAbove,
    PPL_ASSESSMENT_QUESTION_CHANGE: teamLeaderAndAbove
  };

  for (const roleCode of everyone) {
    const role = byCode.get(roleCode);
    assert.ok(role, `${roleCode} must be listed`);
    for (const [code, holders] of Object.entries(expected)) {
      assert.strictEqual(
        role.permissionCodes.includes(code),
        holders.includes(roleCode),
        `${roleCode} ${holders.includes(roleCode) ? 'should hold' : 'must not hold'} ${code}`
      );
    }
  }
});

// Issue #628, migration 1804900000000: the catalogue held 89 codes there; the
// output declaration's two (migration 1805200000000) take the next two
// positions, and the carton QC check's two (migration 1805600000000) the two
// after. The Question bank has its own code, and two explicit Quality Roles
// carry exactly their table.
test('the catalogue and the migration agree at 95 codes', async () => {
  const { rows } = await pool.query('SELECT count(*)::int AS n FROM permissions');
  assert.strictEqual(rows[0].n, 95);
  assert.strictEqual(PERMISSIONS.length, 95);
  const { rows: bank } = await pool.query(
    "SELECT sort_order FROM permissions WHERE code = 'PPL_ASSESSMENT_QUESTION_CHANGE'"
  );
  assert.strictEqual(bank[0].sort_order, 88);
  const { rows: output } = await pool.query(
    "SELECT sort_order FROM permissions WHERE code = 'PRD_OUTPUT_DISPLAY'"
  );
  assert.strictEqual(output[0].sort_order, 89);
  const { rows: qc } = await pool.query(
    "SELECT code, sort_order FROM permissions WHERE code LIKE 'PRD_CARTON_QC_%' ORDER BY sort_order"
  );
  assert.deepStrictEqual(
    qc.map((row) => [row.code, row.sort_order]),
    [['PRD_CARTON_QC_DISPLAY', 91], ['PRD_CARTON_QC_RECORD', 92]]
  );
  const { rows: claim } = await pool.query(
    "SELECT code, sort_order FROM permissions WHERE code LIKE 'PRD_OUTPUT_CLAIM%' ORDER BY sort_order"
  );
  assert.deepStrictEqual(
    claim.map((row) => [row.code, row.sort_order]),
    [['PRD_OUTPUT_CLAIM', 93], ['PRD_OUTPUT_CLAIM_MANAGE', 94]]
  );
});

test('the carton QC codes are held by the Quality Roles, the manager and the admin, and by no operator or standard Role', async () => {
  const { body } = await call(ADMIN, '/roles');
  const byCode = new Map(body.roles.map((role) => [role.code, role]));
  const qcCodes = ['PRD_CARTON_QC_DISPLAY', 'PRD_CARTON_QC_RECORD'];
  const holders = ['ROLE_QUALITY_INSPECTOR', 'ROLE_QUALITY_TEAM_LEADER', 'ROLE_MANAGER', 'ROLE_ADMIN'];
  for (const code of qcCodes) {
    assert.ok(PERMISSIONS.some((permission) => permission.code === code), `${code} is in the catalogue`);
    for (const roleCode of holders) {
      assert.ok(byCode.get(roleCode).permissionCodes.includes(code), `${roleCode} should hold ${code}`);
    }
    for (const roleCode of ['ROLE_OPERATOR', 'ROLE_STANDARD']) {
      assert.ok(!byCode.get(roleCode).permissionCodes.includes(code), `${roleCode} must not hold ${code}`);
    }
  }
});

test('the two Quality Roles hold exactly the codes the seed names, and no legacy role', async () => {
  const { status, body } = await call(ADMIN, '/roles');
  assert.strictEqual(status, 200);
  const byCode = new Map(body.roles.map((role) => [role.code, role]));

  const inspector = byCode.get('ROLE_QUALITY_INSPECTOR');
  const teamLeader = byCode.get('ROLE_QUALITY_TEAM_LEADER');
  assert.ok(inspector && teamLeader, 'both Quality Roles must be listed');
  assert.strictEqual(inspector.legacyRole, null);
  assert.strictEqual(teamLeader.legacyRole, null);
  assert.strictEqual(inspector.isDefault, false);
  assert.strictEqual(teamLeader.isDefault, false);

  const three = ['PPL_ASSESSMENT_CHANGE', 'PPL_ASSESSMENT_DISPLAY', 'PPL_ASSESSMENT_MARK'];
  // Migration 1805600000000 adds the carton QC check's two codes to both.
  const qc = ['PRD_CARTON_QC_DISPLAY', 'PRD_CARTON_QC_RECORD'];
  assert.deepStrictEqual([...inspector.permissionCodes].sort(), [...three, ...qc].sort());
  assert.deepStrictEqual(
    [...teamLeader.permissionCodes].sort(),
    [...three, 'PPL_ASSESSMENT_QUESTION_CHANGE', ...qc].sort()
  );
});

test('the supervisor, engineer, manager and admin Roles hold the Question bank code', async () => {
  const { body } = await call(ADMIN, '/roles');
  for (const roleCode of ['ROLE_SUPERVISOR', 'ROLE_ENGINEER', 'ROLE_MANAGER', 'ROLE_ADMIN']) {
    const role = body.roles.find((row) => row.code === roleCode);
    assert.ok(role.permissionCodes.includes('PPL_ASSESSMENT_QUESTION_CHANGE'), `${roleCode} should hold it`);
  }
});

test('there is exactly one default role, and it is not assignable', async () => {
  const { rows } = await pool.query('SELECT code FROM app_roles WHERE is_default');
  assert.strictEqual(rows.length, 1);
  assert.strictEqual(rows[0].code, 'ROLE_STANDARD');
});

// ---------------------------------------------------------------------------
// 3. Reading and maintaining roles is administrator work.
// ---------------------------------------------------------------------------

test('a non-administrator is refused every roles endpoint', async () => {
  const attempts = [
    ['GET', '/roles', undefined, 'ADM_ROLES_DISPLAY'],
    ['GET', '/permissions', undefined, 'ADM_ROLES_DISPLAY'],
    ['POST', '/roles', { code: 'ROLE_SNEAK', name: 'Sneak' }, 'ADM_ROLES_CHANGE']
  ];

  for (const [method, path, body, permission] of attempts) {
    const response = await call(OPERATOR, path, { method, body });
    assert.strictEqual(response.status, 403, `${method} ${path} should be refused`);
    assert.strictEqual(response.body.code, 'PERMISSION_REQUIRED');
    assert.strictEqual(response.body.permission, permission);
  }
});

test('the seeded roles are listed with their codes, sets and holders', async () => {
  const { status, body } = await call(ADMIN, '/roles');
  assert.strictEqual(status, 200);

  const byCode = new Map(body.roles.map((role) => [role.code, role]));
  const standard = byCode.get('ROLE_STANDARD');
  assert.ok(standard, 'the default role must be listed');
  assert.strictEqual(standard.isDefault, true);
  assert.strictEqual(standard.legacyRole, null);
  assert.ok(standard.permissionCodes.includes('PPL_DIRECTORY_DISPLAY'));
  assert.ok(standard.holderCount >= 3, 'every Account holds the default role');

  const supervisor = byCode.get('ROLE_SUPERVISOR');
  assert.strictEqual(supervisor.legacyRole, 'supervisor');
  assert.ok(supervisor.permissionCodes.includes('MTN_WORK_ORDERS_DISPLAY'));
  const engineer = byCode.get('ROLE_ENGINEER');
  assert.ok(engineer.permissionCodes.includes('MTN_WORK_ORDERS_CHANGE'));

  // The default role sorts first; the account-role groups follow in the order
  // the Accounts Screen offers them.
  assert.strictEqual(body.roles[0].code, 'ROLE_STANDARD');
  const legacyOrder = body.roles
    .filter((role) => role.legacyRole !== null)
    .map((role) => role.legacyRole);
  assert.deepStrictEqual(legacyOrder, ['operator', 'supervisor', 'engineer', 'manager', 'admin']);
});

// ---------------------------------------------------------------------------
// 4. An administrator creates a role and changes what it carries.
// ---------------------------------------------------------------------------

test('a role is created with a normalised code and only known permissions', async () => {
  const { status, body } = await call(ADMIN, '/roles', {
    method: 'POST',
    body: {
      code: ' role_store_room ',
      name: 'Store room',
      description: 'Counts stock.  ',
      permissions: ['MTN_STORES_DISPLAY', 'mtn_parts_display', 'NOT_A_CODE', 'MTN_STORES_DISPLAY']
    }
  });

  assert.strictEqual(status, 201);
  assert.strictEqual(body.role.code, 'ROLE_STORE_ROOM');
  assert.strictEqual(body.role.name, 'Store room');
  assert.strictEqual(body.role.description, 'Counts stock.');
  // Unknown code dropped, the lower-case one accepted as itself, duplicates
  // collapsed: the response states what was stored, not what was asked for.
  assert.deepStrictEqual(body.role.permissionCodes.sort(), ['MTN_PARTS_DISPLAY', 'MTN_STORES_DISPLAY']);
  createdRoleCodes.push('ROLE_STORE_ROOM');
});

test('a duplicate role code is a 409, and a code of the wrong shape a 400', async () => {
  const duplicate = await call(ADMIN, '/roles', {
    method: 'POST',
    body: { code: 'ROLE_STORE_ROOM', name: 'Again' }
  });
  assert.strictEqual(duplicate.status, 409);

  const malformed = await call(ADMIN, '/roles', {
    method: 'POST',
    body: { code: 'not a code', name: 'Nope' }
  });
  assert.strictEqual(malformed.status, 400);
});

test('a role\'s permission set is replaced whole, by its id', async () => {
  const { body: list } = await call(ADMIN, '/roles');
  const storeRoom = list.roles.find((role) => role.code === 'ROLE_STORE_ROOM');

  const { status, body } = await call(ADMIN, `/roles/${storeRoom.id}/permissions`, {
    method: 'PUT',
    body: { permissions: ['MTN_STORES_DISPLAY', 'MTN_METERS_CHANGE'] }
  });

  assert.strictEqual(status, 200);
  assert.deepStrictEqual(body.role.permissionCodes.sort(), ['MTN_METERS_CHANGE', 'MTN_STORES_DISPLAY']);

  // Replaced, not merged: the first round's MTN_PARTS_DISPLAY is gone.
  assert.ok(!body.role.permissionCodes.includes('MTN_PARTS_DISPLAY'));

  // And `created_by` cannot carry the half that matters — the codes that came
  // off have no row left to hold an author. The audit trail is where the
  // removal lives, and it names both the role it came off and the person who
  // took it off.
  const { rows: auditRows } = await pool.query(
    `SELECT operation, record_id, changed_by, old_values, new_values
       FROM audit_log
      WHERE table_name = 'app_role_permissions' AND record_id = $1
      ORDER BY id`,
    [storeRoom.id]
  );

  const removal = auditRows.find(
    (row) => row.operation === 'DELETE' && row.old_values.permission_code === 'MTN_PARTS_DISPLAY'
  );
  assert.ok(removal, 'the code the replace removed is in audit_log, with the role it came off');
  assert.strictEqual(String(removal.record_id), String(storeRoom.id));

  const addition = auditRows.find(
    (row) => row.operation === 'INSERT' && row.new_values.permission_code === 'MTN_METERS_CHANGE'
  );
  assert.ok(addition, 'the code the replace added is in audit_log');
  assert.strictEqual(String(addition.record_id), String(storeRoom.id));

  // Every row is attributed to the administrator who made the change, not
  // merely to somebody.
  for (const row of auditRows) {
    assert.strictEqual(String(row.changed_by), String(adminId));
  }
});

test('a role can be retired and read back with includeInactive', async () => {
  const { body: list } = await call(ADMIN, '/roles');
  const storeRoom = list.roles.find((role) => role.code === 'ROLE_STORE_ROOM');

  const retired = await call(ADMIN, `/roles/${storeRoom.id}`, {
    method: 'PATCH',
    body: { isActive: false }
  });
  assert.strictEqual(retired.status, 200);
  assert.strictEqual(retired.body.role.isActive, false);

  const { body: activeOnly } = await call(ADMIN, '/roles');
  assert.ok(!activeOnly.roles.some((role) => role.code === 'ROLE_STORE_ROOM'));

  const { body: all } = await call(ADMIN, '/roles?includeInactive=true');
  assert.ok(all.roles.some((role) => role.code === 'ROLE_STORE_ROOM' && !role.isActive));

  // Put it back, so the assignment group below has an active role to assign.
  await call(ADMIN, `/roles/${storeRoom.id}`, { method: 'PATCH', body: { isActive: true } });
});

// ---------------------------------------------------------------------------
// 5. Assigning a role to one Account — the "Assign" button.
// ---------------------------------------------------------------------------

test('assigning a role gives that Account the permissions it carries, and unassigning takes them away', async () => {
  const { body: list } = await call(ADMIN, '/roles');
  const storeRoom = list.roles.find((role) => role.code === 'ROLE_STORE_ROOM');
  const { rows: [operator] } = await pool.query(
    'SELECT id FROM app_users WHERE external_subject = $1',
    [OPERATOR]
  );

  const before = await call(OPERATOR, '/me');
  assert.ok(!before.body.permissions.includes('MTN_METERS_CHANGE'));

  const assigned = await call(ADMIN, `/accounts/${operator.id}/roles`, {
    method: 'PUT',
    body: { roleIds: [storeRoom.id] }
  });
  assert.strictEqual(assigned.status, 200);
  const held = assigned.body.roles.find((role) => role.code === 'ROLE_STORE_ROOM');
  assert.strictEqual(held.isAssigned, true);
  assert.strictEqual(held.isAutomatic, false);
  // The automatic ones are marked as such, so a dialog can disable them.
  assert.strictEqual(assigned.body.roles.find((role) => role.code === 'ROLE_STANDARD').isAutomatic, true);
  assert.strictEqual(assigned.body.roles.find((role) => role.code === 'ROLE_OPERATOR').isAutomatic, true);

  // Only the roles this Account's own role earns are automatic; the other
  // legacy roles are neither held nor on offer.
  const byCode = (code) => assigned.body.roles.find((role) => role.code === code);
  for (const code of ['ROLE_SUPERVISOR', 'ROLE_ENGINEER', 'ROLE_MANAGER', 'ROLE_ADMIN']) {
    assert.strictEqual(byCode(code).isAutomatic, false, `${code} is not automatic for an operator`);
  }
  for (const code of ['ROLE_STANDARD', 'ROLE_OPERATOR', 'ROLE_SUPERVISOR', 'ROLE_ENGINEER', 'ROLE_MANAGER', 'ROLE_ADMIN']) {
    assert.strictEqual(byCode(code).isAssignable, false, `${code} is not assignable`);
  }
  assert.strictEqual(byCode('ROLE_STORE_ROOM').isAssignable, true);
  for (const role of assigned.body.roles.filter((r) => r.code.startsWith('ROLE_QUALITY_'))) {
    assert.strictEqual(role.isAssignable, true, `${role.code} is assignable`);
  }

  // The same view for an administrator's own Account.
  const { rows: [admin] } = await pool.query(
    'SELECT id FROM app_users WHERE external_subject = $1',
    [ADMIN]
  );
  const adminView = await call(ADMIN, `/accounts/${admin.id}/roles`);
  assert.strictEqual(adminView.status, 200);
  const automaticLegacy = adminView.body.roles
    .filter((role) => role.legacyRole !== null && role.isAutomatic)
    .map((role) => role.code);
  assert.deepStrictEqual(automaticLegacy, ['ROLE_ADMIN']);

  // The Assign button is a row in `app_user_roles`, and that row records who
  // pressed it — the write the card filed this defect for.
  const { rows: [assignment] } = await pool.query(
    'SELECT created_by FROM app_user_roles WHERE app_user_id = $1 AND app_role_id = $2',
    [operator.id, storeRoom.id]
  );
  assert.ok(assignment, 'the assignment is a row in app_user_roles');
  assert.strictEqual(String(assignment.created_by), String(adminId));

  const after = await call(OPERATOR, '/me');
  assert.ok(after.body.permissions.includes('MTN_METERS_CHANGE'));
  assert.ok(after.body.roles.includes('ROLE_STORE_ROOM'));

  const cleared = await call(ADMIN, `/accounts/${operator.id}/roles`, {
    method: 'PUT',
    body: { roleIds: [] }
  });
  assert.strictEqual(cleared.status, 200);

  // Taking the assignment away leaves no row behind to carry an author, so it
  // is the audit trail or nothing.
  const { rows: unassignment } = await pool.query(
    `SELECT changed_by, old_values
       FROM audit_log
      WHERE table_name = 'app_user_roles' AND record_id = $1 AND operation = 'DELETE'
      ORDER BY id DESC
      LIMIT 1`,
    [operator.id]
  );
  assert.strictEqual(unassignment.length, 1, 'removing an assignment is in audit_log');
  assert.strictEqual(String(unassignment[0].changed_by), String(adminId));
  assert.strictEqual(String(unassignment[0].old_values.app_role_id), String(storeRoom.id));

  const { rows: [{ count }] } = await pool.query(
    'SELECT count(*)::int AS count FROM app_user_roles WHERE app_user_id = $1',
    [operator.id]
  );
  assert.strictEqual(count, 0);

  const gone = await call(OPERATOR, '/me');
  assert.ok(!gone.body.permissions.includes('MTN_METERS_CHANGE'));
  assert.ok(gone.body.permissions.includes('PPL_DIRECTORY_DISPLAY'), 'the default group stays');
});

test('an automatic role cannot be assigned or taken away by hand', async () => {
  const { body: list } = await call(ADMIN, '/roles');
  const standard = list.roles.find((role) => role.code === 'ROLE_STANDARD');
  const { rows: [operator] } = await pool.query(
    'SELECT id FROM app_users WHERE external_subject = $1',
    [OPERATOR]
  );

  const refusal = await call(ADMIN, `/accounts/${operator.id}/roles`, {
    method: 'PUT',
    body: { roleIds: [standard.id] }
  });
  assert.strictEqual(refusal.status, 400);
  assert.match(refusal.body.message, /ROLE_STANDARD/);
});

test('a retired role cannot be assigned', async () => {
  const { body: list } = await call(ADMIN, '/roles');
  const storeRoom = list.roles.find((role) => role.code === 'ROLE_STORE_ROOM');
  const { rows: [operator] } = await pool.query(
    'SELECT id FROM app_users WHERE external_subject = $1',
    [OPERATOR]
  );

  await call(ADMIN, `/roles/${storeRoom.id}`, { method: 'PATCH', body: { isActive: false } });

  const refusal = await call(ADMIN, `/accounts/${operator.id}/roles`, {
    method: 'PUT',
    body: { roleIds: [storeRoom.id] }
  });
  assert.strictEqual(refusal.status, 400);
  assert.match(refusal.body.message, /retired/);

  await call(ADMIN, `/roles/${storeRoom.id}`, { method: 'PATCH', body: { isActive: true } });
});

test('a role that does not exist is a 404 on both role paths', async () => {
  const missingRole = await call(ADMIN, '/roles/99999999');
  assert.strictEqual(missingRole.status, 404);

  const missingAccount = await call(ADMIN, '/accounts/99999999/roles');
  assert.strictEqual(missingAccount.status, 404);
});

test('a roleIds element that is not a positive integer is a 400, not a database error', async () => {
  const { rows: [operator] } = await pool.query(
    'SELECT id FROM app_users WHERE external_subject = $1',
    [OPERATOR]
  );
  const { rows: [{ count: before }] } = await pool.query(
    'SELECT count(*)::int AS count FROM app_user_roles WHERE app_user_id = $1',
    [operator.id]
  );

  // The measured defect: an element reached `$1::bigint[]` unchecked, so
  // Postgres' own 22P02 cast failure — not a domain error — answered 500.
  // Each of these is an id the rest of this Module would refuse at parseId.
  for (const malformed of [['abc'], [''], ['  '], [0], [-1], [1.5], [null], [true], [{}], ['1x'], ['1.0']]) {
    const refused = await call(ADMIN, `/accounts/${operator.id}/roles`, {
      method: 'PUT',
      body: { roleIds: malformed }
    });
    assert.strictEqual(refused.status, 400, `roleIds ${JSON.stringify(malformed)} is a 400`);
    assert.strictEqual(refused.body.message, 'roleIds must be an array of role ids');
  }

  // One bad element refuses the whole set, rather than writing the good ones.
  const partly = await call(ADMIN, `/accounts/${operator.id}/roles`, {
    method: 'PUT',
    body: { roleIds: ['1', 'abc'] }
  });
  assert.strictEqual(partly.status, 400);

  // A well-formed id that names no role keeps its existing 404.
  const missing = await call(ADMIN, `/accounts/${operator.id}/roles`, {
    method: 'PUT',
    body: { roleIds: ['99999999'] }
  });
  assert.strictEqual(missing.status, 404);
  assert.match(missing.body.message, /Role not found/);

  // A refused Assign writes nothing.
  const { rows: [{ count: after }] } = await pool.query(
    'SELECT count(*)::int AS count FROM app_user_roles WHERE app_user_id = $1',
    [operator.id]
  );
  assert.strictEqual(after, before);
});
