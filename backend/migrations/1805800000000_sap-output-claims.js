/**
 * The SAP output pool's own tables: its configuration, the claims on its rows,
 * and the append-only log of every act on a claim (issue #715, ADR-0077).
 *
 * **Nothing here copies SAP.** The rows themselves stay in db `mtu`
 * (`sap.zppfacman`) and are read in place through the second pool (ADR-0055).
 * What the Platform stores is what is its own: which Team Leaders' declarations
 * form a pool, who claimed which row, and what was done to each claim.
 *
 *   - `production_sap_pools` is the configuration an administrator edits: the
 *     Section the rows are filed against, the Team Leaders' `employee_no`
 *     values (SAP `employee_id`), a work-centre prefix, and `valid_from` /
 *     `valid_to`. Setting `valid_to` is the cut-over to scanning.
 *   - `production_sap_claims` is one row per claim. The SAP key is
 *     `confirmation` + `counter`, never `file_name` + `row_no` (those change on
 *     a reload). A partial unique index allows at most one LIVE claim per key; a
 *     removed claim stays as history so the row can be claimed again. The row's
 *     mã, lô, quantity, declared instant and Shift are snapshotted at claim time
 *     so a person's total reads without the second database. `state` is `live`
 *     or `removed`; a void claim (SAP dropped the row) is computed on read and
 *     never stored.
 *   - `production_sap_claim_log` is append-only: a trigger refuses UPDATE and
 *     DELETE for every role.
 *
 * Deny-all RLS floor on all three (ADR-0004). Forward-only, backward-compatible
 * (new tables), per ADR-0007.
 */

exports.shorthands = undefined;

const TABLES = ['production_sap_pools', 'production_sap_claims', 'production_sap_claim_log'];

exports.up = (pgm) => {
  pgm.sql(`
    CREATE TABLE IF NOT EXISTS production_sap_pools (
      id                       BIGINT      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      site_id                  BIGINT      NOT NULL REFERENCES sites (id),
      org_unit_id              BIGINT      NOT NULL REFERENCES org_units (id),
      team_leader_employee_nos TEXT[]      NOT NULL CHECK (cardinality(team_leader_employee_nos) >= 1),
      work_centre_prefix       TEXT        NOT NULL CHECK (work_centre_prefix <> ''),
      valid_from               DATE        NOT NULL,
      valid_to                 DATE,
      created_at               TIMESTAMPTZ NOT NULL DEFAULT now(),
      updated_at               TIMESTAMPTZ NOT NULL DEFAULT now(),
      created_by               BIGINT,
      updated_by               BIGINT,
      CONSTRAINT production_sap_pools_window_check
        CHECK (valid_to IS NULL OR valid_to >= valid_from)
    )
  `);
  pgm.sql(`
    CREATE INDEX IF NOT EXISTS production_sap_pools_org_unit_idx
      ON production_sap_pools (org_unit_id, valid_from)
  `);

  pgm.sql(`
    CREATE TABLE IF NOT EXISTS production_sap_claims (
      id                    BIGINT        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      pool_id               BIGINT        NOT NULL REFERENCES production_sap_pools (id),
      confirmation          BIGINT        NOT NULL,
      counter               BIGINT        NOT NULL,
      employee_id           BIGINT        NOT NULL REFERENCES employees (id),
      claimed_by_account_id BIGINT        NOT NULL REFERENCES app_users (id),
      state                 TEXT          NOT NULL DEFAULT 'live',
      shift_instance_id     BIGINT        NOT NULL REFERENCES shift_instances (id),
      production_date       DATE          NOT NULL,
      work_centre           TEXT,
      product_code          TEXT,
      batch                 TEXT,
      quantity              NUMERIC(18,4) NOT NULL DEFAULT 0,
      declared_at           TIMESTAMPTZ   NOT NULL,
      claimed_at            TIMESTAMPTZ   NOT NULL DEFAULT now(),
      removed_at            TIMESTAMPTZ,
      removed_by_account_id BIGINT        REFERENCES app_users (id),
      CONSTRAINT production_sap_claims_state_check CHECK (state IN ('live', 'removed')),
      CONSTRAINT production_sap_claims_removed_check
        CHECK ((state = 'removed') = (removed_at IS NOT NULL))
    )
  `);
  pgm.sql(`
    CREATE UNIQUE INDEX IF NOT EXISTS production_sap_claims_live_key_unique
      ON production_sap_claims (confirmation, counter) WHERE state = 'live'
  `);
  pgm.sql(`
    CREATE INDEX IF NOT EXISTS production_sap_claims_employee_day_idx
      ON production_sap_claims (employee_id, production_date) WHERE state = 'live'
  `);
  pgm.sql(`
    CREATE INDEX IF NOT EXISTS production_sap_claims_shift_idx
      ON production_sap_claims (shift_instance_id)
  `);

  pgm.sql(`
    CREATE TABLE IF NOT EXISTS production_sap_claim_log (
      id                 BIGINT      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      claim_id           BIGINT      NOT NULL REFERENCES production_sap_claims (id),
      action             TEXT        NOT NULL CHECK (action IN ('claim', 'remove', 'reassign')),
      by_account_id      BIGINT      NOT NULL REFERENCES app_users (id),
      from_employee_id   BIGINT      REFERENCES employees (id),
      to_employee_id     BIGINT      REFERENCES employees (id),
      created_at         TIMESTAMPTZ NOT NULL DEFAULT now()
    )
  `);
  pgm.sql(`
    CREATE INDEX IF NOT EXISTS production_sap_claim_log_claim_idx
      ON production_sap_claim_log (claim_id, id)
  `);
  pgm.sql(`
    CREATE OR REPLACE FUNCTION production_sap_claim_log_append_only() RETURNS trigger
    LANGUAGE plpgsql AS $$
    BEGIN
      RAISE EXCEPTION 'production_sap_claim_log is append-only';
    END;
    $$
  `);
  pgm.sql('REVOKE EXECUTE ON FUNCTION production_sap_claim_log_append_only() FROM PUBLIC');
  pgm.sql('DROP TRIGGER IF EXISTS production_sap_claim_log_append_only ON production_sap_claim_log');
  pgm.sql(`
    CREATE TRIGGER production_sap_claim_log_append_only
      BEFORE UPDATE OR DELETE ON production_sap_claim_log
      FOR EACH ROW EXECUTE FUNCTION production_sap_claim_log_append_only()
  `);

  pgm.sql(`SELECT attach_updated_at('production_sap_pools')`);
  pgm.sql(`SELECT attach_actor_columns('production_sap_pools')`);

  for (const table of TABLES) {
    pgm.sql(`ALTER TABLE ${table} ENABLE ROW LEVEL SECURITY`);
  }
};

exports.down = (pgm) => {
  // Forward-only in production per ADR-0007; for local development only.
  pgm.sql('DROP TABLE IF EXISTS production_sap_claim_log');
  pgm.sql('DROP FUNCTION IF EXISTS production_sap_claim_log_append_only()');
  pgm.sql('DROP TABLE IF EXISTS production_sap_claims');
  pgm.sql('DROP TABLE IF EXISTS production_sap_pools');
};
