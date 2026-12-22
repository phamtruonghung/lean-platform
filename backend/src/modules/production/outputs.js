/*
 * Output declarations: the cartons and bags a Section's shift scanned into the
 * Platform (the card's "khai báo sản lượng"), and the SQL behind them.
 *
 * **A carton opens, bags fill it, and the quantity decides when it is full.**
 * The carton tem prints how many pieces the box holds; a bag holds 100 unless
 * the caller says otherwise, so the box is expected to hold `ceil(quantity /
 * bag size)` bags and becomes complete on the scan that reaches that count.
 * The expected count is written on the carton when it is opened
 * (`production_output_cartons.expected_bags`), never recomputed on read: a
 * later change to the default bag size must not re-open a box the floor has
 * already counted.
 *
 * **Which carton a bag belongs to.** A bag tem carries the same mã and lô as
 * the carton it came out of and nothing more, so a scan is matched to the
 * oldest open carton of the shift with that mã and lô *credited to the same
 * Employee* (ADR-0071) — never a colleague's box; none is
 * `NO_OPEN_CARTON_FOR_EMPLOYEE`. The caller may name the
 * carton instead — the Screen knows which box it is showing — and then the
 * match is verified rather than searched for. Two cartons of the same mã and
 * lô open at once is therefore legal and resolved by age; what is not legal is
 * a bag of another batch, a tem holding more than a bag holds (that is a
 * carton's own tem, not a bag of this one), or a twenty-first bag in a
 * twenty-bag carton.
 *
 * **Output is credited to an Employee.** Every carton and bag stores
 * `employee_id`, the person whose labour it is, beside the Account that typed
 * it (ADR-0071). The route resolves who; a write without one is refused here
 * too. The per-person reads (`listMine`, `summariseByEmployee`) count a day by
 * the shift instance's `production_date` — the Site-local production day. The
 * day an Assignment is judged in force on is likewise the Employee's Site's day,
 * not the database session's.
 *
 * **The serial is the double-count guard.** Every write carries both symbols
 * from its one scan, and the identity payload's serial is what is stored. The
 * unique indexes on both tables are the schema's final word on it; this file
 * checks first so the floor gets "this tem was scanned at 09:14" rather than a
 * constraint violation, and catches the unique violation anyway so two
 * simultaneous scans of one tem cannot both land.
 *
 * Nothing here requires another Module. The Section, the shift instance and the
 * Accounts are other Modules' rows, read by ordinary SQL against the one shared
 * schema (ADR-0006's "code seams, not data seams"), the same way handovers.js
 * reads them. Whether the caller may act at the Section is the route's
 * question.
 */

const { getPool, withActor } = require('../../platform/db');
const { httpError, parseId } = require('./errors');

const SECTION_UNIT_TYPE = 'section';

// What a bag holds when the caller does not say. The card's own rule: 100 pcs
// a bag unless a tem's own quantity says otherwise.
const DEFAULT_BAG_SIZE = 100;

// What a carton's bags are. A standard bag holds `bag_size` pcs; a big box is
// packed in one bag that holds the whole carton (issue #663, ADR-0070).
const BAG_TYPE_STANDARD = 'standard';
const BAG_TYPE_BIG_BOX = 'big_box';
const BAG_TYPES = [BAG_TYPE_STANDARD, BAG_TYPE_BIG_BOX];

// The unit a carton is counted in when its tem prints none.
const DEFAULT_UOM = 'PC';

// A quantity is a piece count, not a measurement: beyond this it is a misread
// (a scanner handed a date, a serial) rather than a real carton.
const MAX_QUANTITY = 1e9;

// The database's own words for the two ways a serial can already be stored.
const UNIQUE_VIOLATION = '23505';

const SHIFT_COLUMNS = `
  si.id AS shift_instance_id, si.site_id, si.org_unit_id,
  to_char(si.production_date, 'YYYY-MM-DD') AS production_date,
  si.starts_at, si.ends_at, si.status, sd.name AS shift_name
`;

const SHIFT_FROM = `
  shift_instances si
  JOIN shift_definitions sd ON sd.id = si.shift_definition_id
`;

const CARTON_COLUMNS = `
  c.id, c.site_id, c.org_unit_id, c.shift_instance_id,
  c.product_code, c.batch, c.declared_quantity, c.uom_code,
  c.bag_size, c.bag_type, c.expected_bags, c.scanned_bags, c.status,
  c.warehouse_code, c.label_id, c.opened_at, c.completed_at,
  c.opened_by_account_id, opener.display_name AS opened_by_display_name,
  c.employee_id, credited.display_name AS employee_name,
  c.cancelled_at, canceller.display_name AS cancelled_by_display_name, c.cancel_reason
`;

