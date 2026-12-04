/*
 * The carton QC check's domain: the detail of a carton an inspector is about to
 * confirm, the confirmation itself, and its cancellation (issue #671, spec
 * docs/specs/carton-qc-check.md; tables from migration 1805600000000).
 *
 * It owns SQL, row-shape mapping and the validation of a confirmation's own
 * fields; it knows nothing of who is calling beyond the Account it is handed to
 * stamp on a row. The routes are in carton-qc-routes.js.
 *
 * **A cancelled carton is refused, not shown.** Every question here about a
 * cancelled carton is answered `CARTON_CANCELLED`, 409 — one refusal, built
 * once (`cartonCancelled`) so the detail, the confirmation and the later lookup
 * by serial say the same thing. 409 rather than 410: the carton still exists as
 * history and the request conflicts with its state; 410 reads to a client or a
 * proxy as "this address is gone for good", which is not what is said.
 *
 * **One live confirmation per carton, checked twice.** The write first looks
 * for a live one under a row lock on the carton, so the common case gets a
 * message naming it; the partial unique index
 * `production_carton_qc_checks_live_unique` is the backstop for two requests
 * that both got past the look, and its violation is mapped to the same 409.
 *
 * **The matrix and the lookup** (issue #671, Q1/Q2) are reads over the same
 * tables: `listMatrix` answers one production day, with the still-open cartons of
 * earlier days carried to the top; `lookupBySerial` turns one scanned identity
 * code into a carton id and answers with `getCartonDetail`.
 *
 * `getCartonDetail` takes the connection to read with and a carton id and is
 * exported for the lookup route (a scanned serial resolves to a carton id and
 * returns this same body).
 */

const { getPool, withActor } = require('../../platform/db');
const { httpError, parseId } = require('./errors');
const { parseLabelId } = require('./labels');

const RESULTS = ['pass', 'fail'];

// A cancellation's reason: long enough to say something, short enough to read.
const REASON_MIN = 3;
const REASON_MAX = 200;

const UNIQUE_VIOLATION = '23505';
const LIVE_UNIQUE_CONSTRAINT = 'production_carton_qc_checks_live_unique';

const CHECK_COLUMNS = `
  k.id, k.carton_id, k.result, k.note, k.checked_at, k.checked_by_account_id,
  checker.display_name AS checked_by_name, k.status, k.cancelled_at,
  k.cancelled_by_account_id, canceller.display_name AS cancelled_by_name, k.cancel_reason
`;

// The columns and joins `toMeasurement` reads, shared by the carton detail and
// the bag-measurement service (and the later list).
const MEASUREMENT_COLUMNS = `
  m.id, m.bag_id, m.carton_id, m.overlap_mm, m.length_mm, m.result, m.note, m.measured_at,
  m.measured_by_account_id, measurer.display_name AS measured_by_name, m.status,
  m.cancelled_at, m.cancelled_by_account_id, canceller.display_name AS cancelled_by_name,
  m.cancel_reason
`;

const MEASUREMENT_FROM = `
  production_bag_measurements m
  LEFT JOIN app_users measurer ON measurer.id = m.measured_by_account_id
  LEFT JOIN app_users canceller ON canceller.id = m.cancelled_by_account_id
`;

const CHECK_FROM = `
  production_carton_qc_checks k
  LEFT JOIN app_users checker ON checker.id = k.checked_by_account_id
  LEFT JOIN app_users canceller ON canceller.id = k.cancelled_by_account_id
`;

function toNumber(value) {
  return value === null || value === undefined ? null : Number(value);
}

function toCheck(row) {
  return {
    id: row.id,
    cartonId: row.carton_id,
    result: row.result,
    note: row.note ?? null,
    checkedAt: row.checked_at,
    checkedByAccountId: row.checked_by_account_id ?? null,
    checkedByName: row.checked_by_name ?? null,
    status: row.status,
    cancelledAt: row.cancelled_at ?? null,
    cancelledByAccountId: row.cancelled_by_account_id ?? null,
    cancelledByName: row.cancelled_by_name ?? null,
    cancelReason: row.cancel_reason ?? null
  };
}

const round1 = (value) => Math.round(value * 10) / 10;

