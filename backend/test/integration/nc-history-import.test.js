/*
 * The historic non-conformance importer (dev/import-nc-history.mjs) against a
 * real database: it loads synthetic rows as closed, imported Non-conformances,
 * and a second run inserts nothing. Runs in a SCRATCH database (created,
 * migrated and dropped here, never the shared one). Needs DATABASE_URL pointing
 * at a Postgres whose role may CREATE DATABASE, as the local compose stack's
 * does. All rows are synthetic.
 */

const test = require('node:test');
const assert = require('node:assert');
const path = require('node:path');
const os = require('node:os');
const fs = require('node:fs');
const { Client, Pool } = require('pg');
const { runner } = require('node-pg-migrate');
const { ownerUrl } = require('../helpers/owner');

const scratchName = `platform_nc_import_${process.pid}`;
let admin;
let scratch;
let importer;
let db;
let tmp;
let accountId;

const NC_HEADER = 'nc_id,file_name,row_no,label_no,issue_date,reference,batch_no,qty,judge,defect,description,failure_mode,car,machine_raw,sampling_size,ng_qty,leader,operator,family,source,qty_unit,area';
const NC_ROWS = [
  '1-A,f1.xlsx,2,L1,2025-09-17,BAG1,B-1,1800,NG,Hole,"two holes\nsecond line",Appearance,OB,m1,50,3,An Binh,Op One,SC,OQC,pcs,',
  '1-B,f1.xlsx,3,L2,2025-09-17,BAG2,B-2,,NG,Strange new defect,no number,Appearance,OB,,50,,Nobody,,VSC,IPQC,pcs,',
  '1-C,f1.xlsx,4,L3,2025-10-01,BAG3,B-3,40,NG,hole,third,Appearance,Q26002,ZZ9,50,0,,,MONO,CUS,m,Cutting',
  '1-D,f1.xlsx,5,L4,2025-10-02,BAG4,B-4,10,OK,Hole,passed,Appearance,OB,m1,50,0,,,SC,OQC,pcs,'
];
const DEFECT_CSV = 'car,defect_en,defect_vi,file_name\nQ26001,Hole,Lủng,x\nQ26002,Wrong label,sai nhãn,x\nQ26026,BrokenFrayed yarn raschel,,x\nQ26039,NG Air blower,,x\nQ26044,Missing a bag,,x\n';

function writeCsv(name, text) {
  const file = path.join(tmp, name);
  fs.writeFileSync(file, text);
  return file;
}

test.before(async () => {
  const url = new URL(ownerUrl());
  admin = new Pool({ connectionString: url.toString(), max: 1 });
  await admin.query(`CREATE DATABASE ${scratchName}`);
  url.pathname = `/${scratchName}`;
  process.env.DATABASE_URL = url.toString();

  const migrationClient = new Client({ connectionString: url.toString() });
  await migrationClient.connect();
  try {
    await runner({
      dbClient: migrationClient,
      dir: path.join(__dirname, '..', '..', 'migrations'),
      direction: 'up',
      migrationsTable: 'pgmigrations',
      log: () => {}
    });
  } finally {
    await migrationClient.end();
  }

  scratch = new Pool({ connectionString: url.toString(), max: 1 });
  await scratch.query(`INSERT INTO sites (code, name, timezone) VALUES ('TST', 'Test site', 'Asia/Ho_Chi_Minh')`);
  for (const [code, type] of [['SC-CUTTING-MTU', 'area'], ['SC', 'section'], ['TX', 'section']]) {
    await scratch.query(
      `INSERT INTO org_units (site_id, code, name, unit_type) SELECT id, $1, $1, $2 FROM sites WHERE code = 'TST'`,
      [code, type]
    );
  }
  await scratch.query(`INSERT INTO assets (org_unit_id, code, name) SELECT id, 'M1', 'M1' FROM org_units WHERE code = 'SC-CUTTING-MTU'`);
  const { rows: [account] } = await scratch.query(
    `INSERT INTO app_users (email, display_name, is_active, approval_status) VALUES ('importer@example.test', 'Importer', true, 'approved') RETURNING id`
  );
  accountId = String(account.id);
  const { rows: [bag] } = await scratch.query(`SELECT count(*)::int AS n FROM units_of_measure WHERE code IN ('EA', 'M')`);
  assert.strictEqual(bag.n, 2, 'the baseline seeds the EA and M units');

  tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'nc-import-'));
  importer = await import('../../../dev/import-nc-history.mjs');
  db = require('../../src/platform/db');
});

