/**
 * Production output declarations: the cartons and bags an operator scans into
 * the shift they produced them in.
 *
 * **Why a new pair of tables rather than `production_counts`.** The baseline
 * already holds `production_counts`, but a row there belongs to a
 * `production_run` — a Container/PO the plan named — and carries a period, not
 * a box. A declaration is the other end of the same fact: a person on the floor
 * holding a printed tem, saying "this box is finished". A carton has a quantity
 * printed on it and a bag count enforced by that quantity, and a bag has a
 * serial that must never be counted twice. None of that fits a period row, and
 * folding it in would have made every count read by the OEE views mean two
 * different things. The two can be reconciled later by whoever builds the run
 * side; nothing here writes `production_counts`.
 *
 * **One row per carton, one row per bag.**
 *
 *   - `production_output_cartons` is the box the tem's own fields payload
 *     describes: mã, lô, the quantity printed on the label, the bag size the
 *     count is measured in (100 pcs unless the caller says otherwise), and the
 *     number of bags that quantity implies. `expected_bags` is stored rather
 *     than computed on read because it is the yardstick the carton was opened
 *     against; a later change to the default bag size must not silently
 *     re-open or complete boxes already counted.
 *   - `production_output_bags` is one bag, written once, with the serial from
 *     its identity payload.
 *
 * **A serial is unique across the whole schema, not per shift.** A tem is a
 * physical object: if the same serial is accepted in a second shift it is a
 * second count of the same bag, and the output number is inflated with no
 * error anywhere. `production_output_cartons_label_unique` and
 * `production_output_bags_label_unique` are therefore global unique indexes,
 * which is also what makes "this tem was already scanned at 09:14" a fact the
 * service can report instead of a 500.
 *
 * **The carton's own completeness is a stored state, with a check that ties it
 * to its timestamp.** `status` moves to `complete` exactly when
 * `scanned_bags` reaches `expected_bags`; `scanned_bags <= expected_bags` keeps
 * a twenty-first bag out of a twenty-bag carton even if a route forgot to ask.
 * `completed_at` and `status` must agree, so a reader never has to guess which
 * of the two to trust.
 *
 * **Bags are append-only.** They carry `created_at` and the appearing Account,
 * and no `updated_at`/actor triggers: a bag that was scanned and then corrected
 * is not a correction, it is a different claim, and the answer to a wrong
 * scan is to refuse it before it is stored (or, later, to void the carton in a
 * decision of its own). This is the one table in the pair without the
 * `attach_updated_at`/`attach_actor_columns` pair, deliberately.
 *
 * The deny-all RLS floor is switched on for both (ADR-0004), as every other
 * Module table pairs it. Backward-compatible per ADR-0007: new tables change
 * nothing an older running image reads or writes.
 */

exports.shorthands = undefined;

const TABLES = ['production_output_cartons', 'production_output_bags'];

