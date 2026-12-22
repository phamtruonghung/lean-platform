/*
 * The SAP output pool's read seam over the second pool (ADR-0055, ADR-0077).
 *
 * `sap.zppfacman` lives in db `mtu` and is read in place, read-only: nothing
 * here, or anywhere in the Platform, writes to `sap.*` (the Windows loader
 * deletes and re-inserts a file's rows on a reload).
 *
 * A SAP row is identified by `confirmation` + `counter`, never by `file_name` +
 * `row_no`. The same declaration can sit in two files (a monthly file overlaps
 * the daily ones), so the pool is deduplicated on that key and carries the
 * EARLIEST `loaded_at` of the files that hold it: the claim window counts from
 * the first time the row reached the database.
 *
 * `date_cet` / `time_cet` are Europe/Berlin wall clock (DST-aware); the instant
 * is built in SQL, and every date filter here is the PLANT's date
 * (Asia/Ho_Chi_Minh). When `MTU_DATABASE_URL` is unset, or a query fails, the
 * functions throw SapUnavailableError, which the routes turn into a 503 as
 * /api/kpi does.
 */

const { isMtuConfigured, getMtuPool } = require('../../platform/mtu-db');

const SAP_UNAVAILABLE_CODE = 'sap_unavailable';
const SOURCE_TIME_ZONE = 'Europe/Berlin';
const PLANT_TIME_ZONE = 'Asia/Ho_Chi_Minh';

class SapUnavailableError extends Error {
  constructor(message, cause) {
    super(message);
    this.name = 'SapUnavailableError';
    this.status = 503;
    this.code = SAP_UNAVAILABLE_CODE;
    if (cause) this.cause = cause;
  }
}

// Whether the second pool is set up at all (cheap; no query).
function isConfigured() {
  return isMtuConfigured();
}

function isSapUnavailable(error) {
  return error instanceof SapUnavailableError;
}

async function query(sql, params) {
  if (!isMtuConfigured()) {
    throw new SapUnavailableError('The SAP output source is not set up on this deployment');
  }
  try {
    const { rows } = await getMtuPool().query(sql, params);
    return rows;
  } catch (error) {
    throw new SapUnavailableError('The SAP output source cannot be reached', error);
  }
}

function keyOf({ confirmation, counter }) {
  return `${confirmation}:${counter}`;
}

function mapPoolRow(row) {
  return {
    confirmation: row.confirmation,
    counter: row.counter,
    workCentre: row.work_center,
    productCode: row.material,
    batch: row.batch,
    quantity: row.yield,
    qtyKg: row.qty_kg,
    declaredAt: row.declared_at,
    declaredByEmployeeNo: row.employee_id,
    loadedAt: row.loaded_at
  };
}

// The pool query. $1..$6 are the pool's own; `cteFilter` narrows inside the CTE
// (so an index is usable), `outerFilter` is the exact plant-date filter.
function poolSql(cteFilter, outerFilter) {
  return `WITH deduped AS (
       SELECT DISTINCT ON (z.confirmation, z.counter)
              z.confirmation, z.counter, z.work_center, z.material, z.batch, z.yield,
              z.qty_kg, z.employee_id, f.loaded_at,
              ((z.date_cet + COALESCE(z.time_cet, TIME '00:00')) AT TIME ZONE $3) AS declared_at
         FROM sap.zppfacman z
         JOIN sap.zppfacman_file f ON f.file_name = z.file_name
        WHERE z.confirmation IS NOT NULL AND z.counter IS NOT NULL
          AND z.date_cet IS NOT NULL
          AND z.employee_id::text = ANY($1::text[])
          AND z.work_center LIKE $2 || '%'
          ${cteFilter}
        ORDER BY z.confirmation, z.counter, f.loaded_at, z.file_name
     )
     SELECT confirmation::text, counter::text, work_center, material, batch, yield, qty_kg,
            employee_id::text, loaded_at, declared_at
       FROM deduped
      WHERE (declared_at AT TIME ZONE $4)::date >= $5::date
        AND ($6::date IS NULL OR (declared_at AT TIME ZONE $4)::date <= $6::date)
        ${outerFilter}
      ORDER BY declared_at, confirmation, counter`;
}