const CARTON_FROM = `
  production_output_cartons c
  LEFT JOIN app_users opener ON opener.id = c.opened_by_account_id
  LEFT JOIN app_users canceller ON canceller.id = c.cancelled_by_account_id
  LEFT JOIN employees credited ON credited.id = c.employee_id
`;

const BAG_COLUMNS = `
  b.id, b.carton_id, b.product_code, b.batch, b.quantity, b.uom_code,
  b.label_id, b.scanned_at, b.scanned_by_account_id,
  scanner.display_name AS scanned_by_display_name,
  b.employee_id, credited.display_name AS employee_name,
  b.cancelled_at, canceller.display_name AS cancelled_by_display_name, b.cancel_reason
`;

const BAG_FROM = `
  production_output_bags b
  LEFT JOIN app_users scanner ON scanner.id = b.scanned_by_account_id
  LEFT JOIN app_users canceller ON canceller.id = b.cancelled_by_account_id
  LEFT JOIN employees credited ON credited.id = b.employee_id
`;

function toNumber(value) {
  return value === null || value === undefined ? null : Number(value);
}

function toShift(row) {
  return {
    orgUnitId: row.org_unit_id,
    shiftInstanceId: row.shift_instance_id,
    siteId: row.site_id,
    productionDate: row.production_date,
    startsAt: row.starts_at,
    endsAt: row.ends_at,
    status: row.status,
    shiftName: row.shift_name
  };
}

function toCarton(row) {
  return {
    id: row.id,
    siteId: row.site_id,
    orgUnitId: row.org_unit_id,
    shiftInstanceId: row.shift_instance_id,
    productCode: row.product_code,
    batch: row.batch,
    declaredQuantity: toNumber(row.declared_quantity),
    uom: row.uom_code,
    bagSize: toNumber(row.bag_size),
    bagType: row.bag_type,
    expectedBags: row.expected_bags,
    scannedBags: row.scanned_bags,
    status: row.status,
    warehouseCode: row.warehouse_code,
    labelId: row.label_id,
    openedAt: row.opened_at,
    completedAt: row.completed_at,
    openedByAccountId: row.opened_by_account_id,
    openedByDisplayName: row.opened_by_display_name ?? null,
    employeeId: row.employee_id ?? null,
    employeeName: row.employee_name ?? null,
    cancelledAt: row.cancelled_at ?? null,
    cancelledByDisplayName: row.cancelled_by_display_name ?? null,
    cancelReason: row.cancel_reason ?? null,
    bags: []
  };
}

function toBag(row) {
  return {
    id: row.id,
    cartonId: row.carton_id,
    productCode: row.product_code,
    batch: row.batch,
    quantity: toNumber(row.quantity),
    uom: row.uom_code,
    labelId: row.label_id,
    scannedAt: row.scanned_at,
    scannedByAccountId: row.scanned_by_account_id,
    scannedByDisplayName: row.scanned_by_display_name ?? null,
    employeeId: row.employee_id ?? null,
    employeeName: row.employee_name ?? null,
    cancelledAt: row.cancelled_at ?? null,
    cancelledByDisplayName: row.cancelled_by_display_name ?? null,
    cancelReason: row.cancel_reason ?? null
  };
}

async function findSection(id) {
  if (parseId(id) === null) return null;
  const { rows } = await getPool().query(
    'SELECT id, site_id, code, name, unit_type FROM org_units WHERE id = $1',
    [id]
  );
  const row = rows[0];
  if (!row) return null;
  return { id: row.id, siteId: row.site_id, code: row.code, name: row.name, unitType: row.unit_type };
}

async function findShiftInstance(id) {
  if (parseId(id) === null) return null;
  const { rows } = await getPool().query(
    `SELECT ${SHIFT_COLUMNS} FROM ${SHIFT_FROM} WHERE si.id = $1`,
    [id]
  );
  return rows[0] ? toShift(rows[0]) : null;
}

function requireSection(section) {
  if (section.unitType !== SECTION_UNIT_TYPE) {
    throw httpError(
      400,
      `An output declaration is recorded at a section; this Org Unit is a ${section.unitType}`,
      'NOT_A_SECTION'
    );
  }
}

function requireShiftOfSection(shift, section) {
  if (String(shift.orgUnitId) !== String(section.id)) {
    throw httpError(400, 'This shift instance does not belong to that Section', 'SHIFT_NOT_AT_SECTION');
  }
}

// The expected bag count for a carton: its printed quantity divided by what a
// bag holds, rounded up — a carton of 2 050 pcs at 100 a bag is 21 bags, the
// last one part full. A carton holding less than one bag is still one bag.
function expectedBagsFor(quantity, bagSize) {
  return Math.max(1, Math.ceil(quantity / bagSize - 1e-9));
}