exports.up = (pgm) => {
  pgm.sql(`
    CREATE TABLE production_output_cartons (
      id                  BIGINT        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      site_id             BIGINT        NOT NULL REFERENCES sites (id),
      org_unit_id         BIGINT        NOT NULL REFERENCES org_units (id),
      shift_instance_id   BIGINT        NOT NULL REFERENCES shift_instances (id),
      product_code        TEXT          NOT NULL,
      batch               TEXT          NOT NULL,
      declared_quantity   NUMERIC(18,4) NOT NULL CHECK (declared_quantity > 0),
      uom_code            TEXT          NOT NULL DEFAULT 'PC',
      bag_size            NUMERIC(18,4) NOT NULL DEFAULT 100 CHECK (bag_size > 0),
      expected_bags       INTEGER       NOT NULL CHECK (expected_bags >= 1),
      scanned_bags        INTEGER       NOT NULL DEFAULT 0 CHECK (scanned_bags >= 0),
      status              TEXT          NOT NULL DEFAULT 'open',
      warehouse_code      TEXT,
      label_id            TEXT          NOT NULL,
      label_raw           TEXT          NOT NULL,
      opened_at           TIMESTAMPTZ   NOT NULL DEFAULT now(),
      completed_at        TIMESTAMPTZ,
      opened_by_account_id BIGINT       REFERENCES app_users (id),

      created_at          TIMESTAMPTZ   NOT NULL DEFAULT now(),
      updated_at          TIMESTAMPTZ   NOT NULL DEFAULT now(),
      created_by          BIGINT,
      updated_by          BIGINT,

      CONSTRAINT production_output_cartons_status_check
        CHECK (status IN ('open', 'complete')),
      CONSTRAINT production_output_cartons_bags_check
        CHECK (scanned_bags <= expected_bags),
      CONSTRAINT production_output_cartons_complete_check
        CHECK ((status = 'complete') = (completed_at IS NOT NULL))
    )
  `);

  pgm.sql(`
    CREATE UNIQUE INDEX production_output_cartons_label_unique
      ON production_output_cartons (label_id)
  `);
  pgm.sql(`
    CREATE INDEX production_output_cartons_shift_idx
      ON production_output_cartons (shift_instance_id, opened_at)
  `);
  pgm.sql(`
    CREATE INDEX production_output_cartons_org_unit_idx
      ON production_output_cartons (org_unit_id, opened_at DESC)
  `);

  pgm.sql(`
    CREATE TABLE production_output_bags (
      id                    BIGINT        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      carton_id             BIGINT        NOT NULL
                                          REFERENCES production_output_cartons (id) ON DELETE CASCADE,
      shift_instance_id     BIGINT        NOT NULL REFERENCES shift_instances (id),
      product_code          TEXT          NOT NULL,
      batch                 TEXT          NOT NULL,
      quantity              NUMERIC(18,4) NOT NULL CHECK (quantity > 0),
      uom_code              TEXT          NOT NULL DEFAULT 'PC',
      label_id              TEXT          NOT NULL,
      label_raw             TEXT          NOT NULL,
      scanned_at            TIMESTAMPTZ   NOT NULL DEFAULT now(),
      scanned_by_account_id BIGINT        REFERENCES app_users (id),
      created_at            TIMESTAMPTZ   NOT NULL DEFAULT now(),
      created_by            BIGINT
    )
  `);

  pgm.sql(`
    CREATE UNIQUE INDEX production_output_bags_label_unique
      ON production_output_bags (label_id)
  `);
  pgm.sql(`
    CREATE INDEX production_output_bags_carton_idx
      ON production_output_bags (carton_id, scanned_at)
  `);

  // The carton's own row is the only one this pair updates.
  pgm.sql(`SELECT attach_updated_at('production_output_cartons')`);
  pgm.sql(`SELECT attach_actor_columns('production_output_cartons')`);
  pgm.sql(`SELECT attach_audit('production_output_cartons')`);

  for (const table of TABLES) {
    pgm.sql(`ALTER TABLE ${table} ENABLE ROW LEVEL SECURITY`);
  }
};

exports.down = (pgm) => {
  // Forward-only in production per ADR-0007 — this exists for local
  // development and for node-pg-migrate's requirement that a migration
  // define both directions.
  pgm.sql('ALTER TABLE production_output_bags DISABLE ROW LEVEL SECURITY');
  pgm.sql('ALTER TABLE production_output_cartons DISABLE ROW LEVEL SECURITY');
  pgm.sql('DROP TRIGGER IF EXISTS production_output_cartons_audit ON production_output_cartons');
  pgm.sql('DROP TRIGGER IF EXISTS zz_production_output_cartons_set_actor ON production_output_cartons');
  pgm.sql('DROP TRIGGER IF EXISTS production_output_cartons_set_updated_at ON production_output_cartons');
  pgm.sql('DROP TABLE IF EXISTS production_output_bags');
  pgm.sql('DROP TABLE IF EXISTS production_output_cartons');
};