// min, max and average of a group of readings, each to one decimal (spec Q5).
function statsOf(values) {
  const sum = values.reduce((total, value) => total + value, 0);
  return {
    min: round1(Math.min(...values)),
    max: round1(Math.max(...values)),
    avg: round1(sum / values.length)
  };
}

function toMeasurement(row) {
  const overlapMm = row.overlap_mm.map(Number);
  const lengthMm = row.length_mm.map(Number);
  return {
    id: row.id,
    bagId: row.bag_id,
    cartonId: row.carton_id,
    overlapMm,
    lengthMm,
    overlapStats: statsOf(overlapMm),
    lengthStats: statsOf(lengthMm),
    result: row.result,
    note: row.note ?? null,
    measuredAt: row.measured_at,
    measuredByAccountId: row.measured_by_account_id ?? null,
    measuredByName: row.measured_by_name ?? null,
    status: row.status,
    cancelledAt: row.cancelled_at ?? null,
    cancelledByAccountId: row.cancelled_by_account_id ?? null,
    cancelledByName: row.cancelled_by_name ?? null,
    cancelReason: row.cancel_reason ?? null
  };
}

function cartonNotFound() {
  return httpError(404, 'No carton with that id was found', 'CARTON_NOT_FOUND');
}

function cartonCancelled() {
  return httpError(409, 'This carton was cancelled, so it can no longer be checked', 'CARTON_CANCELLED');
}

// The carton a detail is about, with who opened it. Cancelled cartons are
// refused here, so every caller gets the same answer.
async function loadCarton(db, cartonId) {
  if (parseId(cartonId) === null) throw cartonNotFound();
  const { rows } = await db.query(
    `SELECT c.id, c.product_code, c.batch, c.declared_quantity, c.uom_code, c.expected_bags,
            c.scanned_bags, c.status, c.opened_at, c.completed_at, c.org_unit_id,
            c.shift_instance_id, c.opened_by_account_id, opener.display_name AS opened_by_name
       FROM production_output_cartons c
       LEFT JOIN app_users opener ON opener.id = c.opened_by_account_id
      WHERE c.id = $1`,
    [cartonId]
  );
  const row = rows[0];
  if (!row) throw cartonNotFound();
  if (row.status === 'cancelled') throw cartonCancelled();
  return row;
}

// The carton's detail: the carton, every live bag, every check (live and
// cancelled) and every measurement (live and cancelled). `db` is anything with
// `.query` — the pool, or a client inside a transaction. `scannedBagId`, when a
// lookup resolved a bag serial, is echoed as `scannedBag` so the Screen can say
// which bag the inspector scanned; a plain read leaves it off.
async function getCartonDetail(db, cartonId, { scannedBagId } = {}) {
  const carton = await loadCarton(db, cartonId);

  const { rows: bagRows } = await db.query(
    `SELECT b.id, b.label_id, b.quantity, b.uom_code, b.scanned_at, b.scanned_by_account_id,
            scanner.display_name AS scanned_by_name, b.employee_id, credited.display_name AS employee_name
       FROM production_output_bags b
       LEFT JOIN app_users scanner ON scanner.id = b.scanned_by_account_id
       LEFT JOIN employees credited ON credited.id = b.employee_id
      WHERE b.carton_id = $1 AND b.cancelled_at IS NULL
      ORDER BY b.scanned_at, b.id`,
    [carton.id]
  );
  const bags = bagRows.map((row) => ({
    id: row.id,
    serial: row.label_id,
    quantity: toNumber(row.quantity),
    uom: row.uom_code,
    scannedAt: row.scanned_at,
    scannedByAccountId: row.scanned_by_account_id ?? null,
    scannedByName: row.scanned_by_name ?? null,
    employeeId: row.employee_id ?? null,
    employeeName: row.employee_name ?? null
  }));

  const { rows: checkRows } = await db.query(
    `SELECT ${CHECK_COLUMNS} FROM ${CHECK_FROM} WHERE k.carton_id = $1 ORDER BY k.checked_at, k.id`,
    [carton.id]
  );

  const { rows: measurementRows } = await db.query(
    `SELECT ${MEASUREMENT_COLUMNS} FROM ${MEASUREMENT_FROM}
      WHERE m.carton_id = $1
      ORDER BY m.measured_at, m.id`,
    [carton.id]
  );

  const detail = {
    carton: {
      id: carton.id,
      orgUnitId: carton.org_unit_id,
      shiftInstanceId: carton.shift_instance_id,
      productCode: carton.product_code,
      batch: carton.batch,
      declaredQuantity: toNumber(carton.declared_quantity),
      uom: carton.uom_code,
      expectedBags: carton.expected_bags,
      scannedBags: carton.scanned_bags,
      status: carton.status,
      openedAt: carton.opened_at,
      completedAt: carton.completed_at ?? null,
      openedByAccountId: carton.opened_by_account_id ?? null,
      openedByName: carton.opened_by_name ?? null
    },
    bags,
    checks: checkRows.map(toCheck),
    measurements: measurementRows.map(toMeasurement)
  };
  if (scannedBagId !== undefined && scannedBagId !== null) detail.scannedBag = scannedBagId;
  return detail;
}

