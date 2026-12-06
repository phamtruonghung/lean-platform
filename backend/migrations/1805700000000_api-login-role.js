/**
 * `platform_api`: the login the API is meant to run as, holding only the rights
 * a running API needs (ADR-0072).
 *
 * Until now the API connected as the role that ran every migration. That role
 * owns every table, so a single bad query in a route could DROP, ALTER or
 * TRUNCATE anything, and on a self-hosted cluster it is usually a superuser as
 * well. `platform_api` can read and write rows, use sequences and call
 * functions in `public`, and nothing else: it owns nothing, so it cannot change
 * the schema.
 *
 * **BYPASSRLS, on purpose.** The deny-all RLS floor (ADR-0004, migration
 * 1756000000002) exists to keep the hosted provider's `anon` and
 * `authenticated` roles out. It was never the API's authorization: the API has
 * always read and written past it, and its authorization lives in each
 * Module's own checks. So `platform_api` keeps exactly the RLS behaviour the
 * API already has, and loses only ownership. `powerbi_reader` is created the
 * same way, in the same migration that set up the floor.
 *
 * **LOGIN with no password.** Nobody can sign in as it until an operator runs
 * `ALTER ROLE platform_api WITH PASSWORD '...'` and points `DATABASE_URL` at
 * it. Migrations keep running as the owner, through `MIGRATION_DATABASE_URL`
 * (`deploy/deploy.sh`). Until both are done the API keeps connecting as before,
 * so this migration changes nothing on a deployment that does not opt in.
 *
 * **Future tables.** `ALTER DEFAULT PRIVILEGES` applies to objects the role
 * running this migration creates later, which is every later migration and the
 * monthly partitions `ensure_time_partitions()` creates from the nightly job.
 * A migration run by a different role would have to grant by hand; CI runs the
 * integration suite as `platform_api` (`.github/workflows/ci.yml`), so a table
 * the API cannot reach fails there first.
 *
 * Creating a role with BYPASSRLS needs a role that holds BYPASSRLS itself
 * (PostgreSQL 16+) or a superuser. The owner that runs migrations on every
 * deployment of this Platform does (see `src/platform/db.js`).
 */

exports.shorthands = undefined;

const DML = 'SELECT, INSERT, UPDATE, DELETE';

exports.up = (pgm) => {
  pgm.sql(`
    DO $$
    BEGIN
      IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'platform_api') THEN
        CREATE ROLE platform_api WITH LOGIN BYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE;
      ELSE
        ALTER ROLE platform_api WITH LOGIN BYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE;
      END IF;
    END;
    $$;
  `);

  pgm.sql(`
    DO $$
    BEGIN
      EXECUTE format('GRANT CONNECT ON DATABASE %I TO platform_api', current_database());
    END;
    $$;
  `);
  pgm.sql('GRANT USAGE ON SCHEMA public TO platform_api');
  pgm.sql(`GRANT ${DML} ON ALL TABLES IN SCHEMA public TO platform_api`);
  pgm.sql('GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA public TO platform_api');
  pgm.sql('GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO platform_api');
  pgm.sql(`ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ${DML} ON TABLES TO platform_api`);
  pgm.sql('ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO platform_api');
  pgm.sql('ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO platform_api');
};

exports.down = (pgm) => {
  // Forward-only in production (ADR-0007); this exists for local development.
  // Every statement is gated on the role existing, as 1756000000002's down() is.
  pgm.sql(`
    DO $$
    BEGIN
      IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'platform_api') THEN
        ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ${DML} ON TABLES FROM platform_api;
        ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE USAGE, SELECT, UPDATE ON SEQUENCES FROM platform_api;
        ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM platform_api;
        DROP OWNED BY platform_api;
        DROP ROLE platform_api;
      END IF;
    END;
    $$;
  `);
};
