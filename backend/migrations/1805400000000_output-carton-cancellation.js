/**
 * Cancel a carton scanned by mistake, and keep the history (issue #648).
 *
 * **A state, not a delete.** A carton opened from the wrong box used to have no
 * way out: its label is globally unique, and `status` could only become
 * `complete`. Deleting the row would lose who scanned what and when, so a
 * cancelled carton and its bags keep their rows and gain three facts together:
 * `cancelled_at`, `cancelled_by_account_id` and `cancel_reason`. The carton's
 * `status` gains `'cancelled'`. The shape is the one `leave_requests` uses for
 * its own cancellation (`leave_requests_cancelled_together`): the facts are
 * present together or absent together, and on a carton they agree with
 * `status`. Bags have no status column, so their check is the three alone.
 *
 * **The old completeness check had to go.** `production_output_cartons_complete_check`
 * said `(status = 'complete') = (completed_at IS NOT NULL)`, which forbids
 * cancelling a complete carton: its status would leave `complete` while
 * `completed_at` stays set. A cancelled carton keeps whatever `completed_at` it
 * had, because "it was full at 09:14 and cancelled at 09:20" is history worth
 * keeping. The replacement says only what is still true: `complete` implies a
 * `completed_at`, `open` implies none, and `cancelled` implies nothing.
 *
 * **A released label can be read again.** The two global unique indexes on
 * `label_id` are what stop one tem being counted twice. A cancelled row no
 * longer counts, so both indexes are recreated as partial
 * (`WHERE cancelled_at IS NULL`): the same physical box can be scanned into a
 * new carton while the cancelled row stays as the record of the first attempt.
 *
 * **Backward-compatible (ADR-0007).** The new columns are NULL-able and the
 * status check only widens, so the image this replaces keeps inserting and
 * reading. The one thing it would get wrong is not knowing a cancelled row is
 * not live; that image is gone once the deploy completes.
 *
 * **`down` refuses when history exists.** Restoring the global unique indexes
 * and the narrower status check cannot hold rows that are cancelled, and
 * silently deleting them would destroy exactly the history this migration
 * exists to keep. `down` raises instead, and a developer who really wants to go
 * back removes the cancelled rows on purpose first.
 */

exports.shorthands = undefined;

exports.up = (pgm) => {
  pgm.sql(`
    ALTER TABLE production_output_cartons
      ADD COLUMN IF NOT EXISTS cancelled_at TIMESTAMPTZ,
      ADD COLUMN IF NOT EXISTS cancelled_by_account_id BIGINT REFERENCES app_users (id),
      ADD COLUMN IF NOT EXISTS cancel_reason TEXT
  `);
  pgm.sql(`
    ALTER TABLE production_output_bags
      ADD COLUMN IF NOT EXISTS cancelled_at TIMESTAMPTZ,
      ADD COLUMN IF NOT EXISTS cancelled_by_account_id BIGINT REFERENCES app_users (id),
      ADD COLUMN IF NOT EXISTS cancel_reason TEXT
  `);

  pgm.sql(`
    ALTER TABLE production_output_cartons
      DROP CONSTRAINT production_output_cartons_status_check,
      DROP CONSTRAINT production_output_cartons_complete_check
  `);
  pgm.sql(`
    ALTER TABLE production_output_cartons
      ADD CONSTRAINT production_output_cartons_status_check
        CHECK (status IN ('open', 'complete', 'cancelled')),
      ADD CONSTRAINT production_output_cartons_complete_check
        CHECK ((status <> 'complete' OR completed_at IS NOT NULL)
               AND (status <> 'open' OR completed_at IS NULL)),
      ADD CONSTRAINT production_output_cartons_cancelled_together
        CHECK ((cancelled_at IS NOT NULL) = (cancelled_by_account_id IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (cancel_reason IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (status = 'cancelled'))
  `);
  pgm.sql(`
    ALTER TABLE production_output_bags
      ADD CONSTRAINT production_output_bags_cancelled_together
        CHECK ((cancelled_at IS NOT NULL) = (cancelled_by_account_id IS NOT NULL)
               AND (cancelled_at IS NOT NULL) = (cancel_reason IS NOT NULL))
  `);

  pgm.sql('DROP INDEX production_output_cartons_label_unique');
  pgm.sql(`
    CREATE UNIQUE INDEX production_output_cartons_label_unique
      ON production_output_cartons (label_id)
      WHERE cancelled_at IS NULL
  `);
  pgm.sql('DROP INDEX production_output_bags_label_unique');
  pgm.sql(`
    CREATE UNIQUE INDEX production_output_bags_label_unique
      ON production_output_bags (label_id)
      WHERE cancelled_at IS NULL
  `);
};

exports.down = (pgm) => {
  // Forward-only in production per ADR-0007 — this exists for local
  // development and for node-pg-migrate's requirement that a migration
  // define both directions. It REFUSES when any carton or bag is cancelled:
  // the narrower constraints cannot hold them and deleting them would destroy
  // the history this migration exists to keep.
  pgm.sql(`
    DO $$
    BEGIN
      IF EXISTS (SELECT 1 FROM production_output_cartons WHERE cancelled_at IS NOT NULL)
         OR EXISTS (SELECT 1 FROM production_output_bags WHERE cancelled_at IS NOT NULL) THEN
        RAISE EXCEPTION 'Cannot undo output-carton-cancellation: cancelled cartons or bags exist; remove them deliberately first';
      END IF;
    END
    $$
  `);

  pgm.sql('DROP INDEX production_output_bags_label_unique');
  pgm.sql(`
    CREATE UNIQUE INDEX production_output_bags_label_unique
      ON production_output_bags (label_id)
  `);
  pgm.sql('DROP INDEX production_output_cartons_label_unique');
  pgm.sql(`
    CREATE UNIQUE INDEX production_output_cartons_label_unique
      ON production_output_cartons (label_id)
  `);

  pgm.sql('ALTER TABLE production_output_bags DROP CONSTRAINT production_output_bags_cancelled_together');
  pgm.sql(`
    ALTER TABLE production_output_cartons
      DROP CONSTRAINT production_output_cartons_cancelled_together,
      DROP CONSTRAINT production_output_cartons_complete_check,
      DROP CONSTRAINT production_output_cartons_status_check
  `);
  pgm.sql(`
    ALTER TABLE production_output_cartons
      ADD CONSTRAINT production_output_cartons_status_check
        CHECK (status IN ('open', 'complete')),
      ADD CONSTRAINT production_output_cartons_complete_check
        CHECK ((status = 'complete') = (completed_at IS NOT NULL))
  `);

  pgm.sql(`
    ALTER TABLE production_output_bags
      DROP COLUMN IF EXISTS cancel_reason,
      DROP COLUMN IF EXISTS cancelled_by_account_id,
      DROP COLUMN IF EXISTS cancelled_at
  `);
  pgm.sql(`
    ALTER TABLE production_output_cartons
      DROP COLUMN IF EXISTS cancel_reason,
      DROP COLUMN IF EXISTS cancelled_by_account_id,
      DROP COLUMN IF EXISTS cancelled_at
  `);
};
