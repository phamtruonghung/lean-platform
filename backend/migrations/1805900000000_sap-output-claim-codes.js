/**
 * The SAP output claim's two codes on every legacy role (issue #715, ADR-0077).
 *
 * `PRD_OUTPUT_CLAIM` lets a person read the SAP output pool and claim rows of it
 * as themselves; `PRD_OUTPUT_CLAIM_MANAGE` lets a Team Leader remove or reassign
 * a claim and read the rows nobody claimed in time. They take positions 93 and
 * 94, the next appended ones: `permissions.js` carries the identical entries at
 * the end of `LATE_ADDITIONS`, and `roles.test.js` asserts the seeded rows and
 * that file agree.
 *
 * Seeded on every legacy role, as migration 1805200000000 did for the output
 * declaration, because a Section's Team Leader is a Job role and not an Account
 * role (ADR-0054); the Org Unit Grant is what really decides who may manage, and
 * the Roles Screen narrows the codes afterwards without a deploy.
 *
 * Idempotent (`ON CONFLICT DO NOTHING`), forward-only (ADR-0007) and
 * backward-compatible: rows in a catalogue and a join table change nothing an
 * older running image reads or writes.
 */

exports.shorthands = undefined;

const CODES = [
  {
    code: 'PRD_OUTPUT_CLAIM',
    module: 'Production',
    label: 'Claim SAP output',
    description: "Read the pool of Cutting output a Team Leader declared in SAP, claim rows of it as oneself, and read one's own claimed total.",
    sortOrder: 93
  },
  {
    code: 'PRD_OUTPUT_CLAIM_MANAGE',
    module: 'Production',
    label: 'Manage SAP output claims',
    description: 'Remove or reassign a claim of SAP output, and read the rows nobody claimed in time.',
    sortOrder: 94
  }
];

// The roles that hold the legacy doors. The two explicit Quality roles are
// deliberately absent: they were seeded with exactly the codes their own
// migration names, and a Quality Inspector has no Section to declare at.
const ROLES = [
  'ROLE_STANDARD',
  'ROLE_OPERATOR',
  'ROLE_SUPERVISOR',
  'ROLE_ENGINEER',
  'ROLE_MANAGER',
  'ROLE_ADMIN'
];

exports.up = (pgm) => {
  pgm.sql(`
    INSERT INTO permissions (code, module, label, description, sort_order)
    VALUES ${CODES.map(
      (entry) =>
        `(${quote(entry.code)}, ${quote(entry.module)}, ${quote(entry.label)}, ${quote(entry.description)}, ${entry.sortOrder})`
    ).join(', ')}
    ON CONFLICT (code) DO NOTHING
  `);

  pgm.sql(`
    INSERT INTO app_role_permissions (app_role_id, permission_code)
    SELECT r.id, granted.permission_code
    FROM (VALUES ${CODES.flatMap((entry) =>
      ROLES.map((role) => `(${quote(entry.code)}, ${quote(role)})`)
    ).join(', ')}) AS granted (permission_code, role_code)
    JOIN app_roles r ON r.code = granted.role_code
    JOIN permissions p ON p.code = granted.permission_code
    ON CONFLICT (app_role_id, permission_code) DO NOTHING
  `);
};

// SQL string literal for a value this file holds itself: single quotes doubled.
function quote(value) {
  return `'${String(value).replace(/'/g, "''")}'`;
}
