/**
 * Output credited to the person who produced it (ADR-0071).
 *
 * **Two facts, not one.** A carton or a bag already records the Account that
 * typed it (`opened_by_account_id`, `scanned_by_account_id`): that is the
 * audit, "who touched the screen". The owner's request (issue #644) is the
 * other fact — whose labour the output is — so both tables gain `employee_id`,
 * a reference to `employees`. The two differ whenever one person scans for a
 * colleague, or when the Account has no Employee link and the person picks
 * themselves from the Section's Employees. Both are kept; neither replaces the
 * other.
 *
 * **Nullable on purpose.** The column is NULL-able because rows that exist
 * before this file may belong to an Account with no Employee link, and a
 * guessed credit is worse than none. New writes are refused without one
 * (`EMPLOYEE_REQUIRED`, in the service), so NULL only ever means "stored
 * before ADR-0071 and not resolvable"; the per-person summary counts those
 * apart instead of dropping them.
 *
 * **Backfill.** Every carton and bag already stored takes `employee_id` from
 * its own Account's `app_users.employee_id` where that Account has one
 * (`opened_by_account_id` for a carton, `scanned_by_account_id` for a bag — a
 * bag is credited to whoever scanned it, never to its carton's opener). Rows
 * whose Account has no link, or no Account at all, keep NULL. The UPDATE only
 * touches rows still NULL, so a re-run changes nothing.
 *
 * **Indexes.** `(employee_id, shift_instance_id)` serves "this person's output
 * in this shift" and the per-shift summary; `(employee_id, created_at)` serves
 * a person's history. Both tables carry `shift_instance_id`, so both get both
 * pairs.
 *
 * Forward-only and idempotent (`IF NOT EXISTS`, NULL-guarded backfill), per
 * ADR-0007. Backward-compatible: an older running image inserts without the new
 * column, which is NULL-able, and reads neither it nor the indexes.
 */

exports.shorthands = undefined;

exports.up = (pgm) => {
  pgm.sql(`
    ALTER TABLE production_output_cartons
      ADD COLUMN IF NOT EXISTS employee_id BIGINT REFERENCES employees (id)
  `);
  pgm.sql(`
    ALTER TABLE production_output_bags
      ADD COLUMN IF NOT EXISTS employee_id BIGINT REFERENCES employees (id)
  `);

  pgm.sql(`
    UPDATE production_output_cartons c
       SET employee_id = a.employee_id
      FROM app_users a
     WHERE c.employee_id IS NULL
       AND a.id = c.opened_by_account_id
       AND a.employee_id IS NOT NULL
  `);
  pgm.sql(`
    UPDATE production_output_bags b
       SET employee_id = a.employee_id
      FROM app_users a
     WHERE b.employee_id IS NULL
       AND a.id = b.scanned_by_account_id
       AND a.employee_id IS NOT NULL
  `);

  pgm.sql(`
    CREATE INDEX IF NOT EXISTS production_output_cartons_employee_shift_idx
      ON production_output_cartons (employee_id, shift_instance_id)
  `);
  pgm.sql(`
    CREATE INDEX IF NOT EXISTS production_output_cartons_employee_created_idx
      ON production_output_cartons (employee_id, created_at)
  `);
  pgm.sql(`
    CREATE INDEX IF NOT EXISTS production_output_bags_employee_shift_idx
      ON production_output_bags (employee_id, shift_instance_id)
  `);
  pgm.sql(`
    CREATE INDEX IF NOT EXISTS production_output_bags_employee_created_idx
      ON production_output_bags (employee_id, created_at)
  `);
};

exports.down = (pgm) => {
  // Forward-only in production per ADR-0007 — this exists for local
  // development and for node-pg-migrate's requirement that a migration
  // define both directions.
  pgm.sql('DROP INDEX IF EXISTS production_output_bags_employee_created_idx');
  pgm.sql('DROP INDEX IF EXISTS production_output_bags_employee_shift_idx');
  pgm.sql('DROP INDEX IF EXISTS production_output_cartons_employee_created_idx');
  pgm.sql('DROP INDEX IF EXISTS production_output_cartons_employee_shift_idx');
  pgm.sql('ALTER TABLE production_output_bags DROP COLUMN IF EXISTS employee_id');
  pgm.sql('ALTER TABLE production_output_cartons DROP COLUMN IF EXISTS employee_id');
};
