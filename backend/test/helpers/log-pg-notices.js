/*
 * Preloaded into a child `npm run migrate` (NODE_OPTIONS --require): node-pg-migrate
 * does not print the server's NOTICE messages, so this makes every pg Client
 * write them to stdout as `NOTICE: <message>`. Test-only; production code is
 * untouched.
 */

const { Client } = require('pg');

const connect = Client.prototype.connect;
Client.prototype.connect = function connectAndLogNotices(...args) {
  this.on('notice', (notice) => console.log(`NOTICE: ${notice.message}`));
  return connect.apply(this, args);
};