test.after(async () => {
  if (db) await db.closePool();
  if (scratch) await scratch.end();
  if (admin) {
    // Pool.end() resolves as soon as client.end() is called, before the sockets
    // close. DROP ... WITH (FORCE) would then kill a backend that is still
    // closing, and its 57P01 error crashes the process. Wait for the backends
    // to be gone first, and fail loudly if they never are.
    const deadline = Date.now() + 10000;
    let count;
    for (;;) {
      const { rows: [row] } = await admin.query('SELECT count(*)::int AS n FROM pg_stat_activity WHERE datname = $1', [scratchName]);
      count = row.n;
      if (count === 0) break;
      if (Date.now() >= deadline) {
        throw new Error(`${count} backend(s) still connected to ${scratchName} after 10s`);
      }
      await new Promise((resolve) => setTimeout(resolve, 50));
    }
    await admin.query(`DROP DATABASE IF EXISTS ${scratchName} WITH (FORCE)`);
    await admin.end();
  }
  if (tmp) fs.rmSync(tmp, { recursive: true, force: true });
});

const args = () => ({
  ncCsv: writeCsv('nc.csv', `${NC_HEADER}\n${NC_ROWS.join('\n')}\n`),
  defectCsv: writeCsv('defects.csv', DEFECT_CSV),
  accountId,
  log: () => {}
});

test('a dry run reports and writes nothing', async () => {
  const result = await importer.runImport({ ...args(), write: false });
  assert.strictEqual(result.toInsert, 3);
  const { rows: [r] } = await scratch.query('SELECT count(*)::int AS n FROM quality_issues');
  assert.strictEqual(r.n, 0);
});

test('--write inserts the NG rows as closed imports, and a second run inserts 0', async () => {
  const first = await importer.runImport({ ...args(), write: true });
  assert.strictEqual(first.inserted, 3);
  assert.strictEqual(first.products, 4);
  assert.strictEqual(first.codes, 6); // 5 curated + 1 QLNC
  assert.strictEqual(first.openBefore, first.openAfter);

  const { rows } = await scratch.query(
    `SELECT q.issue_no, q.status, q.source, q.external_ref, q.quantity_affected::float AS qty, q.quantity_dispositioned::float AS disp,
            q.closed_at = q.detected_at AS closed_on_detection, q.uom_code, q.detection_point, q.recorded_by_account_id,
            to_char(q.detected_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD HH24:MI') AS at, d.code AS defect, o.code AS unit,
            a.code AS asset, p.code AS product, q.description
       FROM quality_issues q
       JOIN defect_codes d ON d.id = q.defect_code_id JOIN org_units o ON o.id = q.org_unit_id JOIN products p ON p.id = q.product_id
       LEFT JOIN assets a ON a.id = q.asset_id
      ORDER BY q.issue_no`
  );
  assert.deepStrictEqual(rows.map((r) => r.external_ref), ['1-A', '1-B', '1-C']);
  assert.deepStrictEqual(rows.map((r) => r.issue_no), ['NC-TST-2025-00001', 'NC-TST-2025-00002', 'NC-TST-2025-00003']);
  for (const r of rows) {
    assert.strictEqual(r.status, 'closed');
    assert.strictEqual(r.source, 'import');
    assert.strictEqual(r.qty, r.disp);
    assert.strictEqual(r.closed_on_detection, true);
    assert.strictEqual(r.recorded_by_account_id, null);
  }
  const [a, b, c] = rows;
  assert.strictEqual(a.at, '2025-09-17 08:00');
  assert.strictEqual(a.qty, 3);
  assert.strictEqual(a.asset, 'M1');
  assert.strictEqual(a.defect, 'Q26001');
  assert.strictEqual(a.unit, 'SC-CUTTING-MTU');
  assert.match(a.description, /operator Op One/);
  assert.match(a.description, /leader An Binh/); // no such Employee: named in the text, detected_by stays NULL
  assert.strictEqual(b.qty, 1);
  assert.match(b.description, /\(file gốc không ghi số lượng\)/);
  assert.match(b.defect, /^QLNC-001$/);
  assert.strictEqual(b.unit, 'TX'); // VSC family fallback
  assert.strictEqual(b.product, 'FAM-VSC');
  assert.strictEqual(c.defect, 'Q26002'); // car column wins over the defect text
  assert.strictEqual(c.qty, 40);
  assert.strictEqual(c.uom_code, 'M');
  assert.strictEqual(c.detection_point, 'customer');
  assert.strictEqual(c.unit, 'SC-CUTTING-MTU'); // area Cutting, machine ZZ9 is not an asset
  assert.match(c.description, /máy ZZ9/);

  const before = await scratch.query('SELECT (SELECT count(*) FROM quality_issues)::int AS i, (SELECT count(*) FROM products)::int AS p, (SELECT count(*) FROM defect_codes)::int AS d');
  const second = await importer.runImport({ ...args(), write: true });
  assert.strictEqual(second.toInsert, 0);
  assert.strictEqual(second.inserted, 0);
  assert.strictEqual(second.products, 0);
  assert.strictEqual(second.codes, 0);
  const after = await scratch.query('SELECT (SELECT count(*) FROM quality_issues)::int AS i, (SELECT count(*) FROM products)::int AS p, (SELECT count(*) FROM defect_codes)::int AS d');
  assert.deepStrictEqual(after.rows[0], before.rows[0]);
});

