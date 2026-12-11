/*
 * The sign-in HTTP surface (issue #268), mounted at `/api/auth` by
 * src/index.js rather than under `/api/people`: it is the door every other
 * route's bearer token comes through, not a People resource. sign-in.js owns
 * the logic; see its header for the single-refusal rule.
 *
 *   - POST /login  — {email, password} -> {token, expiresAt, account}. The
 *     only door (issue #480), throttled per client address and per email
 *     (login-throttle.js): 429 with Retry-After once a limit is reached.
 *   - POST /logout — ends the caller's own session. Idempotent.
 *   - GET  /mode   — {"password":"local"}, unauthenticated, so a client knows
 *     which sign-in form to show before it has any token.
 *   - GET  /privacy-notice — the privacy notice's facts, unauthenticated, so
 *     the sign-in screen can show them (nulls where unset).
 */

const express = require('express');
const { handleError } = require('./errors');
const { signIn, revokeSessionByToken } = require('./sign-in');
const privacyNotice = require('./privacy-notice');
const loginThrottle = require('./login-throttle');
const { clientAddress } = require('../../platform/client-address');

const router = express.Router();

router.get('/mode', (_req, res) => {
  res.json({ password: 'local' });
});

router.get('/privacy-notice', async (_req, res, next) => {
  try {
    return res.json({ notice: await privacyNotice.getNotice() });
  } catch (error) {
    return handleError(error, res, next);
  }
});

router.post('/login', async (req, res, next) => {
  try {
    const { email, password } = req.body ?? {};
    // The address, not the socket: behind the tunnel every request arrives from
    // the proxy, so `req.ip` alone would be one bucket for the whole plant.
    // platform/client-address.js is where that header is trusted, and only
    // from a peer in the configured proxy list.
    const caller = { ip: clientAddress(req), email };
    loginThrottle.begin(caller);
    const session = await signIn({ email, password });
    loginThrottle.succeeded(caller);
    return res.json(session);
  } catch (error) {
    if (error.retryAfterSeconds) res.set('Retry-After', String(error.retryAfterSeconds));
    return handleError(error, res, next);
  }
});

// The token is looked up directly rather than through `authenticate`, which
// refuses a revoked session: a second logout with the same token must still
// succeed, and only a token naming no session is a 401.
router.post('/logout', async (req, res, next) => {
  try {
    const [scheme, token] = (req.headers.authorization ?? '').split(' ');
    if (scheme !== 'Bearer' || !token) {
      return res.status(401).json({ message: 'Missing bearer token' });
    }
    if (!(await revokeSessionByToken(token))) {
      return res.status(401).json({ message: 'Invalid or expired token' });
    }
    return res.status(204).end();
  } catch (error) {
    return handleError(error, res, next);
  }
});

module.exports = router;
