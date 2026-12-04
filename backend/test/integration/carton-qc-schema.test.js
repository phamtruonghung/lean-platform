/*
 * The carton QC check schema (migration 1805600000000), asserted directly
 * against Postgres: the sample counts, the fail-needs-a-note rule, the one live
 * confirmation per carton, and the cancel invariants.
 *
 * Like schema.test.js this goes below the HTTP seam, as a named exception: the
 * routes over these tables arrive in a later slice, and what is proved here is
 * the database's own refusal, which no route can be trusted to stand in for.
 *
 * A carton, a bag and an Account are committed once in `test.before()` and
 * deleted again in `test.after()`, in foreign-key order. Every check or
 * measurement a test inserts goes inside a transaction rolled back at the end,
 * and an expected refusal runs inside a SAVEPOINT so it does not poison the
 * rest of the transaction.
 *
 * Needs a database with every migration applied. Set DATABASE_URL first.
 */

const test = require('node:test');
const assert = require('node:assert');
const { getPool, closePool } = require('../../src/platform/db');

const pool = getPool();

const CHECK_VIOLATION = '23514';
const UNIQUE_VIOLATION = '23505';

let siteId;
let orgUnitId;
let shiftDefinitionId;
let shiftInstanceId;
let accountId;
let cartonId;
let bagId;

