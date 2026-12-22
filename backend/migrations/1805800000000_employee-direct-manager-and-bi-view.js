/**
 * An Employee's direct manager, and `bi.v_employee`: the one view Power BI
 * reads about people.
 *
 * **`employees.manager_employee_id`.** A nullable self-reference. Deleting a
 * manager's row sets it to NULL rather than refusing, so a departed manager
 * never blocks anything. A named CHECK refuses an Employee being their own
 * manager; longer loops are not policed here.
 *
 * **`bi.v_employee`.** One row per `employees` row, departed people included
 * (`is_active` and `terminated_on` say so), with these columns in this order:
 * `employee_no, full_name, department, line, position, manager_employee_no,
 * is_active, hired_on, terminated_on`. No email and no other personal data.
 *
 * The current place is the Employee's open assignment, else the most recently
 * started one, else `employees.default_org_unit_id`. `department` is the nearest
 * ancestor-or-self Section of that Org Unit, or failing that the nearest
 * department. `line` is the nearest ancestor-or-self below Section level (area,
 * line, cell or work centre), NULL when the person sits at a Section or a
 * department. `position` is the job role of the chosen assignment, NULL when the
 * place came from the default Org Unit.
 *
 * **Schema `bi`.** Production already has it, owned by another role and holding
 * hand-made views, so it is created only when missing and nothing in it is
 * touched. `CREATE SCHEMA IF NOT EXISTS` is avoided on purpose: it needs the
 * CREATE privilege on the database even when the schema exists.
 *
 * **Grants.** Only when the role `powerbi_ro` exists, SELECT on this view and
 * USAGE on the schema. Local development and CI have no such role and skip it.
 * Nothing is granted on `public`.
 */

exports.shorthands = undefined;

exports.up = (pgm) => {
  pgm.sql(`
    ALTER TABLE employees
      ADD COLUMN manager_employee_id BIGINT REFERENCES employees (id) ON DELETE SET NULL,
      ADD CONSTRAINT employees_manager_not_self_check
        CHECK (manager_employee_id IS NULL OR manager_employee_id <> id)
  `);

  pgm.sql('CREATE INDEX employees_manager_idx ON employees (manager_employee_id)');

  pgm.sql(`
    DO $$
    BEGIN
      IF NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'bi') THEN
        CREATE SCHEMA bi;
      END IF;
    END;
    $$;
  `);

  pgm.sql(`
    CREATE VIEW bi.v_employee AS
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
  // Schema `bi` is left alone: it may predate this migration and hold other views.
  pgm.sql('DROP VIEW IF EXISTS bi.v_employee');
  pgm.sql('DROP INDEX IF EXISTS employees_manager_idx');
  pgm.sql(`
    ALTER TABLE employees
      DROP CONSTRAINT IF EXISTS employees_manager_not_self_check,
      DROP COLUMN IF EXISTS manager_employee_id
  `);
};
