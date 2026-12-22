/*
 * `bi.v_employee`: the one view Power BI reads about people.
 *
 * Asserted with direct SQL, like schema.test.js and views.test.js, and for a
 * stronger reason than they have: a `bi` view has no HTTP endpoint at all. Power
 * BI connects to Postgres and reads it, so the view's rows are the door a real
 * client uses.
 *
 * Every test builds its own small plant inside a transaction that is rolled
 * back, so nothing is left behind and no shared row is touched.
 *
 * Needs a database with migrations applied. Set DATABASE_URL before running.
 */

const test = require('node:test');
const assert = require('node:assert');
const { ownerPool } = require('../helpers/owner');

// `bi` is read by Power BI, not the API, so platform_api has no USAGE on it
// (ADR-0072): the view is read as the schema owner, as CI does.
const pool = ownerPool();

test.after(async () => {
  await pool.end();
});

async function withRollback(fn) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    await fn(client);
  } finally {
    await client.query('ROLLBACK');
    client.release();
  }
}

async function plant(client) {
  const { rows: [site] } = await client.query(
    `INSERT INTO sites (code, name) VALUES ('BIV', 'Bi view site') RETURNING id`
  );
  const unit = async (code, name, type, parent) => {
    const { rows: [row] } = await client.query(
      `INSERT INTO org_units (site_id, parent_id, code, name, unit_type)
       VALUES ($1, $2, $3, $4, $5) RETURNING id`,
      [site.id, parent, code, name, type]
    );
    return row.id;
  };
  const dept = await unit('D1', 'Weaving dept', 'department', null);
  const section = await unit('S1', 'Raschel section', 'section', dept);
  const area = await unit('A1', 'Warping area', 'area', section);
  const bareDept = await unit('D2', 'Stores dept', 'department', null);
  return { dept, section, area, bareDept };
}

async function employee(client, no, extra = {}) {
  const { rows: [row] } = await client.query(
    `INSERT INTO employees (employee_no, first_name, last_name, default_org_unit_id,
                            is_active, hired_on, terminated_on)
     VALUES ($1, $2, 'Tester', $3, $4, $5, $6) RETURNING id`,
    [
      no,
      extra.first || 'Ada',
      extra.defaultOrgUnit || null,
      extra.isActive === undefined ? true : extra.isActive,
      extra.hiredOn || null,
      extra.terminatedOn || null,
    ]
  );
  return row.id;
}

async function assign(client, employeeId, orgUnitId, from, to, jobRoleId = null) {
  await client.query(
    `INSERT INTO employee_assignments (employee_id, org_unit_id, job_role_id, effective_from, effective_to)
     VALUES ($1, $2, $3, $4, $5)`,
    [employeeId, orgUnitId, jobRoleId, from, to]
  );
}

async function row(client, no) {
  const { rows } = await client.query('SELECT * FROM bi.v_employee WHERE employee_no = $1', [no]);
  assert.strictEqual(rows.length, 1, `expected exactly one row for ${no}`);
  return rows[0];
}

test('bi.v_employee has one row per employee, a departed one included', async () => {
  await withRollback(async (client) => {
    await employee(client, 'BIV-1');
    await employee(client, 'BIV-2', {
      isActive: false,
      hiredOn: '2020-01-01',
      terminatedOn: '2024-06-30',
    });
    const { rows: [{ n }] } = await client.query('SELECT count(*)::int AS n FROM employees');
    const { rows: [{ v }] } = await client.query('SELECT count(*)::int AS v FROM bi.v_employee');
    assert.strictEqual(v, n);

    const gone = await row(client, 'BIV-2');
    assert.strictEqual(gone.is_active, false);
    assert.ok(gone.terminated_on);
    assert.ok(gone.hired_on);
    assert.strictEqual(gone.full_name, 'Ada Tester');
  });
});

test('bi.v_employee names the Section as department and the area as line', async () => {
  await withRollback(async (client) => {
    const p = await plant(client);
    const id = await employee(client, 'BIV-1');
    await assign(client, id, p.area, '2024-01-01', null);
    const r = await row(client, 'BIV-1');
    assert.strictEqual(r.department, 'Raschel section');
    assert.strictEqual(r.line, 'Warping area');
  });
});

test('bi.v_employee has a Section as department and no line for a person at a Section', async () => {
  await withRollback(async (client) => {
    const p = await plant(client);
    const id = await employee(client, 'BIV-1');
    await assign(client, id, p.section, '2024-01-01', null);
    const r = await row(client, 'BIV-1');
    assert.strictEqual(r.department, 'Raschel section');
    assert.strictEqual(r.line, null);
  });
});

test('bi.v_employee falls back to the department when no Section sits above', async () => {
  await withRollback(async (client) => {
    const p = await plant(client);
    const id = await employee(client, 'BIV-1');
    await assign(client, id, p.bareDept, '2024-01-01', null);
    const r = await row(client, 'BIV-1');
    assert.strictEqual(r.department, 'Stores dept');
    assert.strictEqual(r.line, null);
  });
});

test('bi.v_employee falls back to the default Org Unit when there is no assignment', async () => {
  await withRollback(async (client) => {
    const p = await plant(client);
    await employee(client, 'BIV-1', { defaultOrgUnit: p.area });
    const r = await row(client, 'BIV-1');
    assert.strictEqual(r.department, 'Raschel section');
    assert.strictEqual(r.line, 'Warping area');
    assert.strictEqual(r.position, null);
  });
});

