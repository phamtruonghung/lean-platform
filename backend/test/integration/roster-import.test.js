/*
 * The roster importer against a real database: the migration's reference-data
 * statements are idempotent, and `run()` creates Employees through the app's
 * services, skips what already exists, and never touches an existing
 * assignment. Rows and names are synthetic.
 *
 * Shared tables are never truncated. The RLVN Site is created only if absent,
 * and everything this file created is deleted in test.after(). Needs
 * DATABASE_URL (see the README's Tests section).
 */

const test = require('node:test');
const assert = require('node:assert');

let pool;
let closePool;
let run;
let reference;

let createdSite = false;
let rlvnId;
const runTag = `T-ROSTER-${process.pid}`;
const employeeNos = [];

const preexistingOrgUnitIds = [];
const preexistingJobRoleIds = [];

const HEADER = 'employee_no,first_name,last_name,display,position,job_role,org_unit,employment_type,hired_on,effective_from';
function csv(rows) {
  return `﻿${[HEADER, ...rows.map((r) => r.join(','))].join('\r\n')}\r\n`;
}

async function counts() {
  const { rows: [r] } = await pool.query(
    `SELECT (SELECT count(*) FROM org_units WHERE site_id = $1)::int AS units,
            (SELECT count(*) FROM job_roles)::int AS roles`,
    [rlvnId]
  );
  return r;
}

test.before(async () => {
  ({ closePool } = require('../../src/platform/db'));
  pool = require('../../src/platform/db').getPool();
  ({ run } = require('../../scripts/import-roster'));
  reference = require('../../migrations/1804800000000_roster-departments-and-job-roles');

  const { rows: [site] } = await pool.query(`SELECT id FROM sites WHERE code = 'RLVN'`);
  if (site) {
    rlvnId = site.id;
  } else {
    const { rows: [row] } = await pool.query(
      `INSERT INTO sites (code, name, timezone) VALUES ('RLVN', 'Relats Vietnam', 'Asia/Ho_Chi_Minh') RETURNING id`
    );
    rlvnId = row.id;
    createdSite = true;
  }

  // Remember what already existed so cleanup removes only what this file made.
  const { rows: units } = await pool.query('SELECT id FROM org_units WHERE site_id = $1', [rlvnId]);
  preexistingOrgUnitIds.push(...units.map((u) => String(u.id)));
  const { rows: roles } = await pool.query('SELECT id FROM job_roles');
  preexistingJobRoleIds.push(...roles.map((r) => String(r.id)));
});

test.after(async () => {
  if (employeeNos.length > 0) {
    const { rows } = await pool.query('SELECT id FROM employees WHERE employee_no = ANY($1)', [employeeNos]);
    const ids = rows.map((r) => r.id);
    await pool.query('DELETE FROM employee_assignments WHERE employee_id = ANY($1)', [ids]);
    await pool.query('DELETE FROM employees WHERE id = ANY($1)', [ids]);
  }
  const preUnits = new Set(preexistingOrgUnitIds);
  const { rows: nowUnits } = await pool.query('SELECT id FROM org_units WHERE site_id = $1', [rlvnId]);
  const newUnits = nowUnits.map((u) => u.id).filter((id) => !preUnits.has(String(id)));
  if (newUnits.length > 0) await pool.query('DELETE FROM org_units WHERE id = ANY($1)', [newUnits]);

  const preRoles = new Set(preexistingJobRoleIds);
  const { rows: nowRoles } = await pool.query('SELECT id FROM job_roles');
  const newRoles = nowRoles.map((r) => r.id).filter((id) => !preRoles.has(String(id)));
  if (newRoles.length > 0) await pool.query('DELETE FROM job_roles WHERE id = ANY($1)', [newRoles]);

  if (createdSite) await pool.query('DELETE FROM sites WHERE id = $1', [rlvnId]);
  await closePool();
});

async function applyReferenceData() {
  for (const { text, values } of reference.referenceDataStatements()) {
    await pool.query(text, values);
  }
}

