#!/usr/bin/env node
/*
 * One-off load of new Employees from a roster CSV, through the app's own
 * services (people/directory.js createEmployee + createAssignment), never raw
 * INSERTs into employees / employee_assignments.
 *
 *   node scripts/import-roster.js <csv-path> [--apply] [--actor-account-id N]
 *
 * Default is a dry run that writes nothing. `--apply` first runs the roster
 * reference data (departments and job roles) from
 * migrations/1804800000000_roster-departments-and-job-roles.js in one
 * transaction — the identical, insert-if-absent statements the migration runs
 * — then loads the rows. An employee_no that already exists is skipped and
 * never updated; the one exception is an existing Employee with no assignment
 * at all (an earlier run died between the two writes), which is completed.
 * A refused row (see lib/roster-import.js validateRow) is reported, never
 * written. Names are loaded exactly as delivered.
 *
 * The CSV holds personal data and is never committed. Actor: the Account
 * given by --actor-account-id, else none (the audit columns stay NULL, which
 * withActor and the audit triggers accept). Exit code 1 if any row was refused
 * or failed. Scripts live outside src/, so the Module-boundary lint does not
 * apply to the require of src/modules/people/directory.js below.
 */

const fs = require('node:fs');
require('dotenv').config();

const { getPool, closePool, withActor } = require('../src/platform/db');
const directory = require('../src/modules/people/directory');
const reference = require('../migrations/1804800000000_roster-departments-and-job-roles');
const { parseCsv, missingColumns, validateRow, COLUMNS } = require('./lib/roster-import');

async function resolveUnit(pool, name) {
  const { rows } = await pool.query(
    `SELECT o.id FROM org_units o JOIN sites s ON s.id = o.site_id
      WHERE s.code = $1 AND o.unit_type = 'department' AND o.name = $2 ORDER BY o.id`,
    [reference.SITE_CODE, name]
  );
  return rows.map((r) => r.id);
}

async function resolveRole(pool, code) {
  const { rows } = await pool.query('SELECT id FROM job_roles WHERE code = $1', [code]);
  return rows.map((r) => r.id);
}

