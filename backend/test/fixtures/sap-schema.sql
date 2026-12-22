-- A MIRROR of the two SAP tables the output claim pilot reads (issue #715,
-- ADR-0077), for the integration test only. The source of truth is the Windows
-- loader's schema `sap` in db `mtu`, owned by role etl_sap; columns and keys
-- below were taken from the real database. It is NOT a migration and must never
-- be run by `npm run migrate`: the Platform's database must not own this schema.
-- The Platform never writes to it; only the test seeds it.

CREATE SCHEMA sap;

CREATE TABLE sap.zppfacman_file (
  file_name  text PRIMARY KEY,
  file_size  bigint,
  file_mtime timestamptz,
  sha256     text,
  status     text,
  message    text,
  row_count  integer,
  min_date   date,
  max_date   date,
  loaded_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE sap.zppfacman (
  file_name        text NOT NULL REFERENCES sap.zppfacman_file (file_name) ON DELETE CASCADE,
  row_no           integer NOT NULL,
  mat_doc          text,
  confirmation     bigint,
  order_no         bigint,
  counter          bigint,
  batch            text,
  material         text,
  uom              text,
  part_reel        text,
  sap_user         text,
  time_cet         time,
  bun_1            text,
  currency         text,
  bun_2            text,
  scrap_description text,
  num_emp          bigint,
  material_desc    text,
  pc_sp            bigint,
  previous_w       bigint,
  ngql_m           text,
  employee_id      bigint,
  employee_name    text,
  work_center      text,
  text_1           text,
  text_2           text,
  yield            double precision,
  conversion       double precision,
  qty_kg           double precision,
  date_cet         date,
  scrap_kg         double precision,
  total_price      double precision,
  unit_price       double precision,
  period           bigint,
  PRIMARY KEY (file_name, row_no)
);

CREATE INDEX zppfacman_date_cet_idx ON sap.zppfacman (date_cet);
