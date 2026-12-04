/**
 * The carton QC check: a QC inspector's confirmation of a carton, and the
 * measurement of one bag drawn from it (issue #670, spec
 * `docs/specs/carton-qc-check.md`).
 *
 * **Two tables, because they are two different facts.** A confirmation says
 * "this carton's count was checked, and it is Đạt or Không đạt". A measurement
 * says "this bag was opened, its overlap (2 samples) and length (8 samples) were
 * measured, and the inspector concluded Đạt or Không đạt". A carton has at most
 * one live confirmation; it may have any number of measurements, on any of its
 * bags, so folding the second into the first would have made the one-per-carton
 * rule impossible to state. Both hang off the cartons and bags the output
 * declaration (migration 1805100000000) already writes, and write nothing there.
 *
 * **Never deleted, only cancelled (D3).** A wrong confirmation or measurement is
 * cancelled with a reason, an Account and a time, exactly like a cancelled carton
 * (migration 1805400000000): `status`, `cancelled_at`, `cancelled_by_account_id`
 * and `cancel_reason` are present together or absent together, and the reason
 * must say something. The row stays and is read as cancelled. The one live
 * confirmation per carton is a partial unique index `WHERE cancelled_at IS NULL`,
 * so a cancelled one releases the carton to be confirmed again while the
 * cancelled row stays as the record of the first attempt.
 *
 * **A fail says why.** `note` is required (non-blank) when `result = 'fail'` on
 * both tables, so a Không đạt is never an unexplained mark.
 *
 * **The samples are arrays, with their length checked.** `overlap_mm` holds
 * exactly 2 values and `length_mm` exactly 8, in millimetres to one decimal. The
 * database checks the count; that each is a positive number is the route's
 * validation to make, and the min/max/average are computed on read rather than
 * stored, since the samples are the fact.
 *
 * **Two new codes (D2).** `PRD_CARTON_QC_DISPLAY` reads the matrix, the carton
 * detail and the measurement list; `PRD_CARTON_QC_RECORD` confirms a carton,
 * records a measurement and cancels either. They take positions 91 and 92, the
 * next appended ones: `permissions.js` carries the identical entries at the end
 * of `LATE_ADDITIONS`, and `roles.test.js` asserts the seeded rows and that file
 * agree, in order. They are granted to the two Quality Roles, the manager and the
 * administrator only; the operator and the default role do not hold them.
 * Idempotent: every insert is `ON CONFLICT DO NOTHING`, so a database where an
 * administrator has already moved a code between Roles is left as it is.
 *
 * The deny-all RLS floor is switched on for both tables (ADR-0004), as every
 * other Module table pairs it. Backward-compatible per ADR-0007: new tables and
 * rows in a join table change nothing an older running image reads or writes.
 */

exports.shorthands = undefined;

const TABLES = ['production_carton_qc_checks', 'production_bag_measurements'];

const CODES = [
  {
    code: 'PRD_CARTON_QC_DISPLAY',
    module: 'Production',
    label: 'Carton QC check',
    description: 'Read the carton QC matrix, a carton\'s detail, and the list of bag measurements and its CSV.',
    sortOrder: 91
  },
  {
    code: 'PRD_CARTON_QC_RECORD',
    module: 'Production',
    label: 'Record a carton QC check',
    description: 'Confirm a carton, record a bag measurement, and cancel either.',
    sortOrder: 92
  }
];

const ROLES = [
  'ROLE_QUALITY_INSPECTOR',
  'ROLE_QUALITY_TEAM_LEADER',
  'ROLE_MANAGER',
  'ROLE_ADMIN'
];