// A positive quantity, refused above the misread ceiling. Returns the number,
// or throws the 400 naming why — every route that takes a quantity gets the
// same one.
function requireQuantity(value, what) {
  const amount = Number(value);
  if (!Number.isFinite(amount) || amount <= 0) {
    throw httpError(400, `${what} must be a positive number`, 'QUANTITY_INVALID');
  }
  if (amount > MAX_QUANTITY) {
    throw httpError(400, `${what} is larger than any carton this Platform records`, 'QUANTITY_INVALID');
  }
  return amount;
}

async function listOutputs(shift) {
  const { rows: cartonRows } = await getPool().query(
    `SELECT ${CARTON_COLUMNS} FROM ${CARTON_FROM}
      WHERE c.shift_instance_id = $1
      ORDER BY c.opened_at, c.id`,
    [shift.shiftInstanceId]
  );
  const cartons = cartonRows.map(toCarton);
  if (cartons.length > 0) {
    const { rows: bagRows } = await getPool().query(
      `SELECT ${BAG_COLUMNS} FROM ${BAG_FROM}
        WHERE b.carton_id = ANY($1::bigint[])
        ORDER BY b.scanned_at, b.id`,
      [cartons.map((carton) => carton.id)]
    );
    const byCarton = new Map(cartons.map((carton) => [String(carton.id), carton]));
    for (const row of bagRows) {
      const carton = byCarton.get(String(row.carton_id));
      if (carton) carton.bags.push(toBag(row));
    }
  }

  return { shift, cartons, summary: summarise(cartons) };
}

// Cancelled cartons stay in the list as history but are not output: every total
// here counts the live ones only.
function summarise(allCartons) {
  const cartons = allCartons.filter((carton) => carton.status !== 'cancelled');
  return {
    cartons: cartons.length,
    completeCartons: cartons.filter((carton) => carton.status === 'complete').length,
    expectedBags: cartons.reduce((sum, carton) => sum + carton.expectedBags, 0),
    scannedBags: cartons.reduce((sum, carton) => sum + carton.scannedBags, 0),
    declaredQuantity: cartons.reduce((sum, carton) => sum + (carton.declaredQuantity ?? 0), 0)
  };
}

// A tem already stored, wherever it was stored — the answer a refused scan is
// written from, so the person holding it learns when and where it was read.
async function findScannedLabel(labelId, queryable = getPool()) {
  const { rows } = await queryable.query(
    `SELECT 'carton' AS kind, c.opened_at AS at, c.product_code, c.batch,
            to_char(si.production_date, 'YYYY-MM-DD') AS production_date
       FROM production_output_cartons c
       JOIN shift_instances si ON si.id = c.shift_instance_id
      WHERE c.label_id = $1 AND c.cancelled_at IS NULL
      UNION ALL
     SELECT 'bag' AS kind, b.scanned_at AS at, b.product_code, b.batch,
            to_char(si.production_date, 'YYYY-MM-DD') AS production_date
       FROM production_output_bags b
       JOIN shift_instances si ON si.id = b.shift_instance_id
      WHERE b.label_id = $1 AND b.cancelled_at IS NULL`,
    [labelId]
  );
  return rows[0] ?? null;
}

// Serialises the writers of one tem across both tables, which no unique index
// spans: held to the end of the transaction, so the check that follows it sees
// whatever the previous holder committed.
async function refuseLabelScannedElsewhere(client, tem, labelId) {
  await client.query('SELECT pg_advisory_xact_lock(hashtextextended($1::text, 0))', [labelId]);
  const found = await findScannedLabel(labelId, client);
  if (found) throw alreadyScanned(tem, labelId, found);
}

const CARTON_CANCELLED_MESSAGE = 'This carton was cancelled; scan a new carton tem to open another';

function alreadyScanned(tem, labelId, found) {
  const what = found.kind === 'carton' ? 'carton' : 'bag';
  return httpError(
    409,
    `This ${what} tem was already scanned on ${found.production_date}: ${tem.productCode}, batch ${tem.batch}, label ${labelId}`,
    'LABEL_ALREADY_SCANNED'
  );
}

function isUniqueViolation(error) {
  return error && error.code === UNIQUE_VIOLATION;
}

// Every write is credited to an Employee (ADR-0071). The route resolves who;
// this is the floor under it, so a caller that forgets cannot store a row that
// answers "whose output is this" with nothing.
function requireEmployee(employeeId) {
  if (parseId(employeeId) === null) {
    throw httpError(400, 'Output is credited to an Employee; none was given', 'EMPLOYEE_REQUIRED');
  }
}

