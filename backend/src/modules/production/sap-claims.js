/*
 * The SAP output claim service (issue #715, ADR-0077): a Team Leader declares
 * Cutting output in SAP, the Platform reads it in place (sap-source.js) and an
 * operator CLAIMS the rows that were theirs. Nothing here writes `sap.*`; what
 * the Platform stores is the pool configuration, the claims and their log.
 *
 * Time rules (the 3-Production-day window, the shift a row files under) are
 * sap-claim-time.js's; this file loads the Section's shift_instances and asks.
 * `now` comes from `clock()` so a test can move it with `setClock` rather than
 * faking timers.
 *
 * A row's key is `confirmation` + `counter`. Out-of-scope rows are not hidden
 * from the claim routes by a 404: existence first, then scope (AGENTS.md §6).
 */

const { getPool, withActor } = require('../../platform/db');
const people = require('../people');
const source = require('./sap-source');
const timeRules = require('./sap-claim-time');
const { httpError, parseId } = require('./errors');

const UNIQUE_VIOLATION = '23505';
const OUTSIDE = 'OUTSIDE_GRANTED_ORG_UNITS';
const MAX_RANGE_DAYS = 93;
// Single-row lookups by key (claim, assign) only search SAP rows declared in
// the last 21 days: the date_cet index is the only usable one on the SAP table.
// A claim window runs 3 Production days from the load day, and a load lags the
// declaration by a few days (a weekend file by up to ~4), so 21 days covers any
// claimable row with margin. Rows older than that can no longer be claimed, nor
// assigned by a Team Leader as expired.
const KEY_LOOKUP_DAYS = 21;

let clock = () => new Date();
function setClock(fn) {
  clock = fn || (() => new Date());
}

const toNumber = (value) => (value === null || value === undefined ? value : Number(value));

function dateOnly(value, what) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    throw httpError(400, `${what} must be a valid YYYY-MM-DD date`);
  }
  const [y, m, d] = value.split('-').map(Number);
  const parsed = new Date(Date.UTC(y, m - 1, d));
  if (parsed.getUTCFullYear() !== y || parsed.getUTCMonth() !== m - 1 || parsed.getUTCDate() !== d) {
    throw httpError(400, `${what} must be a valid YYYY-MM-DD date`);
  }
  return value;
}

function dateRange(query) {
  const from = dateOnly(query.from, 'from');
  const to = dateOnly(query.to, 'to');
  if (from > to) throw httpError(400, 'from must not be after to');
  const days = (Date.parse(to) - Date.parse(from)) / 86400000;
  if (days > MAX_RANGE_DAYS) throw httpError(400, `The range may span at most ${MAX_RANGE_DAYS} days`);
  return { from, to };
}

function shiftDays(date, delta) {
  return new Date(Date.parse(date) + delta * 86400000).toISOString().slice(0, 10);
}

function readKey(body) {
  const confirmation = parseId(body.confirmation);
  const counter = parseId(body.counter);
  if (confirmation === null || counter === null) {
    throw httpError(400, 'confirmation and counter must be positive whole numbers');
  }
  return { confirmation, counter };
}

// ---------------------------------------------------------------------------
// Pools
// ---------------------------------------------------------------------------

const POOL_SELECT = `
  SELECT p.id, p.site_id, p.org_unit_id, o.name AS org_unit_name, p.team_leader_employee_nos,
         p.work_centre_prefix, to_char(p.valid_from, 'YYYY-MM-DD') AS valid_from,
         to_char(p.valid_to, 'YYYY-MM-DD') AS valid_to
    FROM production_sap_pools p JOIN org_units o ON o.id = p.org_unit_id`;

function toPool(row) {
  return {
    id: row.id,
    siteId: row.site_id,
    orgUnitId: row.org_unit_id,
    orgUnitName: row.org_unit_name,
    teamLeaderEmployeeNos: row.team_leader_employee_nos,
    workCentrePrefix: row.work_centre_prefix,
    validFrom: row.valid_from,
    validTo: row.valid_to
  };
}

// A test seam: narrows which configured pools exist (null = all of them).
let poolFilter = null;
function setPoolFilter(fn) {
  poolFilter = fn || null;
}

async function allPools() {
  const { rows } = await getPool().query(`${POOL_SELECT} ORDER BY p.id`);
  const pools = rows.map(toPool);
  return poolFilter ? pools.filter(poolFilter) : pools;
}