test('the reference-data statements are idempotent', async () => {
  await applyReferenceData();
  const first = await counts();
  await applyReferenceData();
  assert.deepStrictEqual(await counts(), first);

  const { rows } = await pool.query(
    `SELECT code, name, unit_type, parent_id, sort_order, is_active, created_by, path::text AS path, id
       FROM org_units WHERE site_id = $1 AND code = ANY($2)`,
    [rlvnId, reference.DEPARTMENTS.map((d) => d.code)]
  );
  assert.strictEqual(rows.length, reference.DEPARTMENTS.length);
  for (const row of rows) {
    assert.strictEqual(row.unit_type, 'department');
    assert.strictEqual(row.parent_id, null);
    assert.strictEqual(row.created_by, null);
    assert.strictEqual(row.path, `n${row.id}`);
  }
  const { rows: [{ n }] } = await pool.query(
    'SELECT count(*)::int AS n FROM job_roles WHERE code = ANY($1)', [reference.JOB_ROLES.map((r) => r.code)]
  );
  assert.strictEqual(n, reference.JOB_ROLES.length);
});

test('a department already present under another code is not duplicated', async () => {
  const { rows: [{ n: before }] } = await pool.query(
    `SELECT count(*)::int AS n FROM org_units WHERE site_id = $1 AND name = 'Warehouse' AND unit_type = 'department'`, [rlvnId]
  );
  await applyReferenceData();
  const { rows: [{ n: after }] } = await pool.query(
    `SELECT count(*)::int AS n FROM org_units WHERE site_id = $1 AND name = 'Warehouse' AND unit_type = 'department'`, [rlvnId]
  );
  assert.strictEqual(after, before);
});

test('run() creates Employees and an open assignment each, then skips on a rerun', async () => {
  // Production and Quality are not in the migration; make them if absent.
  for (const [code, name] of [['PROD', 'Production'], ['QUAL', 'Quality']]) {
    await pool.query(
      `INSERT INTO org_units (site_id, code, name, unit_type)
       SELECT $1, $2::text, $3::text, 'department'
        WHERE NOT EXISTS (SELECT 1 FROM org_units WHERE site_id = $1 AND (code = $2::text OR (name = $3::text AND unit_type = 'department')))`,
      [rlvnId, code, name]
    );
  }
  await pool.query(
    `INSERT INTO job_roles (code, name) VALUES ('operator', 'Production Operator'), ('quality-inspector', 'Quality Inspector')
     ON CONFLICT (code) DO NOTHING`
  );

  const no = (n) => `${runTag}-${n}`;
  employeeNos.push(no(1), no(2), no(3), no(4));
  const rows = [
    [no(1), 'Nguyễn Văn', 'Ánh', 'Nguyễn Văn Ánh', 'Production Operator', 'operator', 'Production', 'permanent', '', '2026-12-01'],
    [no(2), 'Trần', 'Hạnh', 'Trần Hạnh', 'Maintenance Team leader', 'maintenance-team-leader', 'Maintenance', 'permanent', '2025-03-04', '2026-12-01'],
    [no(3), 'Lê Thị Thu', 'Hà', 'Lê Thị Thu Hà', 'Cleaning Operator', 'cleaning-operator', 'Cleaning', 'temporary', '', '2026-12-01'],
    [no(4), 'Phạm', 'Bình', 'Phạm Bình', 'Quality Inspector', 'wrong-role', 'Quality', 'permanent', '', '2026-12-01']
  ];

  const dry = await run({ csvText: csv(rows), apply: false });
  assert.strictEqual(dry.summary['would-create'], 3);
  assert.strictEqual(dry.summary.refused, 1);
  assert.strictEqual(dry.exitCode, 1);
  const { rows: [{ n: afterDry }] } = await pool.query('SELECT count(*)::int AS n FROM employees WHERE employee_no = ANY($1)', [employeeNos]);
  assert.strictEqual(afterDry, 0);

  const first = await run({ csvText: csv(rows), apply: true });
  assert.deepStrictEqual(first.summary, { created: 3, assigned: 0, skipped: 0, refused: 1, failed: 0 });
  assert.strictEqual(first.results[3].status, 'refused');

  const { rows: found } = await pool.query(
    `SELECT e.employee_no, e.display_name, e.hired_on::text AS hired_on, e.employment_type, o.name AS unit, j.code AS role,
            (SELECT count(*) FROM employee_assignments a WHERE a.employee_id = e.id)::int AS total,
            (SELECT count(*) FROM employee_assignments a WHERE a.employee_id = e.id AND a.effective_to IS NULL)::int AS open
       FROM employees e
       JOIN employee_assignments a ON a.employee_id = e.id
       JOIN org_units o ON o.id = a.org_unit_id
       JOIN job_roles j ON j.id = a.job_role_id
      WHERE e.employee_no = ANY($1) ORDER BY e.employee_no`,
    [employeeNos]
  );
  assert.strictEqual(found.length, 3);
  assert.deepStrictEqual(found.map((f) => f.display_name), ['Nguyễn Văn Ánh', 'Trần Hạnh', 'Lê Thị Thu Hà']);
  assert.deepStrictEqual(found.map((f) => [f.unit, f.role]), [
    ['Production', 'operator'], ['Maintenance', 'maintenance-team-leader'], ['Cleaning', 'cleaning-operator']
  ]);
  assert.deepStrictEqual(found.map((f) => [f.total, f.open]), [[1, 1], [1, 1], [1, 1]]);
  assert.strictEqual(found[1].hired_on, '2025-03-04');
  assert.strictEqual(found[2].employment_type, 'temporary');

  const second = await run({ csvText: csv(rows), apply: true });
  assert.deepStrictEqual(second.summary, { created: 0, assigned: 0, skipped: 3, refused: 1, failed: 0 });
});

