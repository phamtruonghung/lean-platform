/**
 * `bi.v_employee` again, this time reading no ltree function, operator or cast.
 *
 * **The defect.** The view of 1805800000000 found an Org Unit's Section and line
 * with `u.path @> place.path` and `nlevel(u.path)`. Production has revoked
 * EXECUTE on the ltree functions from PUBLIC, and Postgres checks a function's
 * privilege against the role that runs the query, not against the view's owner.
 * So `SET ROLE powerbi_ro; SELECT count(*) FROM bi.v_employee` failed with
 * `permission denied for function nlevel` (and `ltree_isparent`, which is what
 * `@>` calls) even though `powerbi_ro` holds SELECT on the view.
 *
 * **The fix.** The view walks `org_units.parent_id`, the adjacency list that is
 * the source of truth for the hierarchy (the baseline derives `path` from it),
 * with a recursive CTE that counts steps up from the Employee's place (0 is the
 * place itself). The nearest ancestor-or-self is the one with the smallest step.
 * Only the tables' own columns, `=` on BIGINT and integer arithmetic are used, so
 * nothing needs a privilege beyond SELECT on the tables the view reads, which the
 * view owner has.
 *
 * `path::text LIKE ...` was rejected as the alternative: `_` is a LIKE wildcard
 * and ltree labels can contain it, and the ltree-to-text cast is itself an ltree
 * function that the revocation covers.
 *
 * **Cycles.** The recursion needs no step limit: `org_units_compute_path` refuses
 * a unit being its own parent and a unit being moved under its own descendant, so
 * `parent_id` never loops, and the walk ends at a root.
 *
 * **Semantics are unchanged.** Same nine columns, same order, same types.
 * `department` is the nearest ancestor-or-self Section of the current place, else
 * the nearest department; `line` is the nearest ancestor-or-self area, line, cell
 * or work centre; the current place, position and manager are chosen as before.
 *
 * **Grants.** Repeated unchanged: only when the role `powerbi_ro` exists, USAGE on
 * schema `bi` and SELECT on the view. Nothing is granted on any ltree function.
 */

exports.shorthands = undefined;

exports.up = (pgm) => {
  pgm.sql(`
    CREATE OR REPLACE VIEW bi.v_employee AS
    SELECT
      e.employee_no,
      btrim(e.display_name)  AS full_name,
      anc.dept_name          AS department,
      anc.line_name          AS line,
      cur.position           AS position,
      m.employee_no          AS manager_employee_no,
      e.is_active,
      e.hired_on,
      e.terminated_on
    FROM employees e
    LEFT JOIN LATERAL (
      SELECT a.org_unit_id, jr.name AS position
      FROM employee_assignments a
      LEFT JOIN job_roles jr ON jr.id = a.job_role_id
      WHERE a.employee_id = e.id
      ORDER BY (a.effective_to IS NULL) DESC, a.effective_from DESC
      LIMIT 1
    ) asg ON TRUE
    CROSS JOIN LATERAL (
      SELECT COALESCE(asg.org_unit_id, e.default_org_unit_id) AS org_unit_id,
             asg.position AS position
    ) cur
    LEFT JOIN LATERAL (
      WITH RECURSIVE up (id, parent_id, unit_type, name, step) AS (
        SELECT u.id, u.parent_id, u.unit_type, u.name, 0
        FROM org_units u
        WHERE u.id = cur.org_unit_id
        UNION ALL
        SELECT p.id, p.parent_id, p.unit_type, p.name, up.step + 1
        FROM up
        JOIN org_units p ON p.id = up.parent_id
      )
      SELECT
        (SELECT d.name
         FROM up d
         WHERE d.unit_type IN ('section', 'department')
         ORDER BY (d.unit_type = 'section') DESC, d.step ASC
         LIMIT 1) AS dept_name,
        (SELECT l.name
         FROM up l
         WHERE l.unit_type IN ('area', 'line', 'cell', 'work_center')
         ORDER BY l.step ASC
         LIMIT 1) AS line_name
    ) anc ON TRUE
    LEFT JOIN employees m ON m.id = e.manager_employee_id
  `);

  pgm.sql(`
    DO $$
    BEGIN
      IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'powerbi_ro') THEN
        GRANT USAGE ON SCHEMA bi TO powerbi_ro;
        GRANT SELECT ON bi.v_employee TO powerbi_ro;
      END IF;
    END;
    $$;
  `);
};

exports.down = (pgm) => {
  // Forward-only in production (ADR-0007); this exists for local development.
  // It restores the 1805800000000 definition, which needs EXECUTE on the ltree
  // functions for whoever reads the view.
  pgm.sql(`
    CREATE OR REPLACE VIEW bi.v_employee AS
    SELECT
      e.employee_no,
      btrim(e.display_name)  AS full_name,
      dept.name              AS department,
      ln.name                AS line,
      cur.position           AS position,
      m.employee_no          AS manager_employee_no,
      e.is_active,
      e.hired_on,
      e.terminated_on
    FROM employees e
    LEFT JOIN LATERAL (
      SELECT a.org_unit_id, jr.name AS position
      FROM employee_assignments a
      LEFT JOIN job_roles jr ON jr.id = a.job_role_id
      WHERE a.employee_id = e.id
      ORDER BY (a.effective_to IS NULL) DESC, a.effective_from DESC
      LIMIT 1
    ) asg ON TRUE
    CROSS JOIN LATERAL (
      SELECT COALESCE(asg.org_unit_id, e.default_org_unit_id) AS org_unit_id,
             asg.position AS position
    ) cur
    LEFT JOIN org_units place ON place.id = cur.org_unit_id
    LEFT JOIN LATERAL (
      SELECT u.name
      FROM org_units u
      WHERE u.path @> place.path
        AND u.unit_type IN ('section', 'department')
      ORDER BY (u.unit_type = 'section') DESC, nlevel(u.path) DESC
      LIMIT 1
    ) dept ON TRUE
    LEFT JOIN LATERAL (
      SELECT u.name
      FROM org_units u
      WHERE u.path @> place.path
        AND u.unit_type IN ('area', 'line', 'cell', 'work_center')
      ORDER BY nlevel(u.path) DESC
      LIMIT 1
    ) ln ON TRUE
    LEFT JOIN employees m ON m.id = e.manager_employee_id
  `);
};