async function findPool(id) {
  if (parseId(id) === null) return null;
  const { rows } = await getPool().query(`${POOL_SELECT} WHERE p.id = $1`, [id]);
  return rows[0] ? toPool(rows[0]) : null;
}

async function poolsWhere(account, { write }) {
  const out = [];
  for (const pool of await allPools()) {
    const allowed = write
      ? await people.canAct({ account, orgUnitId: pool.orgUnitId, write: true })
      : await people.canActWithinOrgUnit({ account, orgUnitId: pool.orgUnitId });
    if (allowed) out.push(pool);
  }
  return out;
}

async function requireWriteScope(account, orgUnitId) {
  if (!(await people.canAct({ account, orgUnitId, write: true }))) {
    throw httpError(403, people.OUTSIDE_GRANTED_ORG_UNITS, OUTSIDE);
  }
}

function readPoolBody(body) {
  const nos = body.teamLeaderEmployeeNos;
  if (!Array.isArray(nos) || nos.length === 0 || nos.some((n) => String(n).trim() === '')) {
    throw httpError(400, 'teamLeaderEmployeeNos must be a non-empty list of employee numbers');
  }
  const prefix = typeof body.workCentrePrefix === 'string' ? body.workCentrePrefix.trim() : '';
  if (prefix === '') throw httpError(400, 'workCentrePrefix is required');
  const validFrom = dateOnly(body.validFrom, 'validFrom');
  const validTo = body.validTo === undefined || body.validTo === null ? null : dateOnly(body.validTo, 'validTo');
  if (validTo !== null && validTo < validFrom) throw httpError(400, 'validTo must not be before validFrom');
  return { nos: nos.map((n) => String(n).trim()), prefix, validFrom, validTo };
}

async function sectionOf(orgUnitIdRaw) {
  const orgUnitId = parseId(orgUnitIdRaw);
  if (orgUnitId === null) throw httpError(400, 'orgUnitId must be a valid Org Unit id');
  const { rows } = await getPool().query('SELECT id, site_id, unit_type FROM org_units WHERE id = $1', [orgUnitId]);
  if (!rows[0]) throw httpError(404, 'Org Unit not found');
  if (rows[0].unit_type !== 'section') {
    throw httpError(400, `A pool is filed at a section; this Org Unit is a ${rows[0].unit_type}`, 'NOT_A_SECTION');
  }
  return rows[0];
}

async function savePool({ account, id = null, body }) {
  const fields = readPoolBody(body);
  let existing = null;
  if (id !== null) {
    existing = await findPool(id);
    if (!existing) throw httpError(404, 'Pool not found', 'POOL_NOT_FOUND');
    await requireWriteScope(account, existing.orgUnitId);
  }
  const section = await sectionOf(body.orgUnitId ?? (existing && existing.orgUnitId));
  await requireWriteScope(account, section.id);
  const savedId = await withActor(account.id, async (client) => {
    if (existing) {
      await client.query(
        `UPDATE production_sap_pools
            SET site_id = $2, org_unit_id = $3, team_leader_employee_nos = $4, work_centre_prefix = $5,
                valid_from = $6, valid_to = $7
          WHERE id = $1`,
        [id, section.site_id, section.id, fields.nos, fields.prefix, fields.validFrom, fields.validTo]
      );
      return id;
    }
    const { rows: [row] } = await client.query(
      `INSERT INTO production_sap_pools
         (site_id, org_unit_id, team_leader_employee_nos, work_centre_prefix, valid_from, valid_to)
       VALUES ($1, $2, $3, $4, $5, $6) RETURNING id`,
      [section.site_id, section.id, fields.nos, fields.prefix, fields.validFrom, fields.validTo]
    );
    return row.id;
  });
  return findPool(savedId);
}

// ---------------------------------------------------------------------------
// Rows: the SAP pool, annotated with the Platform's own facts
// ---------------------------------------------------------------------------

async function loadShiftInstances(orgUnitId, since) {
  const floor = shiftDays(timeRules.plantDate(since), -3);
  const { rows } = await getPool().query(
    `SELECT si.id, to_char(si.production_date, 'YYYY-MM-DD') AS production_date, si.starts_at, si.ends_at,
            si.status, sd.name AS shift_name
       FROM shift_instances si
       JOIN shift_definitions sd ON sd.id = si.shift_definition_id
      WHERE si.org_unit_id = $1 AND si.status <> 'cancelled' AND si.production_date >= $2::date
      ORDER BY si.starts_at`,
    [orgUnitId, floor]
  );
  return rows.map((r) => ({
    id: r.id, productionDate: r.production_date, startsAt: r.starts_at, endsAt: r.ends_at, status: r.status, name: r.shift_name
  }));
}

