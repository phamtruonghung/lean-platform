/**
 * Plant reference data for the Employee roster load: three departments on the
 * Relats Vietnam Site (code RLVN) and seven job roles.
 *
 * Provenance: the plant HR roster of 2026-11-29, an owner decision. The roster
 * names positions in Maintenance, Warehouse and Cleaning, and a Quality Team
 * Leader, that the catalogue did not yet carry. The Employees themselves are
 * not loaded here — personal data does not belong in a migration. They are
 * loaded by `scripts/import-roster.js`, through the app's own services.
 *
 * **Idempotent, and a no-op after the importer.** The importer's `--apply`
 * runs the very same statements (`referenceDataStatements()`, exported below)
 * before it loads anyone, so production may already hold these rows when this
 * migration runs. Every statement is therefore insert-if-absent: a department
 * is skipped when the Site already has that code or a department of that name
 * (there is no unique on name), a job role is `ON CONFLICT (code) DO NOTHING`.
 * Nothing is updated or deleted. On a database with no RLVN Site (a fresh dev
 * or test database) the department inserts select no row and insert nothing.
 *
 * `org_units.path` is maintained by the baseline's `org_units_compute_path`
 * BEFORE INSERT trigger, so a plain INSERT with `parent_id NULL` gets the root
 * label `n<id>`; nothing here sets it. `created_by` stays NULL — no acting
 * Account exists for a deploy step.
 *
 * Forward-only (ADR-0007): `down` throws.
 */

const SITE_CODE = 'RLVN';

const DEPARTMENTS = [
  { code: 'MAINT', name: 'Maintenance' },
  { code: 'WH', name: 'Warehouse' },
  { code: 'CLEAN', name: 'Cleaning' }
];

const JOB_ROLES = [
  { code: 'quality-team-leader', name: 'Quality Team Leader' },
  { code: 'maintenance-operator', name: 'Maintenance Operator' },
  { code: 'maintenance-team-leader', name: 'Maintenance Team Leader' },
  { code: 'warehouse-operator', name: 'Warehouse Operator' },
  { code: 'warehouse-team-leader', name: 'Warehouse Team Leader' },
  { code: 'cleaning-operator', name: 'Cleaning Operator' },
  { code: 'maintenance-warehouse-staff', name: 'Maintenance Warehouse Staff' }
];

const DEPARTMENT_SQL = `
  INSERT INTO org_units (site_id, parent_id, code, name, unit_type, sort_order, is_active, created_by)
  SELECT s.id, NULL, $1::text, $2::text, 'department', 0, TRUE, NULL
    FROM sites s
   WHERE s.code = '${SITE_CODE}'
     AND NOT EXISTS (
       SELECT 1 FROM org_units o
        WHERE o.site_id = s.id
          AND (o.code = $1::text OR (o.name = $2::text AND o.unit_type = 'department'))
     )`;

const JOB_ROLE_SQL = `
  INSERT INTO job_roles (code, name) VALUES ($1::text, $2::text)
  ON CONFLICT (code) DO NOTHING`;

function referenceDataStatements() {
  return [
    ...DEPARTMENTS.map((d) => ({ text: DEPARTMENT_SQL, values: [d.code, d.name] })),
    ...JOB_ROLES.map((r) => ({ text: JOB_ROLE_SQL, values: [r.code, r.name] }))
  ];
}

// The values are the constants above; inlined as escaped literals because
// pgm.sql takes no bind parameters.
function inline({ text, values }) {
  return text.replace(/\$(\d+)/g, (_, n) => `'${String(values[Number(n) - 1]).replace(/'/g, "''")}'`);
}

exports.shorthands = undefined;

exports.up = (pgm) => {
  for (const statement of referenceDataStatements()) {
    pgm.sql(inline(statement));
  }
};

exports.down = () => {
  throw new Error('Migrations are forward-only (ADR-0007); there is no down.');
};

exports.DEPARTMENTS = DEPARTMENTS;
exports.JOB_ROLES = JOB_ROLES;
exports.SITE_CODE = SITE_CODE;
exports.referenceDataStatements = referenceDataStatements;