async function run({ csvText, apply = false, actorAccountId = null }) {
  const pool = getPool();
  const missing = missingColumns(csvText);
  if (missing.length > 0) throw new Error(`CSV header is missing: ${missing.join(', ')}`);

  if (actorAccountId != null) {
    const { rowCount } = await pool.query('SELECT 1 FROM app_users WHERE id = $1', [actorAccountId]);
    if (rowCount === 0) throw new Error(`--actor-account-id ${actorAccountId} is not an Account`);
  }
  const actorId = actorAccountId ?? null;

  if (apply) {
    await withActor(null, async (client) => {
      for (const { text, values } of reference.referenceDataStatements()) {
        await client.query(text, values);
      }
    });
  }

  const plannedUnits = new Set(reference.DEPARTMENTS.map((d) => d.name));
  const plannedRoles = new Set(reference.JOB_ROLES.map((r) => r.code));
  const seen = new Set();
  const results = [];

  for (const row of parseCsv(csvText)) {
    const result = { row, status: '', reason: '' };
    results.push(result);
    const set = (status, reason = '') => { result.status = status; result.reason = reason; };

    const problems = validateRow(row);
    if (row.employee_no && seen.has(row.employee_no)) problems.push('employee_no appears twice in the CSV');
    seen.add(row.employee_no);
    if (problems.length > 0) { set('refused', problems.join('; ')); continue; }

    try {
      const unitIds = await resolveUnit(pool, row.org_unit);
      const roleIds = await resolveRole(pool, row.job_role);
      const notes = [];
      if (unitIds.length > 1) { set('failed', `org unit "${row.org_unit}" is ambiguous (${unitIds.length} departments)`); continue; }
      if (unitIds.length === 0) {
        if (apply || !plannedUnits.has(row.org_unit)) { set('failed', `org unit "${row.org_unit}" not found`); continue; }
        notes.push('org unit would be created by reference data');
      }
      if (roleIds.length === 0) {
        if (apply || !plannedRoles.has(row.job_role)) { set('failed', `job role "${row.job_role}" not found`); continue; }
        notes.push('job role would be created by reference data');
      }

      const { rows: [existing] } = await pool.query(
        `SELECT e.id, (SELECT count(*) FROM employee_assignments a WHERE a.employee_id = e.id)::int AS assignments
           FROM employees e WHERE e.employee_no = $1`,
        [row.employee_no]
      );
      if (existing && existing.assignments > 0) { set('skipped', 'employee_no already exists'); continue; }

      if (!apply) {
        set('would-create', existing ? ['existing Employee has no assignment; would assign', ...notes].join('; ') : notes.join('; '));
        continue;
      }

      let employeeId;
      let created = false;
      if (existing) {
        employeeId = existing.id;
      } else {
        const employee = await directory.createEmployee({
          employeeNo: row.employee_no,
          firstName: row.first_name,
          lastName: row.last_name,
          hiredOn: row.hired_on || null,
          employmentType: row.employment_type
        }, actorId);
        employeeId = employee.id;
        created = true;
      }
      try {
        await directory.createAssignment(employeeId, {
          orgUnitId: unitIds[0],
          jobRoleId: roleIds[0],
          effectiveFrom: row.effective_from
        }, actorId);
      } catch (error) {
        set('failed', `${row.employee_no}: Employee ${created ? 'created' : 'exists'} but assignment failed: ${error.message}`);
        continue;
      }
      set(created ? 'created' : 'assigned', created ? '' : 'completed a missing assignment');
    } catch (error) {
      set('failed', `${row.employee_no}: ${error.message}`);
    }
  }

  const count = (status) => results.filter((r) => r.status === status).length;
  const summary = apply
    ? { created: count('created'), assigned: count('assigned'), skipped: count('skipped'), refused: count('refused'), failed: count('failed') }
    : { 'would-create': count('would-create'), skipped: count('skipped'), refused: count('refused'), failed: count('failed') };
  return { results, summary, exitCode: summary.refused > 0 || summary.failed > 0 ? 1 : 0 };
}

function formatReport({ results, summary }) {
  const lines = ['employee_no | display | position | job_role | org_unit | status | reason'];
  for (const { row, status, reason } of results) {
    lines.push([row.employee_no, row.display, row.position, row.job_role, row.org_unit, status, reason].join(' | '));
  }
  lines.push(Object.entries(summary).map(([k, v]) => `${k}=${v}`).join(' '));
  return lines.join('\n');
}

async function main(argv) {
  const args = argv.slice(2);
  const apply = args.includes('--apply');
  const actorIndex = args.indexOf('--actor-account-id');
  let actorAccountId = null;
  if (actorIndex !== -1) {
    actorAccountId = Number(args[actorIndex + 1]);
    if (!Number.isInteger(actorAccountId) || actorAccountId <= 0) throw new Error('--actor-account-id needs a positive integer');
  }
  const csvPath = args.find((a, i) => !a.startsWith('--') && (actorIndex === -1 || i !== actorIndex + 1));
  if (!csvPath) throw new Error('usage: node scripts/import-roster.js <csv-path> [--apply] [--actor-account-id N]');

  const report = await run({ csvText: fs.readFileSync(csvPath, 'utf8'), apply, actorAccountId });
  if (!apply) console.log('DRY RUN: nothing was written. Pass --apply to load.');
  console.log(formatReport(report));
  return report.exitCode;
}

module.exports = { run, formatReport, COLUMNS };

if (require.main === module) {
  main(process.argv)
    .then((code) => { process.exitCode = code; })
    .catch((error) => { console.error(error.message); process.exitCode = 1; })
    .finally(() => closePool());
}