async function annotate(pool, rows) {
  if (rows.length === 0) return [];
  const now = clock();
  const since = new Date(Math.min(...rows.map((r) => new Date(r.loadedAt).getTime())));
  const instances = await loadShiftInstances(pool.orgUnitId, since);
  const productionDays = instances.map((si) => si.productionDate);
  return rows.map((row) => {
    const filed = timeRules.shiftInstanceFor(row.declaredAt, instances);
    return {
      confirmation: row.confirmation,
      counter: row.counter,
      workCentre: row.workCentre,
      productCode: row.productCode,
      batch: row.batch,
      quantity: row.quantity,
      qtyKg: row.qtyKg,
      declaredAt: row.declaredAt,
      shiftInstanceId: filed ? filed.id : null,
      shiftName: filed ? filed.name : null,
      productionDate: timeRules.productionDayOf(row.declaredAt, instances, productionDays),
      windowOpen: timeRules.isClaimWindowOpen({
        loadedAt: row.loadedAt, now, shiftInstances: instances, productionDays
      }),
      poolId: pool.id,
      orgUnitId: pool.orgUnitId,
      claim: null
    };
  });
}

async function liveClaimsFor(keys) {
  if (keys.length === 0) return new Map();
  const { rows } = await getPool().query(
    `SELECT c.id, c.confirmation::text AS confirmation, c.counter::text AS counter, c.employee_id,
            e.display_name, c.state
       FROM production_sap_claims c
       JOIN employees e ON e.id = c.employee_id
       JOIN unnest($1::bigint[], $2::bigint[]) AS k (confirmation, counter)
         ON c.confirmation = k.confirmation AND c.counter = k.counter
      WHERE c.state = 'live'`,
    [keys.map((k) => k.confirmation), keys.map((k) => k.counter)]
  );
  return new Map(rows.map((r) => [source.keyOf(r), {
    id: r.id, employeeId: r.employee_id, employeeName: r.display_name, state: r.state
  }]));
}

async function withClaims(rows) {
  const claims = await liveClaimsFor(rows);
  return rows.map((row) => ({ ...row, claim: claims.get(source.keyOf(row)) || null }));
}

function poolArgs(pool) {
  return {
    teamLeaderEmployeeNos: pool.teamLeaderEmployeeNos,
    workCentrePrefix: pool.workCentrePrefix,
    validFrom: pool.validFrom,
    validTo: pool.validTo
  };
}

// A Section's previous Production day: the latest production_date before the
// plant's today, else yesterday.
async function previousProductionDay(orgUnitId) {
  const today = timeRules.plantDate(clock());
  const { rows } = await getPool().query(
    `SELECT to_char(max(production_date), 'YYYY-MM-DD') AS day
       FROM shift_instances
      WHERE org_unit_id = $1 AND status <> 'cancelled' AND production_date < $2::date`,
    [orgUnitId, today]
  );
  return rows[0].day || shiftDays(today, -1);
}

async function listPool(account, { date, shiftInstanceId, workCentre }) {
  const pools = await poolsWhere(account, { write: false });
  const seen = new Set();
  const out = [];
  for (const pool of pools) {
    const day = date || (await previousProductionDay(pool.orgUnitId));
    const rows = await annotate(pool, await source.poolRows({ ...poolArgs(pool), from: day, to: day }));
    for (const row of await withClaims(rows)) {
      const key = source.keyOf(row);
      if (seen.has(key)) continue;
      if (shiftInstanceId && String(row.shiftInstanceId) !== String(shiftInstanceId)) continue;
      if (workCentre && row.workCentre !== workCentre) continue;
      seen.add(key);
      out.push(row);
    }
  }
  return out;
}

// The pool row of a key, whichever pool holds it (no scope applied), annotated.
async function findPoolRow(key) {
  for (const pool of await allPools()) {
    const sinceDate = shiftDays(timeRules.plantDate(clock()), -KEY_LOOKUP_DAYS);
    const [row] = await source.poolRowsByKeys({ ...poolArgs(pool), sinceDate, keys: [key] });
    if (row) {
      const [annotated] = await annotate(pool, [row]);
      return { pool, row: annotated };
    }
  }
  return null;
}

