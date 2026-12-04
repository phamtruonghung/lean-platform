/*
 * Output declarations over HTTP (the card's "khai báo sản lượng"). Mounted by
 * index.js under `/api/production`.
 *
 * The declaration's three routes sit under the Section and the shift instance
 * it belongs to; the two per-person reads below are keyed by day instead:
 *
 *   GET  /outputs/mine, GET /outputs/summary   (per person, ADR-0071 — below)
  GET  /sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs
 *   POST /sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs
 *   POST /sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs/bags
 *
 * **A write carries the scan's symbols, not its fields.** The body is
 * `{ codes: ["*mã*lô*số lượng*đơn vị*kho*", "*mô tả*serial*"] }` — the raw
 * payloads the camera read, in either order — and this file reads them with
 * labels.js. Two reasons: the label layout then has exactly one reader, on the
 * side that stores what it says, and a caller cannot pair a quantity with a
 * serial that were never printed together. A scan that produced only one of the
 * two symbols is refused `LABEL_INCOMPLETE` rather than accepted without the
 * serial that stops it being counted twice.
 *
 * **Which route is which act.** The first POST opens a carton from its tem; the
 * second fills one bag in. The Screen decides which to call from what the person
 * chose to scan — the carton's own tem at the start, a bag's tem after — and the
 * server refuses a carton tem sent to the bag route (`NOT_A_BAG`) rather than
 * quietly opening a box behind the person's back.
 *
 * Who may act: `PRD_OUTPUT_DISPLAY` opens a read and `PRD_OUTPUT_CHANGE` the two
 * writes, asked first as middleware, the same order every retrofitted Module
 * uses. Behind the code there are three rules about standing, because there are
 * three kinds of question (#646, #657):
 *
 *   - A person's OWN output — `GET /outputs/mine` and the two POSTs — by an
 *     Account linked to an Employee is scoped to where they work: a Grant at the
 *     Section, above it, or at any Org Unit inside it
 *     (`people.canActWithinOrgUnit`), whatever its `can_write`. An operator's
 *     Grant is the Area he works in and is read-only, and the credit is then
 *     always his own Employee (`resolveEmployee`), so `PRD_OUTPUT_CHANGE` is the
 *     gate on the writes, not the Platform-wide write authority (ADR-0071).
 *     An Account with NO Employee link may name any Employee, so it keeps the
 *     Section rule: `canAct` read for `mine`, `canAct` write for the writes.
 *   - A READ reaches down from the Grant (ADR-0072). A linked Account may name
 *     another Employee on `GET /outputs/mine` when that person's work Org Unit
 *     (the Assignment in force on the plant's day, else the default Org Unit)
 *     is inside one of its Grants (`resolveReadEmployee`); no level or job role
 *     widens it. The Section summary and its CSV keep their address and gate:
 *     `canAct(Section, read)` answers every row and the `unattributed` total;
 *     a Grant only INSIDE the Section answers the rows of the people it reaches,
 *     `unattributed: null` (it names nobody, so it is the Section's number) and
 *     `scope: { restricted: true, orgUnits }`; none inside is a 403. The writes
 *     are unchanged: a linked Account only ever credits its own Employee.
 *   - The shift's list, which shows colleagues' cartons, stays
 *     `canAct(Section, read)`: a Grant at the Section or above it (ADR-0061).
 *
 * Cancelling a carton is the supervisor's gate, not the operator's: a WRITE Grant
 * in the area (owner rule, 2026-12-04) — at the Section, above it, or, for an
 * Account linked to an Employee, at an Org Unit inside it. So the page can say so before the tap, `GET /outputs/mine`
 * carries one top-level boolean, `canCancelCartons`, for the Section it reports:
 * the same question the cancel route asks (`mayCancelCartons`).
 *
 * Existence before scope, the order AGENTS.md §6 fixes.
 */

const express = require('express');
const people = require('../people');
const outputs = require('./outputs');
const labels = require('./labels');
const { httpError, notFound, parseId, handleError } = require('./errors');

const router = express.Router();

