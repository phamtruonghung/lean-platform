/*
 * The bag measurement's domain (issue #672, spec docs/specs/carton-qc-check.md,
 * Q5): an inspector measures one bag — 2 overlap readings and 8 length readings,
 * in mm — and records a conclusion; a measurement made in error is cancelled
 * with a reason, never deleted (D3).
 *
 * It owns the validation of a sheet's own fields, the resolution of a scanned
 * serial to a live bag, and the two writes. The row shape (`toMeasurement`, with
 * min/max/average of each group) and the SELECT column list are carton-qc.js's,
 * shared so the carton detail and the later list answer the same body. The routes
 * are in bag-measurement-routes.js.
 *
 * No sampling rule, no frequency and no uniqueness: a bag may be measured as often
 * as the inspector likes. The DB CHECKs are the backstop for the validation here.
 */

const { getPool, withActor } = require('../../platform/db');
const { httpError, parseId } = require('./errors');
const {
  cartonCancelled,
  readReason,
  serialOfScan,
  toMeasurement,
  MEASUREMENT_COLUMNS,
  MEASUREMENT_FROM
} = require('./carton-qc');
const { csvCell } = require('./outputs');

const RESULTS = ['pass', 'fail'];

const OVERLAP_COUNT = 2;
const LENGTH_COUNT = 8;
// numeric(6,1) and numeric(7,1): five and six digits before the point.
const OVERLAP_MAX = 99999.9;
const LENGTH_MAX = 999999.9;

function readReadings(value, count, max, code, name) {
  const reject = () =>
    httpError(
      400,
      `${name} must be exactly ${count} numbers above 0 and up to ${max}, with at most 1 decimal`,
      code
    );
  if (!Array.isArray(value) || value.length !== count) throw reject();
  for (const entry of value) {
    const ok =
      typeof entry === 'number' &&
      Number.isFinite(entry) &&
      entry > 0 &&
      entry <= max &&
      Math.abs(entry * 10 - Math.round(entry * 10)) < 1e-6;
    if (!ok) throw reject();
  }
  return value;
}

// Validates a sheet's own fields and returns them normalised.
function readMeasurement({ overlapMm, lengthMm, result, note } = {}) {
  const overlap = readReadings(overlapMm, OVERLAP_COUNT, OVERLAP_MAX, 'OVERLAP_INVALID', 'overlapMm');
  const length = readReadings(lengthMm, LENGTH_COUNT, LENGTH_MAX, 'LENGTH_INVALID', 'lengthMm');
  if (!RESULTS.includes(result)) {
    throw httpError(400, "result must be 'pass' or 'fail'", 'RESULT_INVALID');
  }
  const text = typeof note === 'string' ? note.trim() : '';
  if (result === 'fail' && text === '') {
    throw httpError(400, 'A fail needs a note saying why', 'NOTE_REQUIRED');
  }
  return { overlap, length, result, note: text === '' ? null : text };
}

function measurementNotFound() {
  return httpError(404, 'No bag measurement with that id was found', 'MEASUREMENT_NOT_FOUND');
}

// The live bag a scanned serial names, row-locked inside the caller's
// transaction. A carton tem, an unknown serial, a cancelled bag and a bag of a
// cancelled carton are each refused with their own answer.
async function resolveBag(client, serial) {
  const { rows: cartons } = await client.query(
    'SELECT id FROM production_output_cartons WHERE label_id = $1 LIMIT 1',
    [serial]
  );
  if (cartons[0]) {
    throw httpError(
      400,
      'That is a carton tem: scan the tem of a bag to measure it',
      'NOT_A_BAG'
    );
  }
  const { rows: [bag] } = await client.query(
    `SELECT id, carton_id, cancelled_at FROM production_output_bags
      WHERE label_id = $1 LIMIT 1 FOR UPDATE`,
    [serial]
  );
  if (!bag) throw httpError(404, 'No bag was found with that serial', 'SERIAL_NOT_FOUND');
  if (bag.cancelled_at !== null) {
    throw httpError(409, 'This bag was cancelled, so it can no longer be measured', 'BAG_CANCELLED');
  }
  const { rows: [carton] } = await client.query(
    'SELECT status FROM production_output_cartons WHERE id = $1',
    [bag.carton_id]
  );
  if (!carton || carton.status === 'cancelled') throw cartonCancelled();
  return bag;
}

async function getMeasurement(db, id) {
  const { rows: [row] } = await db.query(
    `SELECT ${MEASUREMENT_COLUMNS} FROM ${MEASUREMENT_FROM} WHERE m.id = $1`,
    [id]
  );
  return row ?? null;
}

async function recordMeasurement({ account, serial, overlapMm, lengthMm, result, note }) {
  const fields = readMeasurement({ overlapMm, lengthMm, result, note });
  const scanned = serialOfScan(serial);

  return withActor(account.id, async (client) => {
    const bag = await resolveBag(client, scanned);
    const { rows: [inserted] } = await client.query(
      `INSERT INTO production_bag_measurements
         (bag_id, carton_id, overlap_mm, length_mm, result, note, measured_by_account_id)
       VALUES ($1, $2, $3::numeric[], $4::numeric[], $5, $6, $7) RETURNING id`,
      [bag.id, bag.carton_id, fields.overlap, fields.length, fields.result, fields.note, account.id]
    );
    return toMeasurement(await getMeasurement(client, inserted.id));
  });
}

