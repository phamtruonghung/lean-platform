/**
 * The output declaration's two codes on every legacy role.
 *
 * **What exists before this file.** The declaration's tables (migration
 * 1805100000000) and its three routes ship before any Account holds a code for
 * them. Every other Module's retrofit ran the other way — the seed first, then
 * the routes — because the route's `requirePermission` refuses a caller whose
 * role does not carry the code, and a retrofitted write would have taken the
 * day's work off the floor. Here the feature is new: nothing can be taken away
 * from anybody, and the two codes have to exist for anyone to declare anything
 * at all. So the seed lands with the feature, on **every** legacy role, and the
 * first day the Screen opens is the first day someone can use it.
 *
 * **Why every role and not the operator alone.** The act is an operator's — the
 * person holding the tem — but the read is a Team Leader's, and the plant hands
 * both roles out differently from Site to Site: a Section's Team Leader is a Job
 * role, not an Account role (ADR-0054), and a supervisor or an engineer covers a
 * shift on a line whose operator is away. Seeding the narrow reading would have
 * put the door on a role that cannot cover the shift, and the Roles Screen is
 * where the owner narrows it afterwards without a deploy.
 *
 * **Positions, not reordering.** The two codes take positions 89 and 90, the
 * next appended ones — `permissions.js` carries the identical entries at the end
 * of `LATE_ADDITIONS`, and `roles.test.js` asserts the seeded rows and that file
 * agree, in order. Nothing already released moves.
 *
 * **Idempotent on purpose.** Every insert is `ON CONFLICT DO NOTHING`, so a
 * database where an administrator has already moved a code between Roles is
 * left as it is. No `down`: the catalogue's own rows are what the code reads,
 * and forward-only is the rule for production (ADR-0007); a local developer who
 * needs the codes gone drops the database rather than half-reversing a
 * catalogue the Roles Screen has already shown.
 *
 * Backward-compatible per ADR-0007: rows in a join table change nothing an older
 * running image reads or writes, and an older image never asks these codes.
 */

exports.shorthands = undefined;

const CODES = [
  {
    code: 'PRD_OUTPUT_DISPLAY',
    module: 'Production',
    label: 'Output declarations',
    description: "Read a shift's output declarations: its cartons and the bags scanned into them.",
    sortOrder: 89
  },
  {
    code: 'PRD_OUTPUT_CHANGE',
    module: 'Production',
    label: 'Declare output',
    description: "Open a carton and scan its bags into a shift's output declaration.",
    sortOrder: 90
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
