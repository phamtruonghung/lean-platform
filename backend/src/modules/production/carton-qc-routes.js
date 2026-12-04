/*
 * The carton QC check over HTTP (issue #671, spec docs/specs/carton-qc-check.md).
 * Mounted by index.js under `/api/production`, so the paths below read
 * `/api/production/carton-qc/...`.
 *
 *   GET  /carton-qc/cartons?date=&shiftId=&sectionId=   the matrix     (DISPLAY)
 *   GET  /carton-qc/lookup?serial=               a carton by one scan    (DISPLAY)
 *   GET  /carton-qc/cartons/:cartonId            a carton's detail      (DISPLAY)
 *   POST /carton-qc/cartons/:cartonId/checks     confirm Đạt/Không đạt  (RECORD)
 *   POST /carton-qc/checks/:checkId/cancel       cancel a confirmation  (RECORD)
 *
 * The matrix answers `{ date, carryOver: [tile], shifts: [{ shift, cartons: [tile] }] }`
 * (tile and grouping documented on carton-qc.listMatrix); the lookup answers the
 * same body as the detail, plus `scannedBag` when the scan named a bag, 404
 * `SERIAL_NOT_FOUND` for a serial nobody printed and 409 `CARTON_CANCELLED` for a
 * cancelled carton or bag. The measurements are added by the slice after this one.
 *
 * **Who may act.** `PRD_CARTON_QC_DISPLAY` opens a read and `PRD_CARTON_QC_RECORD`
 * a write, asked as middleware. Behind the code there is NO `canAct` at a
 * Section: a Quality Inspector usually holds no Section Grant, and the spec
 * ("Scope of reach") makes Section a filter, not a gate. Nor is there a Site
 * filter: the existing output code (output-routes.js) never scopes by the
 * caller's Site — its only standing rule is the Org Unit Grant, which this
 * feature is told not to ask — so following it means the permission is the whole
 * gate, and a carton is read by id wherever it was opened.
 */

const express = require('express');
const people = require('../people');
const { getPool } = require('../../platform/db');
const carton = require('./carton-qc');
const { httpError, parseId, handleError } = require('./errors');

const router = express.Router();

const mayDisplayCartonQc = people.requirePermission('PRD_CARTON_QC_DISPLAY');
const mayRecordCartonQc = people.requirePermission('PRD_CARTON_QC_RECORD');

router.get(
  '/carton-qc/cartons',
  people.authenticate,
  people.requireActive,
  mayDisplayCartonQc,
  async (req, res, next) => {
    try {
      const { date, shiftId, sectionId } = req.query;
      res.json(await carton.listMatrix({ date, shiftId, sectionId }));
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

router.get(
  '/carton-qc/lookup',
  people.authenticate,
  people.requireActive,
  mayDisplayCartonQc,
  async (req, res, next) => {
    try {
      res.json(await carton.lookupBySerial(getPool(), req.query.serial));
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

router.get(
  '/carton-qc/cartons/:cartonId',
  people.authenticate,
  people.requireActive,
  mayDisplayCartonQc,
  async (req, res, next) => {
    try {
      res.json(await carton.getCartonDetail(getPool(), req.params.cartonId));
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

router.post(
  '/carton-qc/cartons/:cartonId/checks',
  people.authenticate,
  people.requireActive,
  mayRecordCartonQc,
  async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const row = await carton.recordCheck({
        account: req.account,
        cartonId: req.params.cartonId,
        result: body.result,
        note: body.note
      });
      res.status(201).json(row);
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

router.post(
  '/carton-qc/checks/:checkId/cancel',
  people.authenticate,
  people.requireActive,
  mayRecordCartonQc,
  async (req, res, next) => {
    try {
      const checkId = parseId(req.params.checkId);
      if (checkId === null) throw httpError(404, 'No QC check with that id was found', 'CHECK_NOT_FOUND');
      const row = await carton.cancelCheck({
        account: req.account,
        checkId,
        reason: (req.body ?? {}).reason
      });
      res.status(200).json(row);
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

module.exports = router;