test.before(async () => {
  const tag = `CQC${process.pid}`;
  ({ rows: [{ id: siteId }] } = await pool.query(
    `INSERT INTO sites (code, name, timezone) VALUES ($1, 'Carton QC Schema Site', 'Asia/Ho_Chi_Minh') RETURNING id`,
    [tag]
  ));
  ({ rows: [{ id: orgUnitId }] } = await pool.query(
    `INSERT INTO org_units (site_id, code, name, unit_type)
     VALUES ($1, $2, 'Carton QC Section', 'section') RETURNING id`,
    [siteId, `${tag}OU`]
  ));
  ({ rows: [{ id: shiftDefinitionId }] } = await pool.query(
    `INSERT INTO shift_definitions (site_id, code, name, start_time, duration_minutes, break_minutes)
     VALUES ($1, $2, 'Day shift', '06:00', 480, 30) RETURNING id`,
    [siteId, `${tag}SD`]
  ));
  ({ rows: [{ id: shiftInstanceId }] } = await pool.query(
    `INSERT INTO shift_instances
       (site_id, org_unit_id, shift_definition_id, production_date, starts_at, ends_at,
        planned_production_minutes)
     VALUES ($1, $2, $3, '2026-06-08', '2026-06-07T23:00:00Z', '2026-06-08T07:00:00Z', 450)
     RETURNING id`,
    [siteId, orgUnitId, shiftDefinitionId]
  ));
  ({ rows: [{ id: accountId }] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status)
     VALUES ($1, 'Carton QC Schema Account', 'operator', $2, TRUE, 'approved') RETURNING id`,
    [`${tag.toLowerCase()}@example.com`, tag.toLowerCase()]
  ));
  ({ rows: [{ id: cartonId }] } = await pool.query(
    `INSERT INTO production_output_cartons
       (site_id, org_unit_id, shift_instance_id, product_code, batch, declared_quantity,
        expected_bags, label_id, label_raw)
     VALUES ($1, $2, $3, 'PLAS8NN005TU120', 'CQC-BATCH', 100, 1, $4, 'raw') RETURNING id`,
    [siteId, orgUnitId, shiftInstanceId, `${tag}CARTON`]
  ));
  ({ rows: [{ id: bagId }] } = await pool.query(
    `INSERT INTO production_output_bags
       (carton_id, shift_instance_id, product_code, batch, quantity, label_id, label_raw)
     VALUES ($1, $2, 'PLAS8NN005TU120', 'CQC-BATCH', 100, $3, 'raw') RETURNING id`,
    [cartonId, shiftInstanceId, `${tag}BAG`]
  ));
});

test.after(async () => {
  await pool.query('DELETE FROM production_bag_measurements WHERE carton_id = $1', [cartonId]);
  await pool.query('DELETE FROM production_carton_qc_checks WHERE carton_id = $1', [cartonId]);
  await pool.query('DELETE FROM production_output_bags WHERE carton_id = $1', [cartonId]);
  await pool.query('DELETE FROM production_output_cartons WHERE id = $1', [cartonId]);
  await pool.query('DELETE FROM shift_instances WHERE id = $1', [shiftInstanceId]);
  await pool.query('DELETE FROM shift_definitions WHERE id = $1', [shiftDefinitionId]);
  await pool.query('DELETE FROM app_users WHERE id = $1', [accountId]);
  await pool.query('DELETE FROM org_units WHERE id = $1', [orgUnitId]);
  await pool.query('DELETE FROM sites WHERE id = $1', [siteId]);
  await closePool();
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

async function assertRejected(client, sql, params, code) {
  await client.query('SAVEPOINT expect_failure');
  await assert.rejects(
    () => client.query(sql, params),
    (error) => {
      assert.strictEqual(error.code, code, error.message);
      return true;
    }
  );
  await client.query('ROLLBACK TO SAVEPOINT expect_failure');
}

const OVERLAP_OK = [1.5, 2.0];
const LENGTH_OK = [10, 10, 10, 10, 10, 10, 10, 10];

function insertMeasurement(client, { overlap = OVERLAP_OK, length = LENGTH_OK, result = 'pass', note = null } = {}) {
  return client.query(
    `INSERT INTO production_bag_measurements (bag_id, carton_id, overlap_mm, length_mm, result, note)
     VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
    [bagId, cartonId, overlap, length, result, note]
  );
}

function insertCheck(client, { result = 'pass', note = null } = {}) {
  return client.query(
    `INSERT INTO production_carton_qc_checks (carton_id, result, note)
     VALUES ($1, $2, $3) RETURNING id`,
    [cartonId, result, note]
  );
}

test('overlap_mm must hold exactly 2 samples', async () => {
  await withRollback(async (client) => {
    const sql = `INSERT INTO production_bag_measurements (bag_id, carton_id, overlap_mm, length_mm, result)
                 VALUES ($1, $2, $3, $4, 'pass')`;
    await assertRejected(client, sql, [bagId, cartonId, [1.5], LENGTH_OK], CHECK_VIOLATION);
    await assertRejected(client, sql, [bagId, cartonId, [1.5, 2.0, 2.5], LENGTH_OK], CHECK_VIOLATION);
    const { rowCount } = await insertMeasurement(client, { overlap: [1.5, 2.0] });
    assert.strictEqual(rowCount, 1);
  });
});

test('length_mm must hold exactly 8 samples', async () => {
  await withRollback(async (client) => {
    const sql = `INSERT INTO production_bag_measurements (bag_id, carton_id, overlap_mm, length_mm, result)
                 VALUES ($1, $2, $3, $4, 'pass')`;
    await assertRejected(client, sql, [bagId, cartonId, OVERLAP_OK, [1, 2, 3, 4, 5, 6, 7]], CHECK_VIOLATION);
    await assertRejected(client, sql, [bagId, cartonId, OVERLAP_OK, [1, 2, 3, 4, 5, 6, 7, 8, 9]], CHECK_VIOLATION);
    const { rowCount } = await insertMeasurement(client, { length: [1, 2, 3, 4, 5, 6, 7, 8] });
    assert.strictEqual(rowCount, 1);
  });
});

test('a fail without a note is refused on a measurement, and a note lets it through', async () => {
  await withRollback(async (client) => {
    const sql = `INSERT INTO production_bag_measurements (bag_id, carton_id, overlap_mm, length_mm, result, note)
                 VALUES ($1, $2, $3, $4, 'fail', $5)`;
    await assertRejected(client, sql, [bagId, cartonId, OVERLAP_OK, LENGTH_OK, null], CHECK_VIOLATION);
    await assertRejected(client, sql, [bagId, cartonId, OVERLAP_OK, LENGTH_OK, '   '], CHECK_VIOLATION);
    const { rowCount } = await insertMeasurement(client, { result: 'fail', note: 'overlap too short' });
    assert.strictEqual(rowCount, 1);
  });
});

test('a fail without a note is refused on a carton check, and a note lets it through', async () => {
  await withRollback(async (client) => {
    const sql = `INSERT INTO production_carton_qc_checks (carton_id, result, note) VALUES ($1, 'fail', $2)`;
    await assertRejected(client, sql, [cartonId, null], CHECK_VIOLATION);
    await assertRejected(client, sql, [cartonId, ''], CHECK_VIOLATION);
    const { rowCount } = await insertCheck(client, { result: 'fail', note: 'count is short' });
    assert.strictEqual(rowCount, 1);
  });
});

test('a carton has one live check; cancelling it frees the carton for another', async () => {
  await withRollback(async (client) => {
    const { rows: [first] } = await insertCheck(client);
    await assertRejected(
      client,
      `INSERT INTO production_carton_qc_checks (carton_id, result) VALUES ($1, 'pass')`,
      [cartonId],
      UNIQUE_VIOLATION
    );

    await client.query(
      `UPDATE production_carton_qc_checks
          SET status = 'cancelled', cancelled_at = now(), cancelled_by_account_id = $2,
              cancel_reason = 'confirmed the wrong carton'
        WHERE id = $1`,
      [first.id, accountId]
    );

    const { rowCount } = await insertCheck(client);
    assert.strictEqual(rowCount, 1);
    const { rows: [{ n }] } = await client.query(
      'SELECT count(*)::int AS n FROM production_carton_qc_checks WHERE carton_id = $1',
      [cartonId]
    );
    assert.strictEqual(n, 2, 'the cancelled row stays as the record of the first attempt');
  });
});

test('status and the cancellation columns must agree, and a cancelled row needs a real reason', async () => {
  for (const table of ['production_carton_qc_checks', 'production_bag_measurements']) {
    await withRollback(async (client) => {
      const { rows: [row] } = table === 'production_carton_qc_checks'
        ? await insertCheck(client)
        : await insertMeasurement(client);
      const update = `UPDATE ${table} SET status = $2, cancelled_at = $3, cancelled_by_account_id = $4,
                             cancel_reason = $5 WHERE id = $1`;

      // status says cancelled, nothing else does
      await assertRejected(client, update, [row.id, 'cancelled', null, null, null], CHECK_VIOLATION);
      // cancelled_at set, status still live
      await assertRejected(client, update, [row.id, 'live', new Date(), accountId, 'because'], CHECK_VIOLATION);
      // cancelled without an Account
      await assertRejected(client, update, [row.id, 'cancelled', new Date(), null, 'because'], CHECK_VIOLATION);
      // cancelled without a reason
      await assertRejected(client, update, [row.id, 'cancelled', new Date(), accountId, null], CHECK_VIOLATION);
      // cancelled with a blank reason
      await assertRejected(client, update, [row.id, 'cancelled', new Date(), accountId, '   '], CHECK_VIOLATION);

      // and a complete cancellation is accepted
      const { rowCount } = await client.query(update, [row.id, 'cancelled', new Date(), accountId, 'wrong bag']);
      assert.strictEqual(rowCount, 1, table);
    });
  }
});
