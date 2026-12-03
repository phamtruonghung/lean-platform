/**
 * A carton's bag type: standard, or a big box that is one bag (issue #663).
 *
 * The carton door and the bag door are disjoint by quantity (ADR-0070): a tem
 * of 100 pcs or less is a bag, a tem of more is a carton. Most goods fill a
 * carton with bags of 100 pcs, but a big box (or full box) is packed in one
 * bag that holds the whole carton. The label carries no field that says which,
 * so the operator chooses before a carton is opened and the choice is stored on
 * the carton: `standard` keeps the existing meaning, `big_box` means
 * `bag_size = declared_quantity` and `expected_bags = 1`.
 *
 * **Backward-compatible (ADR-0007).** One NOT NULL column with a default, so
 * the image this replaces keeps inserting cartons (they read as `standard`,
 * which is what that image writes) and every existing row is a standard carton.
 * Nothing about `bag_size` or `expected_bags` is re-derived.
 */

exports.shorthands = undefined;

exports.up = (pgm) => {
  pgm.sql(`
    ALTER TABLE production_output_cartons
      ADD COLUMN bag_type TEXT NOT NULL DEFAULT 'standard'
        CONSTRAINT production_output_cartons_bag_type_check
        CHECK (bag_type IN ('standard', 'big_box'))
  `);
  pgm.sql(`
    COMMENT ON COLUMN production_output_cartons.bag_type IS
      'standard: bags of bag_size pcs (100 unless set). big_box: one bag holds the whole carton, so bag_size = declared_quantity and expected_bags = 1. Chosen by the operator before the carton is opened (issue #663, ADR-0070).'
  `);
};

exports.down = (pgm) => {
  // Forward-only in production per ADR-0007 — this exists for local
  // development and for node-pg-migrate's requirement that a migration
  // define both directions.
  pgm.sql('ALTER TABLE production_output_cartons DROP COLUMN IF EXISTS bag_type');
};