const mayDisplayOutputs = people.requirePermission('PRD_OUTPUT_DISPLAY');
const mayChangeOutputs = people.requirePermission('PRD_OUTPUT_CHANGE');

// A cancellation's reason: long enough to say something, short enough to read.
const REASON_MIN = 3;
const REASON_MAX = 200;

const OUTSIDE_GRANTED_ORG_UNITS_CODE = 'OUTSIDE_GRANTED_ORG_UNITS';

async function requireScope(account, orgUnitId, { write }) {
  const allowed = await people.canAct({ account, orgUnitId, write });
  if (!allowed) {
    throw httpError(403, people.OUTSIDE_GRANTED_ORG_UNITS, OUTSIDE_GRANTED_ORG_UNITS_CODE);
  }
}

// Whether an Account may cancel a carton of a Section: a WRITE Grant in that
// area (owner rule, 2026-12-04) — at the Section, above it, or (for an Account
// linked to an Employee) at an Org Unit inside it. An unlinked Account keeps the
// Section rule (canAct write). The one place that question is asked, so the cancel
// route's refusal and the `canCancelCartons` flag on `GET /outputs/mine` cannot drift.
function mayCancelCartons(account, orgUnitId) {
  const linked = account.employeeId !== undefined && account.employeeId !== null;
  if (!linked) return people.canAct({ account, orgUnitId, write: true });
  return people.canActWithinOrgUnit({ account, orgUnitId, write: true });
}

// The scope of a person's OWN output: a Grant where they work, at the Section or
// inside it, with or without write (see the header). It applies ONLY to an
// Account linked to an Employee, because only then is the credit that Employee
// and nobody else (resolveEmployee). An unlinked Account may name any Employee
// in the request, so it keeps the Section rule exactly: canAct read for the
// read, canAct write for the writes. The decision is on `account.employeeId`,
// not the body, because this runs before resolveEmployee. Same refusal as above.
async function requireOwnOutputScope(account, orgUnitId, { write }) {
  const linked = account.employeeId !== undefined && account.employeeId !== null;
  if (!linked) return requireScope(account, orgUnitId, { write });
  const allowed = await people.canActWithinOrgUnit({ account, orgUnitId });
  if (!allowed) {
    throw httpError(403, people.OUTSIDE_GRANTED_ORG_UNITS, OUTSIDE_GRANTED_ORG_UNITS_CODE);
  }
}

// The Section and the shift instance from the address, with the two refusals
// every route shares: the Org Unit must be a Section, and the shift instance
// must be one of that Section's own.
async function resolveAddress(params) {
  const orgUnitId = parseId(params.orgUnitId);
  if (orgUnitId === null) throw httpError(400, 'orgUnitId must be a valid Org Unit id');
  const shiftInstanceId = parseId(params.shiftInstanceId);
  if (shiftInstanceId === null) {
    throw httpError(400, 'shiftInstanceId must be a valid shift instance id');
  }

  const section = await outputs.findSection(orgUnitId);
  if (!section) throw notFound('Org Unit');
  const shift = await outputs.findShiftInstance(shiftInstanceId);
  if (!shift) throw notFound('Shift instance');

  outputs.requireSection(section);
  outputs.requireShiftOfSection(shift, section);
  return { section, shift };
}

// Whose output a write is (ADR-0071). Only a linked Account is held to the
// wider own-output scope (requireOwnOutputScope); an unlinked one names the
// Employee itself, so it stays under canAct.
// The signed-in Account's own Employee link
// wins and a differing `employeeId` in the body is ignored, not refused: the
// credit can only ever be the person at the screen, and a client that sends
// both loses nothing. An Account with no link must name the Employee (the
// Screen has the person pick themselves from the Section's Employees); neither
// is `EMPLOYEE_REQUIRED`, and a named Employee that does not exist or has left
// is `EMPLOYEE_INVALID`. The Account stays on the row as the audit.
async function resolveEmployee(account, named) {
  const linked = account.employeeId !== undefined && account.employeeId !== null;
  let id = null;
  if (linked) {
    id = account.employeeId;
  } else if (named !== undefined && named !== null && named !== '') {
    id = parseId(named);
    if (id === null) throw httpError(400, 'employeeId must be a valid Employee id', 'EMPLOYEE_INVALID');
  } else {
    throw httpError(
      400,
      'This Account is not linked to an Employee: say whose output this is (employeeId)',
      'EMPLOYEE_REQUIRED'
    );
  }
  const employee = await people.findEmployee(id);
  if (!employee || !employee.isActive) {
    throw httpError(400, 'That Employee does not exist or no longer works here', 'EMPLOYEE_INVALID');
  }
  return employee;
}

