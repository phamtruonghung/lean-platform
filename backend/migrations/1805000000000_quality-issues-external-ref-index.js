/**
 * A unique index on `quality_issues (source, external_ref)` where the
 * reference is set, so an imported Non-conformance can be recognised on a
 * second run and never loaded twice. It mirrors `production_orders_external_ref_idx`
 * in the baseline: partial, so the manually recorded rows (no external_ref) are
 * unaffected.
 *
 * Fails with a clear message, before touching the schema, if any
 * (source, external_ref) pair is already duplicated, because the index would
 * refuse to build and the operator needs to know which pairs to fix.
 *
 * Forward-only per ADR-0007, so `down` throws. Backward-compatible: the
 * running version never writes an external_ref, so the index changes nothing
 * it does.
 */

exports.shorthands = undefined;

exports.up = (pgm) => {
  pgm.sql(`
    DO $check$
    DECLARE
      dupes TEXT;
    BEGIN
      SELECT string_agg(source || '/' || external_ref || ' x' || n, ', ' ORDER BY source, external_ref)
        INTO dupes
        FROM (SELECT source, external_ref, count(*) AS n
                FROM quality_issues
               WHERE external_ref IS NOT NULL
               GROUP BY source, external_ref
              HAVING count(*) > 1
               LIMIT 10) d;
      IF dupes IS NOT NULL THEN
        RAISE EXCEPTION 'Cannot create quality_issues_external_ref_idx: duplicate (source, external_ref) pairs exist (first 10): %. Resolve them, then migrate again.', dupes;
      END IF;
    END
    $check$
  `);
  pgm.sql(`
    CREATE UNIQUE INDEX quality_issues_external_ref_idx
      ON quality_issues (source, external_ref)
      WHERE external_ref IS NOT NULL
  `);
};

exports.down = () => {
  throw new Error('Migrations are forward-only (ADR-0007); there is no down.');
};