async function activeEmployee(id) {
  const employee = parseId(id) === null ? null : await people.findEmployee(id);
  if (!employee || !employee.isActive) {
    throw httpError(400, 'That Employee does not exist or no longer works here', 'EMPLOYEE_INVALID');
  }
  return employee;
}

// The caller's own Employee, the only credit a claim can name.
async function ownEmployee(account) {
  if (account.employeeId === undefined || account.employeeId === null) {
    throw httpError(400, 'This Account is not linked to an Employee, so it has no output to claim', 'EMPLOYEE_REQUIRED');
  }
  return activeEmployee(account.employeeId);
}

// ---------------------------------------------------------------------------
// Claims
// ---------------------------------------------------------------------------

function toClaim(row, employee) {
  return {
    id: row.id,
    confirmation: row.confirmation,
    counter: row.counter,
    employeeId: row.employee_id,
    employeeName: employee.displayName,
    state: row.state,
    poolId: row.pool_id,
    shiftInstanceId: row.shift_instance_id,
    productionDate: row.production_date,
    workCentre: row.work_centre,
    productCode: row.product_code,
    batch: row.batch,
    quantity: toNumber(row.quantity),
    declaredAt: row.declared_at,
    claimedAt: row.claimed_at
  };
}

const CLAIM_RETURNING = `id, pool_id, confirmation::text AS confirmation, counter::text AS counter, employee_id,
  state, shift_instance_id, to_char(production_date, 'YYYY-MM-DD') AS production_date, work_centre,
  product_code, batch, quantity, declared_at, claimed_at`;

// Inserts a live claim of `row` for `employee` and logs it; null when the key
// already has a live claim.
async function insertClaim(client, { account, pool, row, employee }) {
  const { rows: [inserted] } = await client.query(
    `INSERT INTO production_sap_claims
       (pool_id, confirmation, counter, employee_id, claimed_by_account_id, shift_instance_id,
        production_date, work_centre, product_code, batch, quantity, declared_at)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)
     ON CONFLICT (confirmation, counter) WHERE state = 'live' DO NOTHING
     RETURNING ${CLAIM_RETURNING}`,
    [pool.id, row.confirmation, row.counter, employee.id, account.id, row.shiftInstanceId,
      row.productionDate, row.workCentre, row.productCode, row.batch, row.quantity ?? 0, row.declaredAt]
  );
  if (!inserted) return null;
  await client.query(
    `INSERT INTO production_sap_claim_log (claim_id, action, by_account_id, from_employee_id, to_employee_id)
     VALUES ($1, 'claim', $2, NULL, $3)`,
    [inserted.id, account.id, employee.id]
  );
  return toClaim(inserted, employee);
}

function refusalFor(row) {
  if (row.shiftInstanceId === null) {
    return ['SHIFT_NOT_FILED', 'No shift of the Section covers when this row was declared'];
  }
  return null;
}

function mapUnique(error) {
  if (error && error.code === UNIQUE_VIOLATION) {
    return httpError(409, 'This row is already claimed', 'ALREADY_CLAIMED');
  }
  return error;
}

async function claim({ account, confirmation, counter }) {
  const employee = await ownEmployee(account);
  const found = await findPoolRow({ confirmation, counter });
  if (!found) throw httpError(404, 'That row is not in the SAP output pool', 'NOT_IN_POOL');
  if (!(await people.canActWithinOrgUnit({ account, orgUnitId: found.pool.orgUnitId }))) {
    throw httpError(403, people.OUTSIDE_GRANTED_ORG_UNITS, OUTSIDE);
  }
  const { row, pool } = found;
  const live = (await liveClaimsFor([row])).get(source.keyOf(row));
  if (live) throw httpError(409, 'This row is already claimed', 'ALREADY_CLAIMED');
  if (!row.windowOpen) throw httpError(409, 'The claim window of this row has closed', 'CLAIM_WINDOW_CLOSED');
  const refusal = refusalFor(row);
  if (refusal) throw httpError(409, refusal[1], refusal[0]);
  try {
    const made = await withActor(account.id, (client) => insertClaim(client, { account, pool, row, employee }));
    if (!made) throw httpError(409, 'This row is already claimed', 'ALREADY_CLAIMED');
    return made;
  } catch (error) {
    throw mapUnique(error);
  }
}