// Whose day a read is about (ADR-0072). Differs from resolveEmployee only for a
// linked Account that names ANOTHER Employee: it may read that person when their
// work Org Unit on the plant's day is inside one of its Grants, and is refused
// the same way as any read outside its Org Units otherwise. An unlinked Account,
// and a linked one naming nobody or itself, are resolveEmployee exactly. Writes
// never come here: they credit the caller (ADR-0071).
async function resolveReadEmployee(account, named) {
  const linked = account.employeeId !== undefined && account.employeeId !== null;
  const names = named !== undefined && named !== null && named !== '';
  if (!linked || !names) return resolveEmployee(account, named);
  const id = parseId(named);
  if (id === null) throw httpError(400, 'employeeId must be a valid Employee id', 'EMPLOYEE_INVALID');
  if (String(id) === String(account.employeeId)) return resolveEmployee(account, named);
  const employee = await people.findEmployee(id);
  if (!employee || !employee.isActive) {
    throw httpError(400, 'That Employee does not exist or no longer works here', 'EMPLOYEE_INVALID');
  }
  const work = await outputs.workOrgUnitOf(employee.id);
  if (!work) throw httpError(403, people.OUTSIDE_GRANTED_ORG_UNITS, OUTSIDE_GRANTED_ORG_UNITS_CODE);
  await requireScope(account, work.id, { write: false });
  return employee;
}

function parseDateOnly(value) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const [year, month, day] = value.split('-').map(Number);
  const parsed = new Date(Date.UTC(year, month - 1, day));
  const valid =
    parsed.getUTCFullYear() === year && parsed.getUTCMonth() === month - 1 && parsed.getUTCDate() === day;
  return valid ? value : null;
}

function readDate(query) {
  if (query.date === undefined) return null;
  const date = parseDateOnly(query.date);
  if (date === null) throw httpError(400, 'date must be a valid YYYY-MM-DD date');
  return date;
}

// The Section a per-person read is about: the named `orgUnitId`, else the one
// the Employee works at. Existence, Section-ness, then scope.
async function resolveReadSection(account, orgUnitParam, employee) {
  let section;
  if (orgUnitParam !== undefined) {
    const orgUnitId = parseId(orgUnitParam);
    if (orgUnitId === null) throw httpError(400, 'orgUnitId must be a valid Org Unit id');
    section = await outputs.findSection(orgUnitId);
    if (!section) throw notFound('Org Unit');
  } else {
    section = employee ? await outputs.findSectionOfEmployee(employee.id) : null;
    if (!section) {
      throw httpError(400, 'No Section could be worked out for this Employee: name orgUnitId', 'SECTION_UNRESOLVED');
    }
  }
  outputs.requireSection(section);
  await requireOwnOutputScope(account, section.id, { write: false });
  return section;
}

// The two payloads a scan produced, or the 400 that names what is missing.
function readScan(body) {
  if (!Array.isArray(body.codes) || body.codes.length === 0) {
    throw httpError(400, 'codes must be the symbols the scan produced', 'LABEL_INCOMPLETE');
  }
  const pair = labels.readPair(body.codes);
  if (pair.tem === null) {
    throw httpError(
      400,
      'This scan carried no label fields: expected *mã hàng*lô*số lượng*đơn vị*kho*',
      'LABEL_INCOMPLETE'
    );
  }
  if (pair.labelId === null) {
    throw httpError(
      400,
      'This scan carried no label id: expected the second symbol *mô tả*serial*',
      'LABEL_INCOMPLETE'
    );
  }
  return pair;
}

