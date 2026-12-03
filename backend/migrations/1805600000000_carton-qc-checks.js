/**
 * Carton QC: the confirmation, the bag measurement, and their two codes
 * (issue #670, slice 1 of #669; spec docs/specs/carton-qc-check.md).
 *
 * **Schema only.** Two tables and two codes. No route reads or writes them yet;
 * the slices after this one do, and they use exactly these names.
 *
 * **`production_carton_qc_checks`.** A Quality Inspector's confirmation of one
 * carton: `pass` or `fail`, with a note that must be non-blank on a `fail`. At
 * most one *live* confirmation per carton (a partial unique index on
 * `carton_id WHERE cancelled_at IS NULL`); to change it, cancel it and record
 * again.
 *
 * **`production_bag_measurements`.** The measurement sheet of one bag in a
 * carton: 2 overlap samples and 8 length samples in mm, one decimal, every one
 * present and greater than zero (spec Q5). A bag may be measured many times, so
 * there is no uniqueness; `carton_id` is stored beside `bag_id` so a carton's
 * sheets are one index read.
 *
 * **Never deleted (spec D3).** Both tables take the cancellation shape of a
 * cancelled carton (migration 1805400000000): `status`, `cancelled_at`,
 * `cancelled_by_account_id`, `cancel_reason`, present together or absent
 * together and agreeing with `status`, the reason trimmed to 3 to 200
 * characters. The row stays and is shown as cancelled.
 *
 * **Who holds the codes (spec D2).** `PRD_CARTON_QC_DISPLAY` reads the matrix,
 * the carton detail and the measurement list/CSV; `PRD_CARTON_QC_RECORD`
 * confirms a carton, records a measurement, and cancels either. Both go to
 * `ROLE_QUALITY_INSPECTOR`, `ROLE_QUALITY_TEAM_LEADER`, `ROLE_MANAGER` and
 * `ROLE_ADMIN`, and deliberately NOT to `ROLE_STANDARD` or `ROLE_OPERATOR`:
 * the check is the inspector's judgement of what the floor declared, and the
 * person who filled the carton must not be the one who confirms it. Everyone
 * else is granted it on the Roles Screen, without a deploy.
 *
 * **Positions, not reordering.** The two codes take positions 91 and 92, the
 * next appended ones: `permissions.js` carries identical entries at the end of
 * `LATE_ADDITIONS` (`sort_order` is that array's index), and `roles.test.js`
 * asserts the seeded rows and that file agree, in order.
 *
 * **Idempotent and forward-only.** Every insert of a code is
 * `ON CONFLICT DO NOTHING`, so a database where an administrator has already
 * moved a code between Roles is left as it is. Backward-compatible per ADR-0007:
 * new tables and join rows change nothing an older running image reads or
 * writes. No `down` that does real work: forward-only is the rule for
 * production, and a local developer who needs them gone drops the database
 * rather than half-reversing a catalogue the Roles Screen has already shown.
 */

exports.shorthands = undefined;

const CODES = [
  {
    code: 'PRD_CARTON_QC_DISPLAY',
    module: 'Production',
    label: 'Carton QC check',
    description: "Read the carton QC matrix, a carton's detail and the bag measurement list.",
    sortOrder: 91
  },
  {
    code: 'PRD_CARTON_QC_RECORD',
    module: 'Production',
    label: 'Record carton QC',
    description: 'Confirm a carton, record a bag measurement, and cancel either.',
    sortOrder: 92
  }
];

const ROLES = ['ROLE_QUALITY_INSPECTOR', 'ROLE_QUALITY_TEAM_LEADER', 'ROLE_MANAGER', 'ROLE_ADMIN'];

const TABLES = ['production_bag_measurements', 'production_carton_qc_checks'];