test('an unmappable row fails the run and writes nothing', async () => {
  const bad = { ...args(), ncCsv: writeCsv('bad.csv', `${NC_HEADER}\n1-Z,f.xlsx,2,L9,2025-11-01,,B,5,NG,Hole,x,Appearance,OB,,50,2,,,ZZ,OQC,pcs,\n`), write: true };
  await assert.rejects(() => importer.runImport(bad), /cannot be mapped/);
  const { rows: [r] } = await scratch.query(`SELECT count(*)::int AS n FROM quality_issues WHERE external_ref = '1-Z'`);
  assert.strictEqual(r.n, 0);
});

test('the migration refuses to build its index over duplicate references', async () => {
  const migration = require('../../migrations/1805000000000_quality-issues-external-ref-index');
  const sqls = [];
  migration.up({ sql: (s) => sqls.push(s) });
  assert.strictEqual(sqls.length, 2);
  await scratch.query('DROP INDEX quality_issues_external_ref_idx');
  await scratch.query(`ALTER TABLE quality_issues DISABLE TRIGGER USER`);
  await scratch.query(
    `INSERT INTO quality_issues (issue_no, org_unit_id, product_id, defect_code_id, detection_point, quantity_affected, uom_code, source, external_ref)
     SELECT 'DUP-' || g, org_unit_id, product_id, defect_code_id, detection_point, quantity_affected, uom_code, source, external_ref
       FROM quality_issues, generate_series(1, 1) g WHERE external_ref = '1-A'`
  );
  await assert.rejects(() => scratch.query(sqls[0]), /duplicate \(source, external_ref\)/);
  await scratch.query(`DELETE FROM quality_issues WHERE issue_no LIKE 'DUP-%'`);
  await scratch.query(sqls[0]);
  await scratch.query(sqls[1]);
});

test('an incremental run reuses an existing QLNC code and numbers new strings after it', async () => {
  await scratch.query(`INSERT INTO defect_codes (code, name, defect_category, default_severity) VALUES ('QLNC-007', 'Known odd defect', 'product', 'minor')`);
  const { rows: before } = await scratch.query(`SELECT code, name FROM defect_codes ORDER BY code`);
  const ncCsv = writeCsv('incr.csv', `${NC_HEADER}\n` + [
    '2-A,f2.xlsx,2,L1,2025-11-03,BAG5,B-5,5,NG,known odd defect,x,Appearance,OB,,50,2,,,SC,OQC,pcs,',
    '2-B,f2.xlsx,3,L2,2025-11-03,BAG6,B-6,5,NG,Brand new odd defect,y,Appearance,OB,,50,2,,,SC,OQC,pcs,',
    // curated car: its odd string sorts before the others but must not create or number a QLNC code
    '2-C,f2.xlsx,4,L3,2025-11-03,BAG7,B-7,5,NG,Aaa only on curated rows,z,Appearance,Q26002,,50,2,,,SC,OQC,pcs,'
  ].join('\n') + '\n');
  const lines = [];
  await importer.runImport({ ...args(), ncCsv, log: (l) => lines.push(l), write: false });
  assert.ok(lines.includes('QLNC codes reused from the app: 1'));
  await importer.runImport({ ...args(), ncCsv, write: true });
  const { rows } = await scratch.query(
    `SELECT q.external_ref, d.code FROM quality_issues q JOIN defect_codes d ON d.id = q.defect_code_id WHERE q.external_ref IN ('2-A', '2-B') ORDER BY q.external_ref`
  );
  assert.deepStrictEqual(rows.map((r) => r.code), ['QLNC-007', 'QLNC-008']);
  const { rows: after } = await scratch.query(`SELECT code, name FROM defect_codes ORDER BY code`);
  const added = after.filter((a) => !before.some((b) => b.code === a.code));
  assert.deepStrictEqual(added, [{ code: 'QLNC-008', name: 'Brand new odd defect' }]);
  assert.ok(!after.some((a) => a.name === 'Aaa only on curated rows'));
  const { rows: [c] } = await scratch.query(
    `SELECT d.code FROM quality_issues q JOIN defect_codes d ON d.id = q.defect_code_id WHERE q.external_ref = '2-C'`
  );
  assert.strictEqual(c.code, 'Q26002');
  for (const b of before) assert.deepStrictEqual(after.find((a) => a.code === b.code), b);
});