test('bi.v_employee has no department or line for a person placed nowhere', async () => {
  await withRollback(async (client) => {
    await employee(client, 'BIV-1');
    const r = await row(client, 'BIV-1');
    assert.strictEqual(r.department, null);
    assert.strictEqual(r.line, null);
  });
});

test('bi.v_employee prefers the current assignment over an ended one', async () => {
  await withRollback(async (client) => {
    const p = await plant(client);
    const id = await employee(client, 'BIV-1');
    await assign(client, id, p.bareDept, '2022-01-01', '2023-01-01');
    await assign(client, id, p.area, '2023-01-01', null);
    const r = await row(client, 'BIV-1');
    assert.strictEqual(r.department, 'Raschel section');
    assert.strictEqual(r.line, 'Warping area');
  });
});

test('bi.v_employee takes the position from the assignment job role', async () => {
  await withRollback(async (client) => {
    const p = await plant(client);
    const { rows: [role] } = await client.query(
      `INSERT INTO job_roles (code, name) VALUES ('BIV-ROLE', 'Warper') RETURNING id`
    );
    const id = await employee(client, 'BIV-1');
    await assign(client, id, p.area, '2024-01-01', null, role.id);
    const r = await row(client, 'BIV-1');
    assert.strictEqual(r.position, 'Warper');
  });
});

test('bi.v_employee resolves the direct manager to an employee number', async () => {
  await withRollback(async (client) => {
    const boss = await employee(client, 'BIV-BOSS');
    const id = await employee(client, 'BIV-1');
    await client.query('UPDATE employees SET manager_employee_id = $1 WHERE id = $2', [boss, id]);
    assert.strictEqual((await row(client, 'BIV-1')).manager_employee_no, 'BIV-BOSS');
    assert.strictEqual((await row(client, 'BIV-BOSS')).manager_employee_no, null);
  });
});

test('an employee cannot be their own manager', async () => {
  await withRollback(async (client) => {
    const id = await employee(client, 'BIV-1');
    await client.query('SAVEPOINT s');
    await assert.rejects(
      () => client.query('UPDATE employees SET manager_employee_id = id WHERE id = $1', [id]),
      (error) => error.code === '23514' && error.constraint === 'employees_manager_not_self_check'
    );
    await client.query('ROLLBACK TO SAVEPOINT s');
  });
});

test('bi.v_employee exposes exactly the nine columns, in order', async () => {
  const { rows } = await pool.query(
    `SELECT column_name FROM information_schema.columns
     WHERE table_schema = 'bi' AND table_name = 'v_employee'
     ORDER BY ordinal_position`
  );
  assert.deepStrictEqual(
    rows.map((r) => r.column_name),
    [
      'employee_no',
      'full_name',
      'department',
      'line',
      'position',
      'manager_employee_no',
      'is_active',
      'hired_on',
      'terminated_on',
    ]
  );
});

test('bi.v_employee is readable by a role that holds no ltree privileges, as powerbi_ro is', async () => {
  // Production revokes EXECUTE on the ltree functions from PUBLIC, and Postgres
  // checks a function's privilege against the reading role, not the view's owner.
  // The revocation is reproduced inside the rolled-back transaction, so no other
  // connection ever sees it.
  await withRollback(async (client) => {
    const role = `biv_reader_${process.pid}_${Date.now()}`;
    const p = await plant(client);
    const id = await employee(client, 'BIV-1');
    await assign(client, id, p.area, '2024-01-01', null);

    await client.query(`CREATE ROLE ${role} NOLOGIN`);
    await client.query(`GRANT USAGE ON SCHEMA bi TO ${role}`);
    await client.query(`GRANT SELECT ON bi.v_employee TO ${role}`);
    await client.query(
      `REVOKE EXECUTE ON FUNCTION public.nlevel(ltree), public.ltree_isparent(ltree, ltree) FROM PUBLIC`
    );
    await client.query(`SET LOCAL ROLE ${role}`);

    const { rows: [{ n }] } = await client.query('SELECT count(*)::int AS n FROM bi.v_employee');
    assert.ok(n >= 1);
    const r = await row(client, 'BIV-1');
    assert.strictEqual(r.department, 'Raschel section');
    assert.strictEqual(r.line, 'Warping area');
  });
});

test('bi.v_employee depends on no function or operator of the ltree extension', async () => {
  const { rows } = await pool.query(
    `SELECT DISTINCT d.refclassid::regclass::text AS kind, d.refobjid
     FROM pg_rewrite rw
     JOIN pg_depend d ON d.classid = 'pg_rewrite'::regclass AND d.objid = rw.oid
     JOIN pg_depend ext ON ext.classid = d.refclassid AND ext.objid = d.refobjid
                       AND ext.deptype = 'e'
     JOIN pg_extension x ON x.oid = ext.refobjid AND x.extname = 'ltree'
     WHERE rw.ev_class = 'bi.v_employee'::regclass
       AND d.refclassid IN ('pg_proc'::regclass, 'pg_operator'::regclass)`
  );
  assert.deepStrictEqual(rows, []);
});