exports.up = (pgm) => {
  pgm.sql(`
    CREATE TABLE production_carton_qc_checks (
      id                      BIGINT      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      carton_id               BIGINT      NOT NULL REFERENCES production_output_cartons (id),
      result                  TEXT        NOT NULL,
      note                    TEXT,
      checked_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
      checked_by_account_id   BIGINT      NOT NULL REFERENCES app_users (id),
      status                  TEXT        NOT NULL DEFAULT 'live',
      cancelled_at            TIMESTAMPTZ,
      cancelled_by_account_id BIGINT      REFERENCES app_users (id),
      cancel_reason           TEXT,

      CONSTRAINT production_carton_qc_checks_result_check
        CHECK (result IN ('pass', 'fail')),
      CONSTRAINT production_carton_qc_checks_fail_note_check
        CHECK (result <> 'fail' OR (note IS NOT NULL AND btrim(note) <> '')),
      CONSTRAINT production_carton_qc_checks_status_check
        CHECK (status IN ('live', 'cancelled')),
      CONSTRAINT production_carton_qc_checks_cancelled_together
        CHECK ((cancelled_at IS NOT NULL) = (cancelled_by_account_id IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (cancel_reason IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (status = 'cancelled')),
      CONSTRAINT production_carton_qc_checks_cancel_reason_check
        CHECK (cancel_reason IS NULL OR char_length(btrim(cancel_reason)) BETWEEN 3 AND 200)
    )
  `);
  pgm.sql(`
    CREATE UNIQUE INDEX production_carton_qc_checks_live_unique
      ON production_carton_qc_checks (carton_id)
      WHERE cancelled_at IS NULL
  `);
  pgm.sql(`
    COMMENT ON TABLE production_carton_qc_checks IS
      'A Quality Inspector''s pass/fail confirmation of one output carton. Never deleted: cancelled with a reason. At most one live row per carton.'
  `);

  pgm.sql(`
    CREATE TABLE production_bag_measurements (
      id                      BIGINT        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      bag_id                  BIGINT        NOT NULL REFERENCES production_output_bags (id),
      carton_id               BIGINT        NOT NULL REFERENCES production_output_cartons (id),
      overlap_mm              NUMERIC(6,1)[] NOT NULL,
      length_mm               NUMERIC(7,1)[] NOT NULL,
      result                  TEXT          NOT NULL,
      note                    TEXT,
      measured_at             TIMESTAMPTZ   NOT NULL DEFAULT now(),
      measured_by_account_id  BIGINT        NOT NULL REFERENCES app_users (id),
      status                  TEXT          NOT NULL DEFAULT 'live',
      cancelled_at            TIMESTAMPTZ,
      cancelled_by_account_id BIGINT        REFERENCES app_users (id),
      cancel_reason           TEXT,

      CONSTRAINT production_bag_measurements_overlap_count_check
        CHECK (array_length(overlap_mm, 1) = 2 AND cardinality(overlap_mm) = 2),
      CONSTRAINT production_bag_measurements_length_count_check
        CHECK (array_length(length_mm, 1) = 8 AND cardinality(length_mm) = 8),
      CONSTRAINT production_bag_measurements_overlap_values_check
        CHECK (array_position(overlap_mm, NULL) IS NULL AND 0 < ALL (overlap_mm)),
      CONSTRAINT production_bag_measurements_length_values_check
        CHECK (array_position(length_mm, NULL) IS NULL AND 0 < ALL (length_mm)),
      CONSTRAINT production_bag_measurements_result_check
        CHECK (result IN ('pass', 'fail')),
      CONSTRAINT production_bag_measurements_fail_note_check
        CHECK (result <> 'fail' OR (note IS NOT NULL AND btrim(note) <> '')),
      CONSTRAINT production_bag_measurements_status_check
        CHECK (status IN ('live', 'cancelled')),
      CONSTRAINT production_bag_measurements_cancelled_together
        CHECK ((cancelled_at IS NOT NULL) = (cancelled_by_account_id IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (cancel_reason IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (status = 'cancelled')),
      CONSTRAINT production_bag_measurements_cancel_reason_check
        CHECK (cancel_reason IS NULL OR char_length(btrim(cancel_reason)) BETWEEN 3 AND 200)
    )
  `);
  pgm.sql(`
    CREATE INDEX production_bag_measurements_carton_idx
      ON production_bag_measurements (carton_id)
  `);
  pgm.sql(`
    CREATE INDEX production_bag_measurements_measured_at_idx
      ON production_bag_measurements (measured_at)
  `);
  pgm.sql(`
    COMMENT ON TABLE production_bag_measurements IS
      'One measurement sheet of a bag: 2 overlap and 8 length samples in mm. Never deleted: cancelled with a reason. A bag may be measured many times.'
  `);

  for (const table of TABLES) {
    pgm.sql(`ALTER TABLE ${table} ENABLE ROW LEVEL SECURITY`);
  }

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

exports.down = (pgm) => {
  // Forward-only in production per ADR-0007 — this exists for local
  // development and for node-pg-migrate's requirement that a migration
  // define both directions. The catalogue rows are left, as in
  // 1805200000000: the Roles Screen has already shown them.
  pgm.sql('DROP TABLE IF EXISTS production_bag_measurements');
  pgm.sql('DROP TABLE IF EXISTS production_carton_qc_checks');
};

// SQL string literal for a value this file holds itself: single quotes doubled.
function quote(value) {
  return `'${String(value).replace(/'/g, "''")}'`;
}
