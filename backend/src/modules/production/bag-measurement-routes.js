/*
 * The bag measurement over HTTP (issue #672, spec docs/specs/carton-qc-check.md).
 * Mounted by index.js under `/api/production`, so the paths below read
 * `/api/production/carton-qc/...`.
 *
 *   POST /carton-qc/measurements                  record a measurement  (RECORD)
 *   POST /carton-qc/measurements/:id/cancel       cancel a measurement  (RECORD)
 *
 *   GET  /carton-qc/measurements?from=&to=&productCode=&batch=&format=csv   (DISPLAY)
 *
 * The list: `from` / `to` are inclusive YYYY-MM-DD plant dates in the carton's
 * Site timezone, either alone is open-ended, neither is 400 DATE_RANGE_REQUIRED.
 * productCode and batch are exact matches; all filters are ANDed. CANCELLED
 * measurements are included, marked by `status`, so a review sees what was
 * withdrawn. `format=csv` answers the same rows, one line each, after one header.
 *
 * Same gate as carton-qc-routes.js and for the same reasons: the permission is
 * the whole gate, no `canAct` at a Section and no Site filter.
 */

const express = require('express');
const people = require('../people');
const measurements = require('./bag-measurements');
const { handleError, httpError } = require('./errors');

const router = express.Router();

const mayDisplayCartonQc = people.requirePermission('PRD_CARTON_QC_DISPLAY');
const mayRecordCartonQc = people.requirePermission('PRD_CARTON_QC_RECORD');

router.get(
  '/carton-qc/measurements',
  people.authenticate,
  people.requireActive,
  mayDisplayCartonQc,
  async (req, res, next) => {
    try {
      const { format } = req.query;
      if (format !== undefined && format !== 'json' && format !== 'csv') {
        throw httpError(400, 'format must be json or csv');
      }
      const rows = await measurements.listMeasurements(req.query);
      if (format === 'csv') {
        const name = `bag-measurements-${req.query.from ?? ''}-${req.query.to ?? ''}.csv`.replace(/[^A-Za-z0-9._-]/g, '_');
        res.set('Content-Type', 'text/csv; charset=utf-8');
        res.set('Content-Disposition', `attachment; filename="${name}"`);
        return res.send(`\uFEFF${measurements.measurementsCsv(rows)}`);
      }
      res.json({ rows });
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

router.post(
  '/carton-qc/measurements',
  people.authenticate,
  people.requireActive,
  mayRecordCartonQc,
  async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const row = await measurements.recordMeasurement({
        account: req.account,
        serial: body.serial,
        overlapMm: body.overlapMm,
        lengthMm: body.lengthMm,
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
  '/carton-qc/measurements/:measurementId/cancel',
  people.authenticate,
  people.requireActive,
  mayRecordCartonQc,
  async (req, res, next) => {
    try {
      const row = await measurements.cancelMeasurement({
        account: req.account,
        measurementId: req.params.measurementId,
        reason: (req.body ?? {}).reason
      });
      res.status(200).json(row);
    } catch (error) {
      handleError(error, res, next);
    }
  }
);

module.exports = router;
