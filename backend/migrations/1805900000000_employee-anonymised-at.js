/**
 * When a former Employee's personal identifiers were anonymised (ADR-0075).
 *
 * One nullable column on `employees`: NULL for everyone, and set once by the
 * administrator action POST /api/people/employees/:id/anonymise. It is also the
 * idempotency marker — a second call finds it set and changes nothing.
 *
 * Backward-compatible per ADR-0007: a nullable column with no default, read by
 * no existing query. `platform_api` already holds UPDATE on `employees`. No
 * `down`: forward-only.
 */

exports.shorthands = undefined;

exports.up = (pgm) => {
  pgm.sql('ALTER TABLE employees ADD COLUMN anonymised_at TIMESTAMPTZ');
};
