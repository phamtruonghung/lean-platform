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
 * oldest open carton of the shift with that mã and lô. The caller may name the
 * carton instead — the Screen knows which box it is showing — and then the
 * match is verified rather than searched for. Two cartons of the same mã and
 * lô open at once is therefore legal and resolved by age; what is not legal is
 * a bag of another batch, a tem holding more than a bag holds (that is a
 * carton's own tem, not a bag of this one), or a twenty-first bag in a
 * twenty-bag carton.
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
  si.starts_at, si.ends_at, si.status
`;

const CARTON_COLUMNS = `
  c.id, c.site_id, c.org_unit_id, c.shift_instance_id,
  c.product_code, c.batch, c.declared_quantity, c.uom_code,
  c.bag_size, c.expected_bags, c.scanned_bags, c.status,
  c.warehouse_code, c.label_id, c.opened_at, c.completed_at,
  c.opened_by_account_id, opener.display_name AS opened_by_display_name
`;

const CARTON_FROM = `
  production_output_cartons c
  LEFT JOIN app_users opener ON opener.id = c.opened_by_account_id
`;

const BAG_COLUMNS = `
  b.id, b.carton_id, b.product_code, b.batch, b.quantity, b.uom_code,
  b.label_id, b.scanned_at, b.scanned_by_account_id,
  scanner.display_name AS scanned_by_display_name
`;

const BAG_FROM = `
  production_output_bags b
  LEFT JOIN app_users scanner ON scanner.id = b.scanned_by_account_id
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
    status: row.status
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
    expectedBags: row.expected_bags,
    scannedBags: row.scanned_bags,
    status: row.status,
    warehouseCode: row.warehouse_code,
    labelId: row.label_id,
    openedAt: row.opened_at,
    completedAt: row.completed_at,
    openedByAccountId: row.opened_by_account_id,
    openedByDisplayName: row.opened_by_display_name ?? null,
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
    scannedByDisplayName: row.scanned_by_display_name ?? null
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
    `SELECT ${SHIFT_COLUMNS} FROM shift_instances si WHERE si.id = $1`,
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

function summarise(cartons) {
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
async function findScannedLabel(labelId) {
  const { rows } = await getPool().query(
    `SELECT 'carton' AS kind, c.opened_at AS at, c.product_code, c.batch,
            to_char(si.production_date, 'YYYY-MM-DD') AS production_date
       FROM production_output_cartons c
       JOIN shift_instances si ON si.id = c.shift_instance_id
      WHERE c.label_id = $1
      UNION ALL
     SELECT 'bag' AS kind, b.scanned_at AS at, b.product_code, b.batch,
            to_char(si.production_date, 'YYYY-MM-DD') AS production_date
       FROM production_output_bags b
       JOIN shift_instances si ON si.id = b.shift_instance_id
      WHERE b.label_id = $1`,
    [labelId]
  );
  return rows[0] ?? null;
}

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

// Opens a carton from its scan: the fields payload says what is in the box, the
// identity payload says which box it is.
async function openCarton({ shift, account, tem, labelId, bagSize }) {
  const declared = requireQuantity(tem.quantity, 'The carton quantity');
  const size = bagSize === undefined || bagSize === null
    ? DEFAULT_BAG_SIZE
    : requireQuantity(bagSize, 'The bag size');

  const found = await findScannedLabel(labelId);
  if (found) throw alreadyScanned(tem, labelId, found);

  try {
    await withActor(account.id, async (client) => {
      const { rows: [row] } = await client.query(
        `INSERT INTO production_output_cartons (
           site_id, org_unit_id, shift_instance_id,
           product_code, batch, declared_quantity, uom_code,
           bag_size, expected_bags, warehouse_code,
           label_id, label_raw, opened_by_account_id
         ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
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
          expectedBagsFor(declared, size),
          tem.warehouse ?? null,
          labelId,
          tem.raw,
          account.id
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
  const carton = outputs.cartons.find((candidate) => candidate.labelId === labelId) ?? null;
  return { ...outputs, carton };
}

// The open carton a bag belongs to: the one the caller named, when it named
// one, otherwise the oldest open carton of this mã and lô in the shift.
async function resolveCarton({ shift, tem, cartonId }) {
  if (cartonId !== undefined && cartonId !== null && cartonId !== '') {
    if (parseId(cartonId) === null) throw httpError(400, 'cartonId must be a valid carton id', 'CARTON_INVALID');
    const { rows } = await getPool().query(
      `SELECT ${CARTON_COLUMNS} FROM ${CARTON_FROM}
        WHERE c.id = $1 AND c.shift_instance_id = $2`,
      [cartonId, shift.shiftInstanceId]
    );
    const carton = rows[0] ? toCarton(rows[0]) : null;
    if (!carton) throw httpError(404, 'Carton not found in this shift', 'CARTON_NOT_FOUND');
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
      ORDER BY c.opened_at, c.id
      LIMIT 1`,
    [shift.shiftInstanceId, tem.productCode, tem.batch]
  );
  if (!rows[0]) {
    throw httpError(
      409,
      `No open carton in this shift holds ${tem.productCode} batch ${tem.batch}. Scan the carton tem first.`,
      'NO_OPEN_CARTON'
    );
  }
  return toCarton(rows[0]);
}

// Scans one bag into the carton it belongs to, and completes that carton on the
// scan that fills it.
async function scanBag({ shift, account, tem, labelId, cartonId }) {
  const quantity = requireQuantity(tem.quantity, 'The bag quantity');

  // The duplicate is asked first: a tem already stored must be refused as
  // itself, even when the carton it belongs to has since been filled — "no open
  // carton" or "carton complete" would be true and would not tell the person
  // holding the bag what actually happened to it.
  const found = await findScannedLabel(labelId);
  if (found) throw alreadyScanned(tem, labelId, found);

  const carton = await resolveCarton({ shift, tem, cartonId });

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
      await client.query(
        `INSERT INTO production_output_bags (
           carton_id, shift_instance_id, product_code, batch, quantity,
           uom_code, label_id, label_raw, scanned_by_account_id
         ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
        [
          carton.id,
          shift.shiftInstanceId,
          tem.productCode,
          tem.batch,
          quantity,
          tem.unit ?? DEFAULT_UOM,
          labelId,
          tem.raw,
          account.id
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
        throw httpError(
          409,
          `This carton is complete: ${carton.scannedBags} of ${carton.expectedBags} bags`,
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

module.exports = {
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
  findScannedLabel
};