async function cancelMeasurement({ account, measurementId, reason }) {
  const text = readReason(reason);
  if (parseId(measurementId) === null) throw measurementNotFound();

  return withActor(account.id, async (client) => {
    // The status test is in the UPDATE, so of two racing cancels exactly one wins.
    const { rows } = await client.query(
      `UPDATE production_bag_measurements
          SET status = 'cancelled', cancelled_at = now(), cancelled_by_account_id = $2, cancel_reason = $3
        WHERE id = $1 AND status = 'live'
        RETURNING id`,
      [measurementId, account.id, text]
    );
    if (rows.length === 0) {
      const existing = await getMeasurement(client, measurementId);
      if (!existing) throw measurementNotFound();
      const who = existing.cancelled_by_name ?? 'another account';
      throw httpError(
        409,
        `This bag measurement was already cancelled by ${who} at ${new Date(existing.cancelled_at).toISOString()}`,
        'MEASUREMENT_ALREADY_CANCELLED'
      );
    }
    return toMeasurement(await getMeasurement(client, measurementId));
  });
}

const DATE_PATTERN = /^\d{4}-\d{2}-\d{2}$/;

// A YYYY-MM-DD plant date, or undefined when absent. Anything else is a 400.
function readDate(value, name) {
  if (value === undefined || value === '') return undefined;
  const valid =
    typeof value === 'string' &&
    DATE_PATTERN.test(value) &&
    new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) === value;
  if (!valid) throw httpError(400, `${name} must be a date as YYYY-MM-DD`, 'DATE_INVALID');
  return value;
}

function readFilter(value, name) {
  if (value === undefined || value === '') return undefined;
  if (typeof value !== 'string') throw httpError(400, `${name} must be a single value`);
  return value;
}

const LIST_COLUMNS = `
  ${MEASUREMENT_COLUMNS},
  c.label_id AS carton_serial, b.label_id AS bag_serial, c.product_code, c.batch
`;

const LIST_FROM = `
  ${MEASUREMENT_FROM}
  JOIN production_output_cartons c ON c.id = m.carton_id
  JOIN production_output_bags b ON b.id = m.bag_id
  LEFT JOIN sites ON sites.id = c.site_id
`;

// Measurements of a plant-date range, with the carton each belongs to. The dates
// are the carton's Site's own calendar days, never the UTC date.
async function listMeasurements({ from, to, productCode, batch } = {}) {
  const fromDate = readDate(from, 'from');
  const toDate = readDate(to, 'to');
  if (fromDate === undefined && toDate === undefined) {
    throw httpError(400, 'Give from, to or both as YYYY-MM-DD', 'DATE_RANGE_REQUIRED');
  }
  const product = readFilter(productCode, 'productCode');
  const lot = readFilter(batch, 'batch');

  const plantDate = `(m.measured_at AT TIME ZONE COALESCE(sites.timezone, 'UTC'))::date`;
  const where = [];
  const params = [];
  const add = (sql, value) => {
    params.push(value);
    where.push(sql.replace('?', `$${params.length}`));
  };
  if (fromDate !== undefined) add(`${plantDate} >= ?::date`, fromDate);
  if (toDate !== undefined) add(`${plantDate} <= ?::date`, toDate);
  if (product !== undefined) add('c.product_code = ?', product);
  if (lot !== undefined) add('c.batch = ?', lot);

  const { rows } = await getPool().query(
    `SELECT ${LIST_COLUMNS} FROM ${LIST_FROM}
      WHERE ${where.join(' AND ')}
      ORDER BY m.measured_at, m.id`,
    params
  );
  return rows.map((row) => ({
    ...toMeasurement(row),
    cartonSerial: row.carton_serial,
    bagSerial: row.bag_serial,
    productCode: row.product_code,
    batch: row.batch
  }));
}

const CSV_HEADER = [
  'id', 'status', 'measuredAt', 'measuredByName', 'cartonId', 'cartonSerial', 'bagId', 'bagSerial',
  'productCode', 'batch', 'result', 'note',
  'overlap_1', 'overlap_2', 'overlap_min', 'overlap_max', 'overlap_avg',
  'length_1', 'length_2', 'length_3', 'length_4', 'length_5', 'length_6', 'length_7', 'length_8',
  'length_min', 'length_max', 'length_avg',
  'cancelledAt', 'cancelledByName', 'cancelReason'
];

function measurementsCsv(rows) {
  const lines = rows.map((r) => {
    const at = (value) => (value instanceof Date ? value.toISOString() : value);
    return [
      r.id, r.status, at(r.measuredAt), r.measuredByName, r.cartonId, r.cartonSerial, r.bagId, r.bagSerial,
      r.productCode, r.batch, r.result, r.note,
      ...r.overlapMm, r.overlapStats.min, r.overlapStats.max, r.overlapStats.avg,
      ...r.lengthMm, r.lengthStats.min, r.lengthStats.max, r.lengthStats.avg,
      at(r.cancelledAt), r.cancelledByName, r.cancelReason
    ].map(csvCell).join(',');
  });
  return `${[CSV_HEADER.join(','), ...lines].join('\r\n')}\r\n`;
}

module.exports = { recordMeasurement, cancelMeasurement, readMeasurement, listMeasurements, measurementsCsv };
