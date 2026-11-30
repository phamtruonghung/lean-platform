/**
 * Two Quality Roles, and the code that lets one of them write the Question
 * bank (issue #628).
 *
 * **Why the code and the Roles arrive together.** The owner asked for a
 * Quality Inspector who creates, assigns and marks an Assessment, and a
 * Quality Team Leader who may also write Questions. Until now
 * `PPL_ASSESSMENT_CHANGE` carried both "ra bai" and "tao cau hoi", so no Role
 * could hold the first and withhold the second. The fifth code,
 * `PPL_ASSESSMENT_QUESTION_CHANGE`, splits the bank from the lifecycle, and the
 * two Roles are only meaningful once it exists: the Inspector is exactly the
 * Role that holds `CHANGE` without it. Shipping the Roles first would hand an
 * Inspector the bank; shipping the code first would leave nobody to hold it
 * apart. One migration, so a database is never in either half.
 *
 * **No Account gains or loses a door.** The four Roles that hold
 * `PPL_ASSESSMENT_CHANGE` today (supervisor, engineer, manager, admin) are
 * given the new code, so they still add Questions. The Team Leader is the only
 * new holder. "Team Leader and above" stays a Role holding a code, never a rank
 * test in code.
 *
 * **Explicit Roles, not a sixth account role.** Both Roles carry
 * `legacy_role = NULL`; `app_roles_legacy_role_check` is left as it is and an
 * administrator assigns them one Account at a time through `app_user_roles`.
 * Neither holds `PPL_ASSESSMENT_SIT` or anything else: the default group
 * already brings SIT and DISPLAY.
 *
 * **Position, not reordering.** The new code takes position 88, the next
 * appended one; `permissions.js` carries the identical entry as the last of
 * `LATE_ADDITIONS`, and `roles.test.js` asserts the seeded rows and the file
 * agree. The one UPDATE rewords `PPL_ASSESSMENT_CHANGE`'s description so the
 * Roles Screen stops claiming the bank for a code that no longer carries it.
 *
 * **Idempotent on purpose.** Every insert is `ON CONFLICT DO NOTHING`, so a
 * database where an administrator has already moved a code between Roles is
 * left as it is; the UPDATE names its row and sets the same text twice.
 *
 * Forward-only per ADR-0007, and this one defines no `down`. Backward-
 * compatible: an older running image never asks the new code, and rows in the
 * join tables change nothing it reads or writes.
 */

exports.shorthands = undefined;

const QUESTION_CHANGE = {
  code: 'PPL_ASSESSMENT_QUESTION_CHANGE',
  module: 'People',
  label: 'Maintain the Question bank',
  description: 'Add, correct or retire a Question in the Question bank.',
  sortOrder: 88
};

const CHANGE_DESCRIPTION = 'Create an Assessment, assign it, allow a retake, or close one.';

const ROLES = [
  {
    code: 'ROLE_QUALITY_INSPECTOR',
    name: 'Quality Inspector',
    description: 'Creates, assigns and marks an Assessment, and reads its results.'
  },
  {
    code: 'ROLE_QUALITY_TEAM_LEADER',
    name: 'Quality Team Leader',
    description: 'Everything a Quality Inspector does, and writes the Question bank.'
  }
];

const QUALITY_ROLES = ['ROLE_QUALITY_INSPECTOR', 'ROLE_QUALITY_TEAM_LEADER'];

// (code, role) pairs so one statement says every grant.
const GRANTS = [
  ...['PPL_ASSESSMENT_DISPLAY', 'PPL_ASSESSMENT_CHANGE', 'PPL_ASSESSMENT_MARK'].flatMap((code) =>
    QUALITY_ROLES.map((role) => [code, role])
  ),
  ...[
    'ROLE_QUALITY_TEAM_LEADER',
    'ROLE_SUPERVISOR',
    'ROLE_ENGINEER',
    'ROLE_MANAGER',
    'ROLE_ADMIN'
  ].map((role) => [QUESTION_CHANGE.code, role])
];

exports.up = (pgm) => {
  pgm.sql(`
    INSERT INTO permissions (code, module, label, description, sort_order)
    VALUES (${quote(QUESTION_CHANGE.code)}, ${quote(QUESTION_CHANGE.module)}, ${quote(QUESTION_CHANGE.label)}, ${quote(QUESTION_CHANGE.description)}, ${QUESTION_CHANGE.sortOrder})
    ON CONFLICT (code) DO NOTHING
  `);

  pgm.sql(`
    UPDATE permissions SET description = ${quote(CHANGE_DESCRIPTION)}
    WHERE code = 'PPL_ASSESSMENT_CHANGE'
  `);

  pgm.sql(`
    INSERT INTO app_roles (code, name, description, is_default, legacy_role)
    VALUES ${ROLES.map((role) => `(${quote(role.code)}, ${quote(role.name)}, ${quote(role.description)}, false, NULL)`).join(', ')}
    ON CONFLICT (code) DO NOTHING
  `);

  pgm.sql(`
    INSERT INTO app_role_permissions (app_role_id, permission_code)
    SELECT r.id, granted.permission_code
    FROM (VALUES ${GRANTS.map(([code, role]) => `(${quote(code)}, ${quote(role)})`).join(', ')})
      AS granted (permission_code, role_code)
    JOIN app_roles r ON r.code = granted.role_code
    JOIN permissions p ON p.code = granted.permission_code
    ON CONFLICT (app_role_id, permission_code) DO NOTHING
  `);
};

// SQL string literal for a value this file holds itself: single quotes doubled.
function quote(value) {
  return `'${String(value).replace(/'/g, "''")}'`;
}
