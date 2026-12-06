/*
 * The schema owner's connection, for the few fixtures that change the schema.
 *
 * The API runs as `platform_api`, which owns nothing (ADR-0072), and CI runs
 * this suite that way: `DATABASE_URL` names `platform_api` and
 * `OWNER_DATABASE_URL` names the role that ran the migrations. A fixture that
 * creates a schema, a database, a function or a trigger, sets a role, or runs a
 * migration's or the nightly job's statements again, does so through this pool
 * instead of the API's own. Everything the API does still goes through
 * `src/platform/db.js` as `platform_api`, which is the point.
 *
 * Unset, `OWNER_DATABASE_URL` is `DATABASE_URL`: a local run as the owner works
 * exactly as before.
 */

const { Pool } = require('pg');

function ownerUrl() {
  return process.env.OWNER_DATABASE_URL || process.env.DATABASE_URL;
}

function ownerPool() {
  return new Pool({ connectionString: ownerUrl(), max: 2 });
}

module.exports = { ownerUrl, ownerPool };
