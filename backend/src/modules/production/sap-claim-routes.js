/*
 * The SAP output claim pilot over HTTP (issue #715, ADR-0077). Mounted by
 * index.js under `/api/production/sap-output`.
 *
 *   GET  /pool?date=&shiftInstanceId=&workCentre=   rows an operator may claim
 *   POST /claims            { confirmation, counter }   claim one row as oneself
 *   POST /claims/batch      { batch, date }             claim a batch's open rows
 *   POST /claims/assign     { confirmation, counter, employeeId }
 *   POST /claims/:id/remove
 *   POST /claims/:id/reassign { employeeId }
 *   GET  /expired?from=&to=  GET /void  GET /mine?from=&to=
 *   GET  /pools   POST /pools   PUT /pools/:id         (admin Screen)
 *
 * Every route runs in this order: authenticate, requirePermission, 503
 * `{ error: 'sap_unavailable' }` when the SAP source is not set up (the routes
 * that read it; `/mine`, remove and reassign read only the Platform DB), then
 * existence, then scope. A SAP query that fails later is the same 503.
 *
 * Who is credited: `POST /claims` and `/claims/batch` credit the Account's own
 * linked Employee and nobody else; an `employeeId` in the body is ignored.
 * Remove, reassign and assign are `PRD_OUTPUT_CLAIM_MANAGE` plus an edit Grant
 * on the pool's Section (a read-only Grant is a 403).
 */

const express = require('express');
const people = require('../people');
const source = require('./sap-source');
const claims = require('./sap-claims');
const { httpError, parseId, handleError } = require('./errors');

const router = express.Router();
const BASE = '/sap-output';

const mayClaim = people.requirePermission('PRD_OUTPUT_CLAIM');
const mayManage = people.requirePermission('PRD_OUTPUT_CLAIM_MANAGE');

function requireSap(req, res, next) {
  if (!source.isConfigured()) {
    return res.status(503).json({ error: source.SAP_UNAVAILABLE_CODE, message: 'The SAP output source is not set up' });
  }
  return next();
}

function fail(error, res, next) {
  if (source.isSapUnavailable(error)) {
    return res.status(503).json({ error: source.SAP_UNAVAILABLE_CODE, message: error.message });
  }
  return handleError(error, res, next);
}

const door = [people.authenticate, people.requireActive];

function route(method, path, gates, handler) {
  router[method](`${BASE}${path}`, ...door, ...gates, async (req, res, next) => {
    try {
      await handler(req, res);
    } catch (error) {
      fail(error, res, next);
    }
  });
}

route('get', '/pool', [mayClaim, requireSap], async (req, res) => {
  const { date, shiftInstanceId, workCentre } = req.query;
  if (date !== undefined) claims.dateOnly(date, 'date');
  if (shiftInstanceId !== undefined && parseId(shiftInstanceId) === null) {
    throw httpError(400, 'shiftInstanceId must be a valid shift instance id');
  }
  const rows = await claims.listPool(req.account, { date, shiftInstanceId, workCentre });
  res.json({ rows });
});

route('post', '/claims', [mayClaim, requireSap], async (req, res) => {
  const key = claims.readKey(req.body ?? {});
  res.status(201).json(await claims.claim({ account: req.account, ...key }));
});

route('post', '/claims/batch', [mayClaim, requireSap], async (req, res) => {
  const body = req.body ?? {};
  if (typeof body.batch !== 'string' || body.batch.trim() === '') throw httpError(400, 'batch is required');
  const date = claims.dateOnly(body.date, 'date');
  res.json(await claims.claimBatch({ account: req.account, batch: body.batch.trim(), date }));
});

route('post', '/claims/assign', [mayManage, requireSap], async (req, res) => {
  const body = req.body ?? {};
  const key = claims.readKey(body);
  res.status(201).json(await claims.assignRow({ account: req.account, ...key, employeeId: body.employeeId }));
});

route('post', '/claims/:id/remove', [mayManage], async (req, res) => {
  res.json(await claims.removeClaim({ account: req.account, id: parseId(req.params.id) }));
});

route('post', '/claims/:id/reassign', [mayManage], async (req, res) => {
  const body = req.body ?? {};
  res.json(await claims.reassignClaim({ account: req.account, id: parseId(req.params.id), employeeId: body.employeeId }));
});

route('get', '/expired', [mayManage, requireSap], async (req, res) => {
  res.json({ rows: await claims.listExpired(req.account, claims.dateRange(req.query)) });
});

route('get', '/void', [mayClaim, requireSap], async (req, res) => {
  res.json({ claims: await claims.listVoid(req.account) });
});

route('get', '/mine', [mayClaim], async (req, res) => {
  res.json(await claims.mine(req.account, claims.dateRange(req.query)));
});

route('get', '/pools', [mayManage], async (req, res) => {
  res.json({ pools: await claims.poolsWhere(req.account, { write: true }) });
});

route('post', '/pools', [mayManage], async (req, res) => {
  res.status(201).json(await claims.savePool({ account: req.account, body: req.body ?? {} }));
});

route('put', '/pools/:id', [mayManage], async (req, res) => {
  const id = parseId(req.params.id);
  if (id === null) throw httpError(404, 'Pool not found', 'POOL_NOT_FOUND');
  res.json(await claims.savePool({ account: req.account, id, body: req.body ?? {} }));
});

module.exports = router;