async function claimBatch({ account, batch, date }) {
  const employee = await ownEmployee(account);
  const claimed = [];
  const skipped = [];
  const pools = await poolsWhere(account, { write: false });
  const rows = [];
  const seen = new Set();
  for (const pool of pools) {
    const annotated = await annotate(pool, await source.poolRows({ ...poolArgs(pool), from: date, to: date }));
    for (const row of annotated) {
      if (row.batch !== batch || seen.has(source.keyOf(row))) continue;
      seen.add(source.keyOf(row));
      rows.push({ pool, row });
    }
  }
  const live = await liveClaimsFor(rows.map((r) => r.row));
  try {
    await withActor(account.id, async (client) => {
      for (const { pool, row } of rows) {
        const skip = (reason) => skipped.push({ confirmation: row.confirmation, counter: row.counter, reason });
        if (live.has(source.keyOf(row))) { skip('ALREADY_CLAIMED'); continue; }
        if (!row.windowOpen) { skip('CLAIM_WINDOW_CLOSED'); continue; }
        const refusal = refusalFor(row);
        if (refusal) { skip(refusal[0]); continue; }
        const made = await insertClaim(client, { account, pool, row, employee });
        if (made) claimed.push(made); else skip('ALREADY_CLAIMED');
      }
    });
  } catch (error) {
    throw mapUnique(error);
  }
  return { claimed, skipped };
}

// A claim with the Section its pool is filed at, for the manage routes.
async function findClaim(id) {
  if (parseId(id) === null) return null;
  const { rows } = await getPool().query(
    `SELECT c.id, c.state, c.employee_id, p.org_unit_id
       FROM production_sap_claims c JOIN production_sap_pools p ON p.id = c.pool_id
      WHERE c.id = $1`,
    [id]
  );
  return rows[0] || null;
}

async function manageableClaim(account, id) {
  const found = await findClaim(id);
  if (!found) throw httpError(404, 'Claim not found', 'CLAIM_NOT_FOUND');
  await requireWriteScope(account, found.org_unit_id);
  if (found.state !== 'live') throw httpError(409, 'This claim is no longer live', 'CLAIM_NOT_LIVE');
  return found;
}

async function removeClaim({ account, id }) {
  const found = await manageableClaim(account, id);
  const done = await withActor(account.id, async (client) => {
    const { rowCount } = await client.query(
      `UPDATE production_sap_claims
          SET state = 'removed', removed_at = now(), removed_by_account_id = $2
        WHERE id = $1 AND state = 'live'`,
      [id, account.id]
    );
    if (rowCount === 0) return false;
    await client.query(
      `INSERT INTO production_sap_claim_log (claim_id, action, by_account_id, from_employee_id, to_employee_id)
       VALUES ($1, 'remove', $2, $3, NULL)`,
      [id, account.id, found.employee_id]
    );
    return true;
  });
  if (!done) throw httpError(409, 'This claim is no longer live', 'CLAIM_NOT_LIVE');
  return { id, state: 'removed' };
}

async function reassignClaim({ account, id, employeeId }) {
  const found = await manageableClaim(account, id);
  const employee = await activeEmployee(employeeId);
  const updated = await withActor(account.id, async (client) => {
    const { rows: [row] } = await client.query(
      `UPDATE production_sap_claims SET employee_id = $2 WHERE id = $1 AND state = 'live'
       RETURNING ${CLAIM_RETURNING}`,
      [id, employee.id]
    );
    if (!row) return null;
    await client.query(
      `INSERT INTO production_sap_claim_log (claim_id, action, by_account_id, from_employee_id, to_employee_id)
       VALUES ($1, 'reassign', $2, $3, $4)`,
      [id, account.id, found.employee_id, employee.id]
    );
    return toClaim(row, employee);
  });
  if (!updated) throw httpError(409, 'This claim is no longer live', 'CLAIM_NOT_LIVE');
  return updated;
}

// A Team Leader gives an unclaimed row (typically an expired one) to an Employee.
async function assignRow({ account, confirmation, counter, employeeId }) {
  const found = await findPoolRow({ confirmation, counter });
  if (!found) throw httpError(404, 'That row is not in the SAP output pool', 'NOT_IN_POOL');
  await requireWriteScope(account, found.pool.orgUnitId);
  const employee = await activeEmployee(employeeId);
  const { row, pool } = found;
  if ((await liveClaimsFor([row])).has(source.keyOf(row))) {
    throw httpError(409, 'This row is already claimed', 'ALREADY_CLAIMED');
  }
  const refusal = refusalFor(row);
  if (refusal) throw httpError(409, refusal[1], refusal[0]);
  try {
    const made = await withActor(account.id, (client) => insertClaim(client, { account, pool, row, employee }));
    if (!made) throw httpError(409, 'This row is already claimed', 'ALREADY_CLAIMED');
    return made;
  } catch (error) {
    throw mapUnique(error);
  }
}