// Opens a carton from its scan: the fields payload says what is in the box, the
// identity payload says which box it is.
//
// The two scan doors are disjoint by quantity: a carton tem holds MORE than a
// bag, so a tem of a bag's size or less belongs to the bag door and is refused
// here before anything is stored (the label stays unread, free to be scanned as
// a bag). `bagType` is the operator's choice, never inferred from the tem.
async function openCarton({ shift, account, employeeId, tem, labelId, bagSize, bagType }) {
  requireEmployee(employeeId);
  const declared = requireQuantity(tem.quantity, 'The carton quantity');
  const type = bagType === undefined || bagType === null ? BAG_TYPE_STANDARD : bagType;
  if (!BAG_TYPES.includes(type)) {
    throw httpError(400, `The bag type must be one of ${BAG_TYPES.join(', ')}`, 'BAG_TYPE_INVALID');
  }
  const standardSize = bagSize === undefined || bagSize === null
    ? DEFAULT_BAG_SIZE
    : requireQuantity(bagSize, 'The bag size');

  // A big box's bag is the whole carton, so its own size can never be the bar;
  // what a bag holds otherwise is the bar.
  const largestBag = type === BAG_TYPE_BIG_BOX ? DEFAULT_BAG_SIZE : Math.max(DEFAULT_BAG_SIZE, standardSize);
  if (declared <= largestBag) {
    throw httpError(
      400,
      `A carton tem holds more than a bag: this tem holds ${declared} pcs, ` +
        `so it is a bag tem. Scan it at the bag door, and scan the carton tem here.`,
      'NOT_A_CARTON'
    );
  }
  const size = type === BAG_TYPE_BIG_BOX ? declared : standardSize;

  const found = await findScannedLabel(labelId);
  if (found) throw alreadyScanned(tem, labelId, found);

  try {
    await withActor(account.id, async (client) => {
      await refuseLabelScannedElsewhere(client, tem, labelId);
      const { rows: [row] } = await client.query(
        `INSERT INTO production_output_cartons (
           site_id, org_unit_id, shift_instance_id,
           product_code, batch, declared_quantity, uom_code,
           bag_size, expected_bags, warehouse_code,
           label_id, label_raw, opened_by_account_id, employee_id, bag_type
         ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15)
         RETURNING id`,
        [
          shift.siteId,
          shift.orgUnitId,
          shift.shiftInstanceId,
          tem.productCode,
          tem.batch,
          declared,
          tem.unit ?? DEFAULT_UOM,
          size,
          type === BAG_TYPE_BIG_BOX ? 1 : expectedBagsFor(declared, size),
          tem.warehouse ?? null,
          labelId,
          tem.raw,
          account.id,
          employeeId,
          type
        ]
      );
      return row.id;
    });
  } catch (error) {
    if (isUniqueViolation(error)) {
      const raced = await findScannedLabel(labelId);
      if (raced) throw alreadyScanned(tem, labelId, raced);
    }
    throw error;
  }

  const outputs = await listOutputs(shift);
  const carton = outputs.cartons.find(
    (candidate) => candidate.labelId === labelId && candidate.status !== 'cancelled'
  ) ?? null;
  return { ...outputs, carton };
}

// The open carton a bag belongs to: the one the caller named, when it named
// one, otherwise the oldest open carton of this mã and lô in the shift.
async function resolveCarton({ shift, tem, cartonId, employeeId }) {
  if (cartonId !== undefined && cartonId !== null && cartonId !== '') {
    if (parseId(cartonId) === null) throw httpError(400, 'cartonId must be a valid carton id', 'CARTON_INVALID');
    const { rows } = await getPool().query(
      `SELECT ${CARTON_COLUMNS} FROM ${CARTON_FROM}
        WHERE c.id = $1 AND c.shift_instance_id = $2`,
      [cartonId, shift.shiftInstanceId]
    );
    const carton = rows[0] ? toCarton(rows[0]) : null;
    if (!carton) throw httpError(404, 'Carton not found in this shift', 'CARTON_NOT_FOUND');
    if (carton.status === 'cancelled') {
      throw httpError(409, CARTON_CANCELLED_MESSAGE, 'CARTON_CANCELLED');
    }
    // A bag fills its own person's carton (ADR-0071): a named carton is
    // verified, never trusted, and a colleague's box — or one stored before
    // output was credited to anybody — is refused.
    if (String(carton.employeeId) !== String(employeeId)) {
      throw httpError(
        409,
        'This carton is credited to another Employee; a bag fills the scanner\'s own carton',
        'CARTON_OF_ANOTHER_EMPLOYEE'
      );
    }
    if (carton.status === 'complete') {
      throw httpError(
        409,
        `This carton is complete: ${carton.scannedBags} of ${carton.expectedBags} bags`,
        'CARTON_COMPLETE'
      );
    }
    if (carton.productCode !== tem.productCode || carton.batch !== tem.batch) {
      throw httpError(
        409,
        `This bag is ${tem.productCode} batch ${tem.batch}; the carton holds ${carton.productCode} batch ${carton.batch}`,
        'BAG_MISMATCH'
      );
    }
    return carton;
  }

  const { rows } = await getPool().query(
    `SELECT ${CARTON_COLUMNS} FROM ${CARTON_FROM}
      WHERE c.shift_instance_id = $1
        AND c.product_code = $2
        AND c.batch = $3
        AND c.status = 'open'
        AND c.cancelled_at IS NULL
        AND c.employee_id = $4
      ORDER BY c.opened_at, c.id
      LIMIT 1`,
    [shift.shiftInstanceId, tem.productCode, tem.batch, employeeId]
  );
  if (!rows[0]) {
    throw httpError(
      409,
      `You have no open carton in this shift holding ${tem.productCode} batch ${tem.batch}. Scan your carton tem first.`,
      'NO_OPEN_CARTON_FOR_EMPLOYEE'
    );
  }
  return toCarton(rows[0]);
}