exports.up = (pgm) => {
  pgm.sql(`
    CREATE TABLE production_carton_qc_checks (
      id                      BIGINT      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      carton_id               BIGINT      NOT NULL REFERENCES production_output_cartons (id),
      result                  TEXT        NOT NULL,
      note                    TEXT,
      checked_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
      checked_by_account_id   BIGINT      REFERENCES app_users (id),
      status                  TEXT        NOT NULL DEFAULT 'live',
      cancelled_at            TIMESTAMPTZ,
      cancelled_by_account_id BIGINT      REFERENCES app_users (id),
      cancel_reason           TEXT,

      created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
      updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
      created_by              BIGINT,
      updated_by              BIGINT,

      CONSTRAINT production_carton_qc_checks_result_check
        CHECK (result IN ('pass', 'fail')),
      CONSTRAINT production_carton_qc_checks_fail_note_check
        CHECK (result <> 'fail' OR (note IS NOT NULL AND btrim(note) <> '')),
      CONSTRAINT production_carton_qc_checks_status_check
        CHECK (status IN ('live', 'cancelled')),
      CONSTRAINT production_carton_qc_checks_cancelled_together
        CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (cancelled_by_account_id IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (cancel_reason IS NOT NULL)),
      CONSTRAINT production_carton_qc_checks_cancel_reason_check
        CHECK (status <> 'cancelled' OR btrim(cancel_reason) <> '')
    )
  `);
  pgm.sql(`
    CREATE UNIQUE INDEX production_carton_qc_checks_live_unique
      ON production_carton_qc_checks (carton_id)
      WHERE cancelled_at IS NULL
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
      measured_by_account_id  BIGINT        REFERENCES app_users (id),
      status                  TEXT          NOT NULL DEFAULT 'live',
      cancelled_at            TIMESTAMPTZ,
      cancelled_by_account_id BIGINT        REFERENCES app_users (id),
      cancel_reason           TEXT,

      created_at              TIMESTAMPTZ   NOT NULL DEFAULT now(),
      updated_at              TIMESTAMPTZ   NOT NULL DEFAULT now(),
      created_by              BIGINT,
      updated_by              BIGINT,

      CONSTRAINT production_bag_measurements_overlap_check
        CHECK (array_length(overlap_mm, 1) = 2),
      CONSTRAINT production_bag_measurements_length_check
        CHECK (array_length(length_mm, 1) = 8),
      CONSTRAINT production_bag_measurements_result_check
        CHECK (result IN ('pass', 'fail')),
      CONSTRAINT production_bag_measurements_fail_note_check
        CHECK (result <> 'fail' OR (note IS NOT NULL AND btrim(note) <> '')),
      CONSTRAINT production_bag_measurements_status_check
        CHECK (status IN ('live', 'cancelled')),
      CONSTRAINT production_bag_measurements_cancelled_together
        CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (cancelled_by_account_id IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (cancel_reason IS NOT NULL)),
      CONSTRAINT production_bag_measurements_cancel_reason_check
        CHECK (status <> 'cancelled' OR btrim(cancel_reason) <> '')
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

  for (const table of TABLES) {
    pgm.sql(`SELECT attach_updated_at('${table}')`);
    pgm.sql(`SELECT attach_actor_columns('${table}')`);
    pgm.sql(`SELECT attach_audit('${table}')`);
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
  // define both directions.
  const codes = CODES.map((entry) => quote(entry.code)).join(', ');
  pgm.sql(`DELETE FROM app_role_permissions WHERE permission_code IN (${codes})`);
  pgm.sql(`DELETE FROM permissions WHERE code IN (${codes})`);

  for (const table of [...TABLES].reverse()) {
    pgm.sql(`ALTER TABLE ${table} DISABLE ROW LEVEL SECURITY`);
    pgm.sql(`DROP TRIGGER IF EXISTS ${table}_audit ON ${table}`);
    pgm.sql(`DROP TRIGGER IF EXISTS zz_${table}_set_actor ON ${table}`);
    pgm.sql(`DROP TRIGGER IF EXISTS ${table}_set_updated_at ON ${table}`);
  }
  pgm.sql('DROP TABLE IF EXISTS production_bag_measurements');
  pgm.sql('DROP TABLE IF EXISTS production_carton_qc_checks');
};

// SQL string literal for a value this file holds itself: single quotes doubled.
function quote(value) {
  return `'${String(value).replace(/'/g, "''")}'`;
}
