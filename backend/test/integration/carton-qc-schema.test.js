/*
 * The carton QC schema (issue #670, slice 1 of #669): the two tables and the
 * rules their CHECKs and indexes carry, proved with real inserts against a real
 * database. No route reads these tables yet.
 *
 * Needs a database with every migration applied. Set DATABASE_URL first — see
 * the README's Tests section. Every row this file inserts is deleted again in
 * `test.after()`, in foreign-key order.
 */

const test = require('node:test');
const assert = require('node:assert');

const TIMEZONE = 'Asia/Ho_Chi_Minh';

let pool;
let closePool;
let site;
let orgUnit;
let shiftDefinition;
let shiftInstance;
let account;
let counter = 0;

const cartonIds = [];

function next() {
  counter += 1;
  return `${process.pid}${counter}`;
}

async function insertCarton() {
  const { rows: [carton] } = await pool.query(
    `INSERT INTO production_output_cartons
       (site_id, org_unit_id, shift_instance_id, product_code, batch, declared_quantity,
        expected_bags, label_id, label_raw)
     VALUES ($1, $2, $3, 'QCP', 'QCB', 100, 1, $4, $4) RETURNING id`,
    [site.id, orgUnit.id, shiftInstance.id, `qc-carton-${next()}`]
  );
  cartonIds.push(carton.id);
  return carton.id;
}

async function insertBag(cartonId) {
  const { rows: [bag] } = await pool.query(
    `INSERT INTO production_output_bags
       (carton_id, shift_instance_id, product_code, batch, quantity, label_id, label_raw)
     VALUES ($1, $2, 'QCP', 'QCB', 100, $3, $3) RETURNING id`,
    [cartonId, shiftInstance.id, `qc-bag-${next()}`]
  );
  return bag.id;
}

async function insertCheck(cartonId, overrides = {}) {
  const row = { result: 'pass', note: null, ...overrides };
  const columns = ['carton_id', 'checked_by_account_id', 'result', 'note'];
  const values = [cartonId, account.id, row.result, row.note];
  for (const key of ['status', 'cancelled_at', 'cancelled_by_account_id', 'cancel_reason']) {
    if (key in row) {
      columns.push(key);
      values.push(row[key]);
    }
  }
  const marks = values.map((_, index) => `$${index + 1}`).join(', ');
  return pool.query(
    `INSERT INTO production_carton_qc_checks (${columns.join(', ')}) VALUES (${marks}) RETURNING id`,
    values
  );
}

async function insertMeasurement(cartonId, bagId, overrides = {}) {
  const row = {
    overlap_mm: [10.5, 11],
    length_mm: [100, 101, 102, 103, 104, 105, 106, 107],
    result: 'pass',
    note: null,
    ...overrides
  };
  const columns = ['bag_id', 'carton_id', 'measured_by_account_id', 'overlap_mm', 'length_mm', 'result', 'note'];
  const values = [bagId, cartonId, account.id, row.overlap_mm, row.length_mm, row.result, row.note];
  for (const key of ['status', 'cancelled_at', 'cancelled_by_account_id', 'cancel_reason']) {
    if (key in row) {
      columns.push(key);
      values.push(row[key]);
    }
  }
  const marks = values.map((_, index) => `$${index + 1}`).join(', ');
  return pool.query(
    `INSERT INTO production_bag_measurements (${columns.join(', ')}) VALUES (${marks}) RETURNING id`,
    values
  );
}

async function refused(promise, constraint, code = '23514') {
  await assert.rejects(promise, (error) => {
    assert.strictEqual(error.code, code, error.message);
    if (constraint) {
      assert.strictEqual(error.constraint, constraint);
    }
    return true;
  });
}