router.get(
  '/sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs',
  people.authenticate,
  people.requireActive,
  mayDisplayOutputs,
  async (req, res, next) => {
    try {
      const { section, shift } = await resolveAddress(req.params);
      await requireScope(req.account, section.id, { write: false });
      res.json(await outputs.listOutputs(shift));
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

// The signed-in person's own day. `/outputs/mine` and `/outputs/summary` are
// literal paths under `/outputs`; nothing here is `/outputs/:id`, so no
// parameter route can swallow them, and they stay above the writes anyway.
//
//   ?date=YYYY-MM-DD    the Site-local day; default the running shift's day,
//                       else the Site's today
//   ?orgUnitId=         override the Section (default: the Employee's own)
//   ?employeeId=        an Account with no Employee link must name one; a linked
//                       Account may name a person its Grants reach (ADR-0072)
router.get(
  '/outputs/mine',
  people.authenticate,
  people.requireActive,
  mayDisplayOutputs,
  async (req, res, next) => {
    try {
      const requestedDate = readDate(req.query);
      const employee = await resolveReadEmployee(req.account, req.query.employeeId);
      const section = await resolveReadSection(req.account, req.query.orgUnitId, employee);
      const { date, running } = await outputs.resolveDay(section, requestedDate);
      const shifts = await outputs.listShiftsOfDay(section, date);
      const mine = await outputs.listMine({ section, employee, date, running, shifts });
      const canCancelCartons = Boolean(await mayCancelCartons(req.account, section.id));
      res.json({ ...mine, canCancelCartons });
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

// The supervisor's view: one row per credited Employee, the rows nobody is
// credited for counted apart, and the same numbers as CSV with `format=csv`.
router.get(
  '/outputs/summary',
  people.authenticate,
  people.requireActive,
  mayDisplayOutputs,
  async (req, res, next) => {
    try {
      const requestedDate = readDate(req.query);
      const orgUnitId = parseId(req.query.orgUnitId);
      if (orgUnitId === null) throw httpError(400, 'orgUnitId must be a valid Org Unit id');
      const section = await outputs.findSection(orgUnitId);
      if (!section) throw notFound('Org Unit');
      outputs.requireSection(section);
      // The whole Section's record for a Grant at or above it; otherwise the
      // people inside the caller's Grants, or a refusal (ADR-0072).
      let reach = null;
      let scope = { restricted: false, orgUnits: [] };
      if (!(await people.canAct({ account: req.account, orgUnitId: section.id, write: false }))) {
        const orgUnits = await people.grantedOrgUnitsWithin({ account: req.account, orgUnitId: section.id });
        if (orgUnits.length === 0) {
          throw httpError(403, people.OUTSIDE_GRANTED_ORG_UNITS, OUTSIDE_GRANTED_ORG_UNITS_CODE);
        }
        reach = await people.readReachOrgUnitIds({ account: req.account });
        scope = { restricted: true, orgUnits };
      }

      let shift = null;
      if (req.query.shiftInstanceId !== undefined) {
        const shiftInstanceId = parseId(req.query.shiftInstanceId);
        if (shiftInstanceId === null) throw httpError(400, 'shiftInstanceId must be a valid shift instance id');
        shift = await outputs.findShiftInstance(shiftInstanceId);
        if (!shift) throw notFound('Shift instance');
        outputs.requireShiftOfSection(shift, section);
      }
      if (req.query.format !== undefined && req.query.format !== 'csv' && req.query.format !== 'json') {
        throw httpError(400, 'format must be json or csv');
      }

      const { date } = shift
        ? { date: shift.productionDate }
        : await outputs.resolveDay(section, requestedDate);
      const summary = await outputs.summariseByEmployee({
        section,
        date,
        shiftInstanceId: shift ? shift.shiftInstanceId : null,
        reachableOrgUnitIds: reach
      });

      if (req.query.format === 'csv') {
        const name = `output-${section.code}-${date}.csv`.replace(/[^A-Za-z0-9._-]/g, '_');
        res.set('Content-Type', 'text/csv; charset=utf-8');
        res.set('Content-Disposition', `attachment; filename="${name}"`);
        // A byte-order mark so Excel reads the Vietnamese names as UTF-8.
        return res.send(`\uFEFF${outputs.summaryCsv(summary.rows)}`);
      }
      res.json({
        date,
        section: { id: section.id, code: section.code, name: section.name },
        shift,
        ...summary,
        scope
      });
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

// A carton's tem, scanned to open it. The two doors are disjoint by quantity:
// a tem of 100 pcs or less is a bag and is refused here (NOT_A_CARTON), the
// mirror of the bag door's NOT_A_BAG. An optional `bagSize` overrides the 100
// pcs a bag the card settles on, for a line whose bags hold something else;
// an optional `bagType` ('standard', the default, or 'big_box' — one bag holds
// the whole carton) is the operator's choice, never read off the tem.
router.post(
  '/sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs',
  people.authenticate,
  people.requireActive,
  mayChangeOutputs,
  async (req, res, next) => {
    try {
      const { section, shift } = await resolveAddress(req.params);
      await requireOwnOutputScope(req.account, section.id, { write: true });

      const body = req.body ?? {};
      const employee = await resolveEmployee(req.account, body.employeeId);
      const pair = readScan(body);

      const answer = await outputs.openCarton({
        shift,
        account: req.account,
        employeeId: employee.id,
        tem: pair.tem,
        labelId: pair.labelId.id,
        bagSize: body.bagSize,
        bagType: body.bagType
      });
      res.status(201).json(answer);
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

// A bag's tem, scanned to fill one bag of the carton it belongs to. A tem larger
// than the carton's bag is a carton and is refused (NOT_A_BAG); a big box takes
// exactly one bag of its own quantity (BIG_BOX_BAG_MISMATCH). `cartonId`
// is optional; without it the server matches the bag's mã and lô to the oldest
// open carton of the shift.
router.post(
  '/sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs/bags',
  people.authenticate,
  people.requireActive,
  mayChangeOutputs,
  async (req, res, next) => {
    try {
      const { section, shift } = await resolveAddress(req.params);
      await requireOwnOutputScope(req.account, section.id, { write: true });

      const body = req.body ?? {};
      const employee = await resolveEmployee(req.account, body.employeeId);
      const pair = readScan(body);

      const answer = await outputs.scanBag({
        shift,
        account: req.account,
        employeeId: employee.id,
        tem: pair.tem,
        labelId: pair.labelId.id,
        cartonId: body.cartonId
      });
      res.status(201).json(answer);
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

// Cancels a carton scanned by mistake, keeping it and its bags as history. The
// supervisor's gate, not the operator's own-output one: an edit Grant at the
// Section, because the person cancelling is usually not the person who scanned.
router.post(
  '/sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs/cartons/:cartonId/cancel',
  people.authenticate,
  people.requireActive,
  mayChangeOutputs,
  async (req, res, next) => {
    try {
      const { section, shift } = await resolveAddress(req.params);
      const cartonId = parseId(req.params.cartonId);
      if (cartonId === null) throw httpError(400, 'cartonId must be a valid carton id', 'CARTON_INVALID');
      if (!(await mayCancelCartons(req.account, section.id))) {
        throw httpError(403, people.OUTSIDE_GRANTED_ORG_UNITS, OUTSIDE_GRANTED_ORG_UNITS_CODE);
      }

      const reason = typeof (req.body ?? {}).reason === 'string' ? req.body.reason.trim() : '';
      if (reason.length < REASON_MIN || reason.length > REASON_MAX) {
        throw httpError(
          400,
          `reason is required: ${REASON_MIN} to ${REASON_MAX} characters`,
          'REASON_INVALID'
        );
      }

      const answer = await outputs.cancelCarton({ shift, account: req.account, cartonId, reason });
      res.status(200).json(answer);
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

module.exports = router;
// For unit tests only; the router stays the module's export.
module.exports.mayCancelCartons = mayCancelCartons;