test('a pre-existing employee_no is skipped and its assignment is left alone; one with none is completed', async () => {
  const pre = `${runTag}-PRE`;
  const bare = `${runTag}-BARE`;
  employeeNos.push(pre, bare);
  await pool.query(
    `INSERT INTO employees (employee_no, first_name, last_name) VALUES ($1, 'Đặng', 'Sơn'), ($2, 'Vũ', 'Lan')`, [pre, bare]
  );
  const { rows: [{ id: preId }] } = await pool.query('SELECT id FROM employees WHERE employee_no = $1', [pre]);
  const { rows: [{ id: unitId }] } = await pool.query(
    `SELECT id FROM org_units WHERE site_id = $1 AND unit_type = 'department' AND name = 'Production'`, [rlvnId]
  );
  await pool.query(
    `INSERT INTO employee_assignments (employee_id, org_unit_id, effective_from) VALUES ($1, $2, '2020-01-01')`, [preId, unitId]
  );

  const rows = [
    [pre, 'Đặng', 'Sơn', 'Đặng Sơn', 'Cleaning Operator', 'cleaning-operator', 'Cleaning', 'permanent', '', '2026-12-01'],
    [bare, 'Vũ', 'Lan', 'Vũ Lan', 'Warehouse Operator', 'warehouse-operator', 'Warehouse', 'permanent', '', '2026-12-01']
  ];
  const result = await run({ csvText: csv(rows), apply: true });
  assert.deepStrictEqual(result.summary, { created: 0, assigned: 1, skipped: 1, refused: 0, failed: 0 });
  assert.strictEqual(result.exitCode, 0);

  const { rows: preAssignments } = await pool.query(
    'SELECT org_unit_id, job_role_id, effective_from::text AS f, effective_to FROM employee_assignments WHERE employee_id = $1', [preId]
  );
  assert.strictEqual(preAssignments.length, 1);
  assert.strictEqual(preAssignments[0].org_unit_id, unitId);
  assert.strictEqual(preAssignments[0].job_role_id, null);
  assert.strictEqual(preAssignments[0].f, '2020-01-01');
  assert.strictEqual(preAssignments[0].effective_to, null);

  const { rows: [{ n }] } = await pool.query(
    `SELECT count(*)::int AS n FROM employee_assignments a JOIN employees e ON e.id = a.employee_id WHERE e.employee_no = $1`, [bare]
  );
  assert.strictEqual(n, 1);
});
