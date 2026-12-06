/*
 * The privacy notice for signed-in Accounts, mounted by index.js under
 * `/api/people` (the public read is in auth-routes.js).
 *
 *   - GET  /privacy-notice                  — the notice's facts.
 *   - PUT  /privacy-notice                  — ADM_ACCOUNTS_CHANGE.
 *   - GET  /privacy-notice/acknowledgement  — has the caller acknowledged the
 *     current version.
 *   - POST /privacy-notice/acknowledgement  — {version}; 409 unless it is the
 *     current one; idempotent.
 *
 * The reads and the acknowledgement stay open to an Account holding a temporary
 * password: it has to be able to see and accept the notice before anything
 * else. The PUT does not, so it sits behind the ordinary gate.
 */

const express = require('express');
const { authenticate, requireActive, allowWhilePasswordChangeRequired } = require('./middleware');
const { requirePermission } = require('./authorization');
const privacyNotice = require('./privacy-notice');
const { handleError } = require('./errors');

const router = express.Router();

const mayChangeNotice = requirePermission('ADM_ACCOUNTS_CHANGE');
const openWhileChangingPassword = [authenticate, allowWhilePasswordChangeRequired, requireActive];

router.get('/privacy-notice', ...openWhileChangingPassword, async (_req, res, next) => {
  try {
    return res.json({ notice: await privacyNotice.getNotice() });
  } catch (error) {
    return handleError(error, res, next);
  }
});

router.put('/privacy-notice', authenticate, requireActive, mayChangeNotice, async (req, res, next) => {
  try {
    return res.json({ notice: await privacyNotice.updateSettings(req.body, req.account.id) });
  } catch (error) {
    return handleError(error, res, next);
  }
});

router.get('/privacy-notice/acknowledgement', ...openWhileChangingPassword, async (req, res, next) => {
  try {
    return res.json(await privacyNotice.getAcknowledgement(req.account.id));
  } catch (error) {
    return handleError(error, res, next);
  }
});

router.post('/privacy-notice/acknowledgement', ...openWhileChangingPassword, async (req, res, next) => {
  try {
    return res.json(await privacyNotice.acknowledge(req.account.id, req.body?.version));
  } catch (error) {
    return handleError(error, res, next);
  }
});

module.exports = router;
