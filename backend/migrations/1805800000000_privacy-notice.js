/**
 * The privacy notice's admin-editable facts, and who has acknowledged which
 * version of it.
 *
 * **Nothing is invented.** The company's legal name, address, the data
 * protection contact and the retention periods are facts an administrator
 * enters; until they do, every column is NULL (retention is an empty list) and
 * the API returns them as null so a client can show a placeholder rather than a
 * made-up value.
 *
 * **One row.** `privacy_notice_settings` holds exactly the row `id = 1`, forced
 * by a CHECK, and the row is created here so a read never has to handle "no
 * row". `notice_version` is bumped by an administrator when the notice changes
 * materially; an acknowledgement names the version it was given for, so a bump
 * makes every Account's earlier acknowledgement stop counting without deleting
 * the record of it.
 *
 * Backward-compatible per ADR-0007 (new tables only). The deny-all RLS floor is
 * switched on for both (ADR-0004); `platform_api` reaches them through the
 * default privileges of migration 1805700000000. No `down`: forward-only.
 */

exports.shorthands = undefined;

const TABLES = ['privacy_notice_settings', 'privacy_notice_acknowledgements'];

exports.up = (pgm) => {
  pgm.sql(`
    CREATE TABLE privacy_notice_settings (
      id                 BIGINT      PRIMARY KEY CHECK (id = 1),
      company_legal_name TEXT,
      company_address    TEXT,
      dpo_name           TEXT,
      dpo_email          TEXT,
      dpo_phone          TEXT,
      retention          JSONB       NOT NULL DEFAULT '[]'::jsonb,
      notice_version     INTEGER     NOT NULL DEFAULT 1 CHECK (notice_version >= 1),
      updated_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
      updated_by         BIGINT      REFERENCES app_users (id) ON DELETE SET NULL
    )
  `);
  pgm.sql('INSERT INTO privacy_notice_settings (id) VALUES (1)');

  pgm.sql(`
    CREATE TABLE privacy_notice_acknowledgements (
      id              BIGINT      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      app_user_id     BIGINT      NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
      notice_version  INTEGER     NOT NULL CHECK (notice_version >= 1),
      acknowledged_at TIMESTAMPTZ NOT NULL DEFAULT now(),
      CONSTRAINT privacy_notice_acknowledgements_user_version_unique
        UNIQUE (app_user_id, notice_version)
    )
  `);

  for (const table of TABLES) {
    pgm.sql(`ALTER TABLE ${table} ENABLE ROW LEVEL SECURITY`);
    pgm.sql(`SELECT attach_audit('${table}')`);
  }
};