// Scans one bag into the carton it belongs to, and completes that carton on the
// scan that fills it.
async function scanBag({ shift, account, employeeId, tem, labelId, cartonId }) {
  requireEmployee(employeeId);
  const quantity = requireQuantity(tem.quantity, 'The bag quantity');

  // The duplicate is asked first: a tem already stored must be refused as
  // itself, even when the carton it belongs to has since been filled — "no open
  // carton" or "carton complete" would be true and would not tell the person
  // holding the bag what actually happened to it.
  const found = await findScannedLabel(labelId);
  if (found) throw alreadyScanned(tem, labelId, found);

  const carton = await resolveCarton({ shift, tem, cartonId, employeeId });

  // A big box's one bag is the whole carton: any other quantity is not it,
  // smaller (a standard bag) or larger (another carton).
  if (carton.bagType === BAG_TYPE_BIG_BOX && quantity !== carton.declaredQuantity) {
    throw httpError(
      409,
      `This is a big box: its bag holds ${carton.declaredQuantity} pcs, this tem says ${quantity}`,
      'BIG_BOX_BAG_MISMATCH'
    );
  }

  if (quantity > carton.bagSize) {
    throw httpError(
      409,
      `This tem holds ${quantity} ${tem.unit ?? DEFAULT_UOM}; a bag of this carton holds ${carton.bagSize}. ` +
        'A carton tem opens a new carton instead of filling one.',
      'NOT_A_BAG'
    );
  }

  try {
    await withActor(account.id, async (client) => {
      await refuseLabelScannedElsewhere(client, tem, labelId);
      await client.query(
        `INSERT INTO production_output_bags (
           carton_id, shift_instance_id, product_code, batch, quantity,
           uom_code, label_id, label_raw, scanned_by_account_id, employee_id
         ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
        [
          carton.id,
          shift.shiftInstanceId,
          tem.productCode,
          tem.batch,
          quantity,
          tem.unit ?? DEFAULT_UOM,
          labelId,
          tem.raw,
          account.id,
          employeeId
        ]
      );

      // One statement moves the count and, on the bag that fills the box, the
      // state with it. The guard is in the WHERE clause so two simultaneous
      // scans cannot both be the last bag.
      const { rowCount } = await client.query(
        `UPDATE production_output_cartons
            SET scanned_bags = scanned_bags + 1,
                status = CASE WHEN scanned_bags + 1 >= expected_bags THEN 'complete' ELSE 'open' END,
                completed_at = CASE WHEN scanned_bags + 1 >= expected_bags THEN now() ELSE NULL END
          WHERE id = $1 AND status = 'open' AND scanned_bags < expected_bags`,
        [carton.id]
      );
      if (rowCount === 0) {
        // The guard failed because the carton changed under this scan: say how.
        const { rows: [now] } = await client.query(
          'SELECT status, scanned_bags, expected_bags FROM production_output_cartons WHERE id = $1',
          [carton.id]
        );
        if (now && now.status === 'cancelled') {
          throw httpError(409, CARTON_CANCELLED_MESSAGE, 'CARTON_CANCELLED');
        }
        throw httpError(
          409,
          `This carton is complete: ${now?.scanned_bags ?? carton.scannedBags} of ${now?.expected_bags ?? carton.expectedBags} bags`,
          'CARTON_COMPLETE'
        );
      }
    });
  } catch (error) {
    if (isUniqueViolation(error)) {
      const raced = await findScannedLabel(labelId);
      if (raced) throw alreadyScanned(tem, labelId, raced);
    }
    throw error;
  }

  const outputs = await listOutputs(shift);
  const scanned = outputs.cartons.find((candidate) => String(candidate.id) === String(carton.id)) ?? null;
  return {
    ...outputs,
    carton: scanned,
    cartonId: carton.id,
    cartonComplete: scanned !== null && scanned.status === 'complete'
  };
}

// Cancels a carton scanned by mistake and every bag in it, keeping the rows as
// history. The carton is locked first, so two cancellations (or a cancellation
// and the scan that fills it) cannot interleave.
async function cancelCarton({ shift, account, cartonId, reason }) {
  if (parseId(cartonId) === null) throw httpError(400, 'cartonId must be a valid carton id', 'CARTON_INVALID');

  await withActor(account.id, async (client) => {
    const { rows } = await client.query(
      `SELECT c.id, c.status, c.cancelled_at, canceller.display_name AS cancelled_by_display_name
         FROM production_output_cartons c
         LEFT JOIN app_users canceller ON canceller.id = c.cancelled_by_account_id
        WHERE c.id = $1 AND c.shift_instance_id = $2
          FOR UPDATE OF c`,
      [cartonId, shift.shiftInstanceId]
    );
    const carton = rows[0];
    if (!carton) throw httpError(404, 'Carton not found in this shift', 'CARTON_NOT_FOUND');
    if (carton.status === 'cancelled') {
      const who = carton.cancelled_by_display_name ?? 'another account';
      throw httpError(
        409,
        `This carton was already cancelled by ${who} at ${new Date(carton.cancelled_at).toISOString()}`,
        'CARTON_ALREADY_CANCELLED'
      );
    }

    await client.query(
      `UPDATE production_output_cartons
          SET status = 'cancelled', cancelled_at = now(),
              cancelled_by_account_id = $2, cancel_reason = $3
        WHERE id = $1`,
      [cartonId, account.id, reason]
    );
    await client.query(
      `UPDATE production_output_bags
          SET cancelled_at = now(), cancelled_by_account_id = $2, cancel_reason = $3
        WHERE carton_id = $1`,
      [cartonId, account.id, reason]
    );
  });

  return listOutputs(shift);
}

// ---------------------------------------------------------------------------
// The per-person reads (ADR-0071): "mine" and the supervisor's summary.
// ---------------------------------------------------------------------------

// The Site-local calendar day: `plant_date` converts in the Site's own time
// zone, the same function the Section board's day uses.
async function plantToday(section) {
  const { rows } = await getPool().query(
    `SELECT to_char(plant_date($1, now()), 'YYYY-MM-DD') AS today`,
    [section.id]
  );
  return rows[0].today;
}

// The shift instance covering this moment at the Section, whatever its
// production date: a night shift that started yesterday is still the running
// one after midnight.
async function findRunningShift(section) {
  const { rows } = await getPool().query(
    `SELECT ${SHIFT_COLUMNS} FROM ${SHIFT_FROM}
      WHERE si.org_unit_id = $1
        AND si.starts_at <= now() AND now() < si.ends_at
        AND si.status <> 'cancelled'
      ORDER BY si.starts_at DESC, si.id DESC
      LIMIT 1`,
    [section.id]
  );
  return rows[0] ? toShift(rows[0]) : null;
}

async function listShiftsOfDay(section, date) {
  const { rows } = await getPool().query(
    `SELECT ${SHIFT_COLUMNS} FROM ${SHIFT_FROM}
      WHERE si.org_unit_id = $1 AND si.production_date = $2::date
      ORDER BY si.starts_at, si.id`,
    [section.id, date]
  );
  return rows.map(toShift);
}

// The day a read is about: the caller's date, else the running shift's own
// production date (so the night shift of yesterday is today's), else the
// Site's today. The running shift is named only when it belongs to the day
// asked for: a past or future day has no running shift, so a scan is never
// written to a shift the viewed day does not show.
async function resolveDay(section, date) {
  const found = await findRunningShift(section);
  if (date) {
    // productionDate is a YYYY-MM-DD string (to_char in SHIFT_COLUMNS), as is date.
    return { date, running: found && found.productionDate === date ? found : null };
  }
  return { date: found ? found.productionDate : await plantToday(section), running: found };
}

// The one plant-date expression of this Module: the Org Unit an Employee works
// at, as SQL. `alias` names an `employees` row in the surrounding query and
// `atParam` the placeholder (`'$2'`) carrying the instant (null = now()). The
// Assignment in force on the day at the Site of the Org Unit it points at wins
// (newest first), else the Employee's default Org Unit.
function inForceOrgUnitSql(alias, atParam) {
  return `COALESCE(
                (SELECT ea.org_unit_id
                   FROM employee_assignments ea
                   JOIN org_units aou ON aou.id = ea.org_unit_id
                   JOIN sites s ON s.id = aou.site_id
                  WHERE ea.employee_id = ${alias}.id
                    AND ea.effective_from <= (COALESCE(${atParam}::timestamptz, now()) AT TIME ZONE s.timezone)::date
                    AND (ea.effective_to IS NULL
                         OR ea.effective_to > (COALESCE(${atParam}::timestamptz, now()) AT TIME ZONE s.timezone)::date)
                  ORDER BY ea.effective_from DESC, ea.id DESC
                  LIMIT 1),
                ${alias}.default_org_unit_id
              )`;
}

// The Org Unit an Employee works at on the plant's day ({ id, code, name,
// siteId }, id as text), or null when they have neither an Assignment in force
// nor a default. What a read's reach is asked about (ADR-0072).
async function workOrgUnitOf(employeeId, { at = null } = {}) {
  if (parseId(employeeId) === null) return null;
  const { rows } = await getPool().query(
    `SELECT ou.id::text AS id, ou.code, ou.name, ou.site_id::text AS site_id
       FROM employees e
       JOIN org_units ou ON ou.id = ${inForceOrgUnitSql('e', '$2')}
      WHERE e.id = $1`,
    [employeeId, at]
  );
  const row = rows[0];
  return row ? { id: row.id, code: row.code, name: row.name, siteId: row.site_id } : null;
}

// The Section an Employee works at: the Assignment in force today, else the
// default Org Unit, then up the tree to the nearest Section. Null when the
// Employee names no Org Unit or none of its ancestors is a Section.
//
// "Today" is the day at the Site of the Org Unit the Assignment points at
// (`sites.timezone`), not the database session's: the pool runs in UTC, so
// the session's date lags the plant's by up to seven hours each morning. `at`
// is a test seam for the instant being asked about; null means now(). Two
// Assignments at Sites in different timezones can both be in force at one
// instant; the newest wins (`effective_from DESC, id DESC`).
async function findSectionOfEmployee(employeeId, { at = null } = {}) {
  const { rows } = await getPool().query(
    `WITH RECURSIVE start AS (
       SELECT ${inForceOrgUnitSql('e', '$2')} AS org_unit_id
         FROM employees e WHERE e.id = $1
     ), walk AS (
       SELECT ou.id, ou.parent_id, ou.unit_type, 0 AS depth
         FROM org_units ou JOIN start ON ou.id = start.org_unit_id
       UNION ALL
       SELECT p.id, p.parent_id, p.unit_type, walk.depth + 1
         FROM org_units p JOIN walk ON p.id = walk.parent_id
        WHERE walk.unit_type <> 'section'
     )
     SELECT id FROM walk WHERE unit_type = 'section' ORDER BY depth LIMIT 1`,
    [employeeId, at]
  );
  return rows[0] ? findSection(rows[0].id) : null;
}

function dayFilter(date, shiftInstanceId, params) {
  if (shiftInstanceId) {
    params.push(shiftInstanceId);
    return `si.id = $${params.length}`;
  }
  params.push(date);
  return `si.production_date = $${params.length}::date`;
}

// One person's day at a Section: their cartons, and the totals counted from
// their own cartons and bags only.
async function listMine({ section, employee, date, running, shifts }) {
  const params = [section.id, employee.id, date];
  const { rows: cartonRows } = await getPool().query(
    `SELECT ${CARTON_COLUMNS}
       FROM ${CARTON_FROM}
       JOIN shift_instances si ON si.id = c.shift_instance_id
      WHERE si.org_unit_id = $1 AND c.employee_id = $2 AND si.production_date = $3::date
      ORDER BY c.opened_at, c.id`,
    params
  );
  const cartons = cartonRows.map((row) => {
    const carton = toCarton(row);
    delete carton.bags;
    return carton;
  });

  const { rows: [bagTotals] } = await getPool().query(
    `SELECT count(*) AS bags, COALESCE(SUM(b.quantity), 0) AS pcs
       FROM production_output_bags b
       JOIN shift_instances si ON si.id = b.shift_instance_id
      WHERE si.org_unit_id = $1 AND b.employee_id = $2 AND si.production_date = $3::date
        AND b.cancelled_at IS NULL`,
    params
  );

  return {
    date,
    section: { id: section.id, code: section.code, name: section.name },
    employee: { id: employee.id, displayName: employee.displayName },
    shift: running,
    shifts,
    cartons,
    totals: { cartons: cartons.filter((carton) => carton.status !== 'cancelled').length, bags: Number(bagTotals.bags), pcs: Number(bagTotals.pcs) }
  };
}

// One row per credited Employee for the Section's day (or one shift), and the
// rows nobody is credited for counted apart. With `reachableOrgUnitIds` (a Set
// of text Org Unit ids) only Employees whose work Org Unit is in the set stay,
// one with no work Org Unit goes, and `unattributed` is null: it names nobody, so
// it is the Section's number, not a restricted reader's (ADR-0072).
async function summariseByEmployee({ section, date, shiftInstanceId, reachableOrgUnitIds = null }) {
  const params = [section.id];
  const where = dayFilter(date, shiftInstanceId, params);

  const { rows: cartonRows } = await getPool().query(
    `SELECT c.employee_id, count(*) AS cartons
       FROM production_output_cartons c
       JOIN shift_instances si ON si.id = c.shift_instance_id
      WHERE si.org_unit_id = $1 AND ${where} AND c.cancelled_at IS NULL
      GROUP BY c.employee_id`,
    params
  );
  const { rows: bagRows } = await getPool().query(
    `SELECT b.employee_id, count(*) AS bags, COALESCE(SUM(b.quantity), 0) AS pcs
       FROM production_output_bags b
       JOIN shift_instances si ON si.id = b.shift_instance_id
      WHERE si.org_unit_id = $1 AND ${where} AND b.cancelled_at IS NULL
      GROUP BY b.employee_id`,
    params
  );

  const byEmployee = new Map();
  const unattributed = { cartons: 0, bags: 0, pcs: 0 };
  const entry = (employeeId) => {
    if (employeeId === null) return unattributed;
    const key = String(employeeId);
    if (!byEmployee.has(key)) {
      byEmployee.set(key, { employeeId: key, employeeName: null, cartons: 0, bags: 0, pcs: 0 });
    }
    return byEmployee.get(key);
  };
  for (const row of cartonRows) entry(row.employee_id).cartons = Number(row.cartons);
  for (const row of bagRows) {
    const target = entry(row.employee_id);
    target.bags = Number(row.bags);
    target.pcs = Number(row.pcs);
  }

  const restricted = reachableOrgUnitIds instanceof Set;
  if (byEmployee.size > 0) {
    const { rows: names } = await getPool().query(
      `SELECT e.id, e.display_name, ${inForceOrgUnitSql('e', 'NULL')}::text AS work_org_unit_id
         FROM employees e WHERE e.id = ANY($1::bigint[])`,
      [[...byEmployee.keys()]]
    );
    for (const row of names) {
      const target = byEmployee.get(String(row.id));
      target.employeeName = row.display_name;
      target.workOrgUnitId = row.work_org_unit_id;
    }
  }
  if (restricted) {
    for (const [key, row] of byEmployee) {
      if (!row.workOrgUnitId || !reachableOrgUnitIds.has(row.workOrgUnitId)) byEmployee.delete(key);
    }
  }
  for (const row of byEmployee.values()) delete row.workOrgUnitId;

  const rows = [...byEmployee.values()].sort(
    (a, b) => (a.employeeName ?? '').localeCompare(b.employeeName ?? '', 'vi') || Number(a.employeeId) - Number(b.employeeId)
  );
  return { date, rows, unattributed: restricted ? null : unattributed };
}

// RFC 4180 quoting, plus a leading apostrophe on a cell a spreadsheet would
// read as a formula (= + - @) — a name is typed by people, and payroll opens
// this in Excel.
function csvCell(value) {
  let text = value === null || value === undefined ? '' : String(value);
  if (/^[=+\-@\t\r]/.test(text) && typeof value === 'string') text = `'${text}`;
  return /[",\r\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}

function summaryCsv(rows) {
  const header = ['employeeId', 'employeeName', 'cartons', 'bags', 'pcs'];
  const lines = rows.map((row) => header.map((key) => csvCell(row[key])).join(','));
  return `${[header.join(','), ...lines].join('\r\n')}\r\n`;
}

module.exports = {
  plantToday,
  findRunningShift,
  listShiftsOfDay,
  resolveDay,
  findSectionOfEmployee,
  workOrgUnitOf,
  listMine,
  summariseByEmployee,
  summaryCsv,
  csvCell,
  DEFAULT_BAG_SIZE,
  DEFAULT_UOM,
  findSection,
  findShiftInstance,
  requireSection,
  requireShiftOfSection,
  expectedBagsFor,
  requireQuantity,
  listOutputs,
  openCarton,
  scanBag,
  cancelCarton,
  findScannedLabel
};
