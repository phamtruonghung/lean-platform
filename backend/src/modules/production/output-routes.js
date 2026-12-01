/*
 * Output declarations over HTTP (the card's "khai báo sản lượng"). Mounted by
 * index.js under `/api/production`.
 *
 * Three routes, all under the Section and the shift instance the declaration
 * belongs to:
 *
 *   GET  /sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs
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
 * Who may act: `PRD_OUTPUT_DISPLAY` opens the read and `PRD_OUTPUT_CHANGE` the
 * two writes, asked first as middleware, the same order every retrofitted
 * Module uses. Behind the code the standing is the Section's Grant — a read
 * Grant for the read, an edit Grant for the writes — because a declaration is
 * the Section's own record and `canAct` is how the Platform answers "at this
 * Org Unit" (ADR-0061). Existence before scope, the order AGENTS.md §6 fixes.
 */

const express = require('express');
const people = require('../people');
const outputs = require('./outputs');
const labels = require('./labels');
const { httpError, notFound, parseId, handleError } = require('./errors');

const router = express.Router();

const mayDisplayOutputs = people.requirePermission('PRD_OUTPUT_DISPLAY');
const mayChangeOutputs = people.requirePermission('PRD_OUTPUT_CHANGE');

const OUTSIDE_GRANTED_ORG_UNITS_CODE = 'OUTSIDE_GRANTED_ORG_UNITS';

async function requireScope(account, orgUnitId, { write }) {
  const allowed = await people.canAct({ account, orgUnitId, write });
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

// A carton's tem, scanned to open it. An optional `bagSize` overrides the 100
// pcs a bag the card settles on, for a line whose bags hold something else.
router.post(
  '/sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs',
  people.authenticate,
  people.requireActive,
  mayChangeOutputs,
  async (req, res, next) => {
    try {
      const { section, shift } = await resolveAddress(req.params);
      await requireScope(req.account, section.id, { write: true });

      const body = req.body ?? {};
      const pair = readScan(body);

      const answer = await outputs.openCarton({
        shift,
        account: req.account,
        tem: pair.tem,
        labelId: pair.labelId.id,
        bagSize: body.bagSize
      });
      res.status(201).json(answer);
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

// A bag's tem, scanned to fill one bag of the carton it belongs to. `cartonId`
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
      await requireScope(req.account, section.id, { write: true });

      const body = req.body ?? {};
      const pair = readScan(body);

      const answer = await outputs.scanBag({
        shift,
        account: req.account,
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

module.exports = router;