// ---------------------------------------------------------------------------
// Reads: expired, void, mine
// ---------------------------------------------------------------------------

async function listExpired(account, { from, to }) {
  const out = [];
  const seen = new Set();
  const managed = await poolsWhere(account, { write: true });
  // Nothing writable: 403 only when pools exist and this Account holds no edit
  // Grant on any of them; with no pools configured the list is simply empty.
  if (managed.length === 0 && (await allPools()).length > 0) {
    throw httpError(403, people.OUTSIDE_GRANTED_ORG_UNITS, OUTSIDE);
  }
  for (const pool of managed) {
    const rows = await annotate(pool, await source.poolRows({ ...poolArgs(pool), from, to }));
    for (const row of await withClaims(rows.filter((r) => !r.windowOpen))) {
      if (row.claim || seen.has(source.keyOf(row))) continue;
      seen.add(source.keyOf(row));
      out.push(row);
    }
  }
  return out;
}

async function listVoid(account) {
  const clauses = [];
  const params = [];
  if (account.employeeId !== undefined && account.employeeId !== null) {
    params.push(account.employeeId);
    clauses.push(`c.employee_id = $${params.length}`);
  }
  if (await people.hasPermission(account, 'PRD_OUTPUT_CLAIM_MANAGE')) {
    const orgUnitIds = [];
    for (const pool of await poolsWhere(account, { write: true })) orgUnitIds.push(pool.orgUnitId);
    if (orgUnitIds.length > 0) {
      params.push(orgUnitIds);
      clauses.push(`p.org_unit_id = ANY($${params.length}::bigint[])`);
    }
  }
  if (clauses.length === 0) return [];
  const { rows } = await getPool().query(
    `SELECT c.id, c.pool_id, c.confirmation::text AS confirmation, c.counter::text AS counter, c.employee_id,
            e.display_name, c.state, c.shift_instance_id, to_char(c.production_date, 'YYYY-MM-DD') AS production_date,
            c.work_centre, c.product_code, c.batch, c.quantity, c.declared_at, c.claimed_at
       FROM production_sap_claims c
       JOIN production_sap_pools p ON p.id = c.pool_id
       JOIN employees e ON e.id = c.employee_id
      WHERE c.state = 'live' AND (${clauses.join(' OR ')})
      ORDER BY c.declared_at, c.id`,
    params
  );
  const present = new Set();
  for (let i = 0; i < rows.length; i += 1000) {
    const chunk = rows.slice(i, i + 1000);
    for (const key of await source.existingKeys(chunk.map((r) => ({ ...r, productionDate: r.production_date })))) present.add(key);
  }
  return rows
    .filter((r) => !present.has(source.keyOf(r)))
    .map((r) => toClaim(r, { displayName: r.display_name }));
}

async function mine(account, { from, to }) {
  const employee = await ownEmployee(account);
  const { rows } = await getPool().query(
    `SELECT to_char(c.production_date, 'YYYY-MM-DD') AS production_date, c.shift_instance_id,
            sd.name AS shift_name, sum(c.quantity) AS quantity, count(*)::int AS claims
       FROM production_sap_claims c
       JOIN shift_instances si ON si.id = c.shift_instance_id
       JOIN shift_definitions sd ON sd.id = si.shift_definition_id
      WHERE c.state = 'live' AND c.employee_id = $1
        AND c.production_date BETWEEN $2::date AND $3::date
      GROUP BY c.production_date, c.shift_instance_id, sd.name, si.starts_at
      ORDER BY c.production_date, si.starts_at`,
    [employee.id, from, to]
  );
  const items = rows.map((r) => ({
    productionDate: r.production_date,
    shiftInstanceId: r.shift_instance_id,
    shiftName: r.shift_name,
    quantity: toNumber(r.quantity),
    claims: r.claims
  }));
  return {
    from,
    to,
    employeeId: employee.id,
    items,
    totalQuantity: items.reduce((sum, i) => sum + i.quantity, 0),
    totalClaims: items.reduce((sum, i) => sum + i.claims, 0)
  };
}

module.exports = {
  setClock, setPoolFilter, dateOnly, dateRange, readKey,
  allPools, poolsWhere, savePool,
  listPool, claim, claimBatch, removeClaim, reassignClaim, assignRow,
  listExpired, listVoid, mine
};