// ---------------------------------------------------------------------------
// The matrix.
// ---------------------------------------------------------------------------

const DATE_FORMAT = /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/;

function readDate(value) {
  if (value === undefined || value === null || value === '') return null;
  const parsed = typeof value === 'string' && DATE_FORMAT.test(value) ? new Date(`${value}T00:00:00Z`) : null;
  // A real calendar day: Date accepts 2026-02-30 by rolling over, so compare back.
  const ok = parsed !== null && !Number.isNaN(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value;
  if (!ok) throw httpError(400, 'date must be a production date written YYYY-MM-DD', 'DATE_INVALID');
  return value;
}

function readFilterId(value, name) {
  if (value === undefined || value === null || value === '') return null;
  const id = parseId(value);
  if (id === null) throw httpError(400, `${name} must be a positive whole number`, 'FILTER_INVALID');
  return id;
}

// The plant's today when no date was asked for. The Site's own time zone is
// used (`plant_date`, as outputs.plantToday does), never the session's UTC
// `CURRENT_DATE`. A Section filter names the Site outright; without one the
// matrix spans Sites, so the Site that most recently opened a carton speaks for
// the plant, and the first Site if nothing was ever opened.
async function plantDay(sectionId) {
  const { rows } = await getPool().query(
    `SELECT to_char((now() AT TIME ZONE COALESCE(s.timezone, 'UTC'))::date, 'YYYY-MM-DD') AS today
       FROM sites s
      WHERE s.id = COALESCE(
              (SELECT ou.site_id FROM org_units ou WHERE ou.id = $1::bigint),
              (SELECT c.site_id FROM production_output_cartons c ORDER BY c.opened_at DESC, c.id DESC LIMIT 1),
              (SELECT MIN(id) FROM sites))`,
    [sectionId]
  );
  return rows[0] ? rows[0].today : new Date().toISOString().slice(0, 10);
}

// The matrix of one production day. Shape:
//
//   { date: 'YYYY-MM-DD',
//     carryOver: [tile],     open cartons of EARLIER production dates, oldest first
//     shifts: [{ shift: { id, name, startTime }, cartons: [tile] }] }
//
// `shift.id` is the shift definition, so a shift is one group across Sections;
// groups run by start time, cartons inside by `opened_at`. A tile:
//
//   { id, productCode, batch, scannedBags, expectedBags, status: 'open'|'complete',
//     openedAt, productionDate, shiftInstanceId, shift: { id, name, startTime },
//     sectionId, sectionName, qc: null|'pass'|'fail', hasMeasurement }
//
// Cancelled cartons are not shown. `shiftId` (a shift definition) and
// `sectionId` filter both lists; Section is a filter, not a gate.
async function listMatrix({ date, shiftId, sectionId } = {}) {
  const day = readDate(date);
  const shiftFilter = readFilterId(shiftId, 'shiftId');
  const sectionFilter = readFilterId(sectionId, 'sectionId');
  const resolved = day ?? (await plantDay(sectionFilter));

  const { rows } = await getPool().query(
    `SELECT c.id, c.product_code, c.batch, c.scanned_bags, c.expected_bags, c.status, c.opened_at,
            to_char(si.production_date, 'YYYY-MM-DD') AS production_date, si.id AS shift_instance_id,
            sd.id AS shift_id, sd.name AS shift_name, to_char(sd.start_time, 'HH24:MI') AS shift_start,
            ou.id AS section_id, ou.name AS section_name,
            (SELECT k.result FROM production_carton_qc_checks k
              WHERE k.carton_id = c.id AND k.cancelled_at IS NULL LIMIT 1) AS qc,
            EXISTS (SELECT 1 FROM production_bag_measurements m
                     WHERE m.carton_id = c.id AND m.cancelled_at IS NULL) AS has_measurement
       FROM production_output_cartons c
       JOIN shift_instances si ON si.id = c.shift_instance_id
       JOIN shift_definitions sd ON sd.id = si.shift_definition_id
       JOIN org_units ou ON ou.id = c.org_unit_id
      WHERE c.status <> 'cancelled'
        AND (si.production_date = $1::date OR (c.status = 'open' AND si.production_date < $1::date))
        AND ($2::bigint IS NULL OR sd.id = $2::bigint)
        AND ($3::bigint IS NULL OR c.org_unit_id = $3::bigint)
      ORDER BY si.production_date, sd.start_time, sd.id, c.opened_at, c.id`,
    [resolved, shiftFilter, sectionFilter]
  );

  const carryOver = [];
  const groups = new Map();
  for (const row of rows) {
    const shift = { id: row.shift_id, name: row.shift_name, startTime: row.shift_start };
    const tile = {
      id: row.id,
      productCode: row.product_code,
      batch: row.batch,
      scannedBags: row.scanned_bags,
      expectedBags: row.expected_bags,
      status: row.status,
      openedAt: row.opened_at,
      productionDate: row.production_date,
      shiftInstanceId: row.shift_instance_id,
      shift,
      sectionId: row.section_id,
      sectionName: row.section_name,
      qc: row.qc ?? null,
      hasMeasurement: row.has_measurement
    };
    if (row.production_date < resolved) {
      carryOver.push(tile);
    } else {
      if (!groups.has(row.shift_id)) groups.set(row.shift_id, { shift, cartons: [] });
      groups.get(row.shift_id).cartons.push(tile);
    }
  }
  for (const entry of groups.values()) {
    entry.cartons.sort((a, b) => new Date(a.openedAt) - new Date(b.openedAt) || Number(a.id) - Number(b.id));
  }
  return { date: resolved, carryOver, shifts: [...groups.values()] };
}

// ---------------------------------------------------------------------------
// The lookup by one scan.
// ---------------------------------------------------------------------------

// The serial a scan names: the printed `S…` form and the `*description*serial*`
// pair come out through labels.parseLabelId; a pair whose serial is not the
// plain run of digits the plant prints is still read by its second field, and
// anything else is taken as typed.
function serialOfScan(raw) {
  const text = typeof raw === 'string' ? raw.replace(/^\uFEFF/, '').trim() : '';
  if (text === '') throw httpError(400, 'serial is required: scan the carton or bag tem', 'SERIAL_REQUIRED');
  const label = parseLabelId(text);
  if (label !== null) return label.id;
  if (text.includes('*')) {
    const parts = text.split('*').map((part) => part.trim()).filter((part) => part !== '');
    if (parts.length === 2) return parts[1];
  }
  return text;
}

// One scanned identity code to the carton it belongs to: its own serial, or the
// serial of a bag in it. A cancelled carton, or a cancelled bag, is refused with
// the one `CARTON_CANCELLED` answer.
async function lookupBySerial(db, raw) {
  const serial = serialOfScan(raw);

  const { rows: cartons } = await db.query(
    'SELECT id FROM production_output_cartons WHERE label_id = $1 LIMIT 1',
    [serial]
  );
  if (cartons[0]) return getCartonDetail(db, cartons[0].id);

  const { rows: bags } = await db.query(
    'SELECT id, carton_id, cancelled_at FROM production_output_bags WHERE label_id = $1 LIMIT 1',
    [serial]
  );
  if (bags[0]) {
    if (bags[0].cancelled_at !== null) throw cartonCancelled();
    return getCartonDetail(db, bags[0].carton_id, { scannedBagId: bags[0].id });
  }
  throw httpError(404, 'No carton or bag was found with that serial', 'SERIAL_NOT_FOUND');
}

// Validates a confirmation's own fields and returns them normalised.
function readCheck({ result, note } = {}) {
  if (!RESULTS.includes(result)) {
    throw httpError(400, "result must be 'pass' or 'fail'", 'RESULT_INVALID');
  }
  const text = typeof note === 'string' ? note.trim() : '';
  if (result === 'fail' && text === '') {
    throw httpError(400, 'A fail needs a note saying why', 'NOTE_REQUIRED');
  }
  return { result, note: text === '' ? null : text };
}

function alreadyLive() {
  return httpError(
    409,
    'This carton already has a live QC check: cancel it first to record another',
    'CHECK_ALREADY_LIVE'
  );
}

async function recordCheck({ account, cartonId, result, note }) {
  const fields = readCheck({ result, note });
  if (parseId(cartonId) === null) throw cartonNotFound();

  try {
    return await withActor(account.id, async (client) => {
      // Locked, so a cancellation of the carton and this write cannot interleave.
      const { rows } = await client.query(
        'SELECT id, status FROM production_output_cartons WHERE id = $1 FOR UPDATE',
        [cartonId]
      );
      const carton = rows[0];
      if (!carton) throw cartonNotFound();
      if (carton.status === 'cancelled') throw cartonCancelled();
      if (fields.result === 'pass' && carton.status !== 'complete') {
        throw httpError(
          409,
          'A carton can be confirmed Đạt only when all its bags are scanned',
          'CARTON_NOT_COMPLETE'
        );
      }
      const { rows: live } = await client.query(
        'SELECT 1 FROM production_carton_qc_checks WHERE carton_id = $1 AND cancelled_at IS NULL',
        [carton.id]
      );
      if (live.length > 0) throw alreadyLive();

      const { rows: [inserted] } = await client.query(
        `INSERT INTO production_carton_qc_checks (carton_id, result, note, checked_by_account_id)
         VALUES ($1, $2, $3, $4) RETURNING id`,
        [carton.id, fields.result, fields.note, account.id]
      );
      const { rows: [row] } = await client.query(
        `SELECT ${CHECK_COLUMNS} FROM ${CHECK_FROM} WHERE k.id = $1`,
        [inserted.id]
      );
      return toCheck(row);
    });
  } catch (error) {
    if (error.code === UNIQUE_VIOLATION && error.constraint === LIVE_UNIQUE_CONSTRAINT) {
      throw alreadyLive();
    }
    throw error;
  }
}

function readReason(value) {
  const reason = typeof value === 'string' ? value.trim() : '';
  if (reason.length < REASON_MIN || reason.length > REASON_MAX) {
    throw httpError(400, `reason is required: ${REASON_MIN} to ${REASON_MAX} characters`, 'REASON_INVALID');
  }
  return reason;
}

async function cancelCheck({ account, checkId, reason }) {
  const text = readReason(reason);
  if (parseId(checkId) === null) throw httpError(404, 'No QC check with that id was found', 'CHECK_NOT_FOUND');

  return withActor(account.id, async (client) => {
    // The status test is in the UPDATE, so of two racing cancels exactly one wins.
    const { rows } = await client.query(
      `UPDATE production_carton_qc_checks
          SET status = 'cancelled', cancelled_at = now(), cancelled_by_account_id = $2, cancel_reason = $3
        WHERE id = $1 AND status = 'live'
        RETURNING id`,
      [checkId, account.id, text]
    );
    if (rows.length === 0) {
      const { rows: [existing] } = await client.query(
        `SELECT ${CHECK_COLUMNS} FROM ${CHECK_FROM} WHERE k.id = $1`,
        [checkId]
      );
      if (!existing) throw httpError(404, 'No QC check with that id was found', 'CHECK_NOT_FOUND');
      const who = existing.cancelled_by_name ?? 'another account';
      throw httpError(
        409,
        `This QC check was already cancelled by ${who} at ${new Date(existing.cancelled_at).toISOString()}`,
        'CHECK_ALREADY_CANCELLED'
      );
    }
    const { rows: [row] } = await client.query(
      `SELECT ${CHECK_COLUMNS} FROM ${CHECK_FROM} WHERE k.id = $1`,
      [checkId]
    );
    return toCheck(row);
  });
}

module.exports = {
  getCartonDetail,
  listMatrix,
  lookupBySerial,
  recordCheck,
  cancelCheck,
  cartonNotFound,
  cartonCancelled,
  readReason,
  serialOfScan,
  toMeasurement,
  MEASUREMENT_COLUMNS,
  MEASUREMENT_FROM
};