function poolParams({ teamLeaderEmployeeNos, workCentrePrefix, validFrom, validTo }) {
  const escapedPrefix = String(workCentrePrefix).replace(/[\\%_]/g, '\\$&');
  return [teamLeaderEmployeeNos.map(String), escapedPrefix, SOURCE_TIME_ZONE, PLANT_TIME_ZONE,
    validFrom, validTo ?? null];
}

// Rows declared by the pool's Team Leaders on work centres starting with the
// prefix, whose PLANT date lies in both [validFrom, validTo] (validTo may be
// null) and [from, to] (both required: the table is large and the date_cet
// index is only usable with a bounded range).
async function poolRows({ from, to, ...pool }) {
  if (!from || !to) throw new Error('poolRows needs a bounded range (from and to)');
  const rows = await query(
    poolSql(
      `-- Index pre-filter: CET and plant dates differ by at most one day, so
          -- widen the plant range by a day each side; the exact filter is outside.
          AND z.date_cet >= GREATEST($5::date, $7::date) - 1
          AND z.date_cet <= LEAST($6::date, $8::date) + 1`,
      `AND (declared_at AT TIME ZONE $4)::date >= $7::date
        AND (declared_at AT TIME ZONE $4)::date <= $8::date`
    ),
    [...poolParams(pool), from, to]
  );
  return rows.map(mapPoolRow);
}

// The pool rows with the given keys (a claim names its row by key, not by date).
// (confirmation, counter) has no index on the real table and the sap schema is
// not ours to change, so the lookup is bounded by date_cet to use that index:
// only rows with date_cet >= sinceDate - 1 (CET vs plant date) can be found.
// keys: [{ confirmation, counter }]; sinceDate: plant date, YYYY-MM-DD.
async function poolRowsByKeys({ keys, sinceDate, ...pool }) {
  if (!sinceDate) throw new Error('poolRowsByKeys needs a sinceDate bound');
  if (keys.length === 0) return [];
  const rows = await query(
    poolSql(
      `AND z.date_cet >= $9::date - 1
          AND (z.confirmation, z.counter) IN (SELECT k.c, k.n FROM unnest($7::bigint[], $8::bigint[]) AS k (c, n))`,
      ''
    ),
    [...poolParams(pool), keys.map((k) => k.confirmation), keys.map((k) => k.counter), sinceDate]
  );
  return rows.map(mapPoolRow);
}

// Of the given keys, the ones SAP still holds (a claimed key that is missing
// here is void). Each key carries the productionDate (YYYY-MM-DD) its claim
// snapshotted; the lookup is bounded by date_cet BETWEEN min - 2 AND max + 1
// (CET vs plant date) so the date_cet index is used. A row whose date_cet lies
// outside that range is not matched.
// keys: [{ confirmation, counter, productionDate }]
async function existingKeys(keys) {
  if (keys.length === 0) return new Set();
  const dates = keys.map((k) => k.productionDate).sort();
  const rows = await query(
    `SELECT DISTINCT z.confirmation::text, z.counter::text
       FROM sap.zppfacman z
       JOIN unnest($1::bigint[], $2::bigint[]) AS k (confirmation, counter)
         ON z.confirmation = k.confirmation AND z.counter = k.counter
      WHERE z.date_cet BETWEEN $3::date - 2 AND $4::date + 1`,
    [keys.map((k) => k.confirmation), keys.map((k) => k.counter), dates[0], dates[dates.length - 1]]
  );
  return new Set(rows.map(keyOf));
}

module.exports = {
  SAP_UNAVAILABLE_CODE, SapUnavailableError, isSapUnavailable, isConfigured, keyOf, poolRows, poolRowsByKeys, existingKeys
};