test.before(async () => {
  ({ closePool } = require('../../src/platform/db'));
  pool = require('../../src/platform/db').getPool();

  ({ rows: [site] } = await pool.query(
    `INSERT INTO sites (code, name, timezone) VALUES ($1, 'QC Schema Site', $2) RETURNING id`,
    [`QCS${process.pid}`, TIMEZONE]
  ));
  ({ rows: [orgUnit] } = await pool.query(
    `INSERT INTO org_units (site_id, parent_id, code, name, unit_type)
     VALUES ($1, NULL, $2, 'QC Schema Section', 'section') RETURNING id`,
    [site.id, `QCOU${process.pid}`]
  ));
  ({ rows: [shiftDefinition] } = await pool.query(
    `INSERT INTO shift_definitions (site_id, code, name, start_time, duration_minutes, break_minutes)
     VALUES ($1, $2, 'Day shift', '06:00', 480, 30) RETURNING id`,
    [site.id, `QCSD${process.pid}`]
  ));
  ({ rows: [shiftInstance] } = await pool.query(
    `INSERT INTO shift_instances
       (site_id, org_unit_id, shift_definition_id, production_date, starts_at, ends_at,
        planned_production_minutes)
     VALUES ($1, $2, $3, '2026-06-08', '2026-06-07T23:00:00Z', '2026-06-08T07:00:00Z', 450)
     RETURNING id`,
    [site.id, orgUnit.id, shiftDefinition.id]
  ));
  ({ rows: [account] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status)
     VALUES ($1, 'QC Schema Account', 'operator', $2, TRUE, 'approved') RETURNING id`,
    [`qcschema${process.pid}@example.com`, `qcschema${process.pid}`]
  ));
});

test.after(async () => {
  await pool.query('DELETE FROM production_bag_measurements WHERE carton_id = ANY($1)', [cartonIds]);
  await pool.query('DELETE FROM production_carton_qc_checks WHERE carton_id = ANY($1)', [cartonIds]);
  await pool.query('DELETE FROM production_output_bags WHERE carton_id = ANY($1)', [cartonIds]);
  await pool.query('DELETE FROM production_output_cartons WHERE id = ANY($1)', [cartonIds]);
  await pool.query('DELETE FROM shift_instances WHERE id = $1', [shiftInstance.id]);
  await pool.query('DELETE FROM shift_definitions WHERE id = $1', [shiftDefinition.id]);
  await pool.query('DELETE FROM app_users WHERE id = $1', [account.id]);
  await pool.query('DELETE FROM org_units WHERE id = $1', [orgUnit.id]);
  await pool.query('DELETE FROM sites WHERE id = $1', [site.id]);
  await closePool();
});

// ---------------------------------------------------------------------------
// The measurement arrays.
// ---------------------------------------------------------------------------

test('a measurement with 2 overlap and 8 length values is accepted', async () => {
  const cartonId = await insertCarton();
  const bagId = await insertBag(cartonId);
  const { rows } = await insertMeasurement(cartonId, bagId);
  assert.strictEqual(rows.length, 1);
  const { rows: [stored] } = await pool.query(
    'SELECT status, measured_at FROM production_bag_measurements WHERE id = $1',
    [rows[0].id]
  );
  assert.strictEqual(stored.status, 'live');
  assert.ok(stored.measured_at instanceof Date);
});

test('an overlap array whose length is not 2 is refused', async () => {
  const cartonId = await insertCarton();
  const bagId = await insertBag(cartonId);
  await refused(insertMeasurement(cartonId, bagId, { overlap_mm: [10] }));
  await refused(insertMeasurement(cartonId, bagId, { overlap_mm: [10, 11, 12] }));
  await refused(insertMeasurement(cartonId, bagId, { overlap_mm: [] }));
  await refused(insertMeasurement(cartonId, bagId, { overlap_mm: '{{1,2},{3,4}}' }));
});

test('a length array whose length is not 8 is refused', async () => {
  const cartonId = await insertCarton();
  const bagId = await insertBag(cartonId);
  await refused(insertMeasurement(cartonId, bagId, { length_mm: [1, 2, 3, 4, 5, 6, 7] }));
  await refused(insertMeasurement(cartonId, bagId, { length_mm: [1, 2, 3, 4, 5, 6, 7, 8, 9] }));
  await refused(insertMeasurement(cartonId, bagId, { length_mm: [] }));
  await refused(insertMeasurement(cartonId, bagId, { length_mm: '{{1,2,3,4},{5,6,7,8}}' }));
});

test('a value of zero or less, or a NULL element, is refused in either array', async () => {
  const cartonId = await insertCarton();
  const bagId = await insertBag(cartonId);
  await refused(insertMeasurement(cartonId, bagId, { overlap_mm: [0, 11] }));
  await refused(insertMeasurement(cartonId, bagId, { overlap_mm: [10, -1] }));
  await refused(insertMeasurement(cartonId, bagId, { overlap_mm: [10, null] }));
  await refused(insertMeasurement(cartonId, bagId, { length_mm: [0, 2, 3, 4, 5, 6, 7, 8] }));
  await refused(insertMeasurement(cartonId, bagId, { length_mm: [1, 2, 3, 4, 5, 6, 7, -8] }));
  await refused(insertMeasurement(cartonId, bagId, { length_mm: [1, 2, null, 4, 5, 6, 7, 8] }));
});

test('a measurement can be repeated for the same bag and carton', async () => {
  const cartonId = await insertCarton();
  const bagId = await insertBag(cartonId);
  await insertMeasurement(cartonId, bagId);
  await insertMeasurement(cartonId, bagId);
});

// ---------------------------------------------------------------------------
// A fail needs a note.
// ---------------------------------------------------------------------------

test('a failed check needs a non-blank note; a pass needs none', async () => {
  const cartonId = await insertCarton();
  await refused(insertCheck(cartonId, { result: 'fail', note: null }));
  await refused(insertCheck(cartonId, { result: 'fail', note: '   ' }));
  await refused(insertCheck(cartonId, { result: 'maybe' }));
  await insertCheck(cartonId, { result: 'pass', note: null });
  const other = await insertCarton();
  await insertCheck(other, { result: 'fail', note: 'torn bag' });
});

test('a failed measurement needs a non-blank note; a pass needs none', async () => {
  const cartonId = await insertCarton();
  const bagId = await insertBag(cartonId);
  await refused(insertMeasurement(cartonId, bagId, { result: 'fail', note: null }));
  await refused(insertMeasurement(cartonId, bagId, { result: 'fail', note: '  ' }));
  await refused(insertMeasurement(cartonId, bagId, { result: 'maybe' }));
  await insertMeasurement(cartonId, bagId, { result: 'pass', note: null });
  await insertMeasurement(cartonId, bagId, { result: 'fail', note: 'overlap too short' });
});

// ---------------------------------------------------------------------------
// Cancellation consistency, on both tables.
// ---------------------------------------------------------------------------

const TABLES = [
  {
    name: 'production_carton_qc_checks',
    insert: (cartonId, _bagId, overrides) => insertCheck(cartonId, overrides)
  },
  {
    name: 'production_bag_measurements',
    insert: (cartonId, bagId, overrides) => insertMeasurement(cartonId, bagId, overrides)
  }
];

for (const table of TABLES) {
  test(`${table.name}: status and the cancellation facts must agree`, async () => {
    const cartonId = await insertCarton();
    const bagId = await insertBag(cartonId);
    const now = new Date();

    // cancelled without cancelled_at
    await refused(table.insert(cartonId, bagId, { status: 'cancelled' }));
    // cancelled_at while still live
    await refused(
      table.insert(cartonId, bagId, {
        status: 'live',
        cancelled_at: now,
        cancelled_by_account_id: account.id,
        cancel_reason: 'wrong carton'
      })
    );
    // a reason that is too short
    await refused(
      table.insert(cartonId, bagId, {
        status: 'cancelled',
        cancelled_at: now,
        cancelled_by_account_id: account.id,
        cancel_reason: 'ab'
      })
    );
    // a blank reason
    await refused(
      table.insert(cartonId, bagId, {
        status: 'cancelled',
        cancelled_at: now,
        cancelled_by_account_id: account.id,
        cancel_reason: '    '
      })
    );
    // a reason that is too long
    await refused(
      table.insert(cartonId, bagId, {
        status: 'cancelled',
        cancelled_at: now,
        cancelled_by_account_id: account.id,
        cancel_reason: 'x'.repeat(201)
      })
    );
    // a cancellation missing who did it
    await refused(
      table.insert(cartonId, bagId, {
        status: 'cancelled',
        cancelled_at: now,
        cancel_reason: 'wrong carton'
      })
    );
    // the whole, consistent cancellation is accepted
    await table.insert(cartonId, bagId, {
      status: 'cancelled',
      cancelled_at: now,
      cancelled_by_account_id: account.id,
      cancel_reason: 'wrong carton'
    });
  });
}

// ---------------------------------------------------------------------------
// At most one live confirmation per carton.
// ---------------------------------------------------------------------------

test('a second live check for the same carton is refused until the first is cancelled', async () => {
  const cartonId = await insertCarton();
  const { rows: [first] } = await insertCheck(cartonId);
  await refused(insertCheck(cartonId, { result: 'fail', note: 'recount' }), null, '23505');

  await pool.query(
    `UPDATE production_carton_qc_checks
        SET status = 'cancelled', cancelled_at = now(), cancelled_by_account_id = $2,
            cancel_reason = 'entered by mistake'
      WHERE id = $1`,
    [first.id, account.id]
  );
  await insertCheck(cartonId, { result: 'fail', note: 'recount' });
  const { rows } = await pool.query(
    'SELECT status FROM production_carton_qc_checks WHERE carton_id = $1 ORDER BY id',
    [cartonId]
  );
  assert.deepStrictEqual(rows.map((row) => row.status), ['cancelled', 'live']);
});
