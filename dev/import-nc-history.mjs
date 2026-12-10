#!/usr/bin/env node
/*
 * One-off import of the historic non-conformance log (the plant's quality
 * spreadsheets, kept in a reporting database as `quality.nc_issue` and
 * `quality.nc_defect_code`) into `quality_issues`. Preview by default; `--write`
 * loads. One transaction, all or nothing, audit actor set with `withActor` from
 * the backend's own db module. The pure mapping lives in
 * dev/nc-history-mapping.mjs (unit-tested); this file is the database half.
 *
 *   # preview: reads the database, writes nothing
 *   DATABASE_URL=postgresql://... node dev/import-nc-history.mjs --account-id 2 \
 *       --nc-csv nc_issue.csv --defect-csv nc_defect_code.csv
 *   # load
 *   DATABASE_URL=postgresql://... node dev/import-nc-history.mjs --account-id 2 \
 *       --nc-csv nc_issue.csv --defect-csv nc_defect_code.csv --write
 *
 * Options
 *   --nc-csv <file>       required. `\copy` of quality.nc_issue WITH CSV HEADER.
 *   --defect-csv <file>   required. `\copy` of quality.nc_defect_code WITH CSV HEADER.
 *   --account-id <n>      required. The Account the audit trail names; must exist,
 *                         be active and approved.
 *   --backend-dir <dir>   where src/ lives. Default: auto-detected, either
 *                         ../backend (repo) or .. (the image, /app).
 *   --dry-run (default) | --write
 *
 * ## What is imported
 *
 * Rows with judge = 'OK' are skipped (they record a sample that passed). Every
 * judge = 'NG' row becomes one closed Non-conformance, issue number from
 * `next_document_number('NC', <site code>, <year>)` assigned in
 * (detected_at, nc_id) order, source = 'import', external_ref = nc_id,
 * recorded_by_account_id NULL.
 *
 * Quantity: `ng_qty` is the number of defective pieces found (against
 * `sampling_size` or the lot, where `ng_rate = ng_qty / sampling_size`), while
 * `qty` is the size of the lot inspected. quantity_affected is therefore ng_qty
 * when > 0, else qty when > 0, else 1 - and then the description says
 * "(file gốc không ghi số lượng)".
 *
 * Status: closed, closed_at = detected_at, quantity_dispositioned =
 * quantity_affected. History must not add to the open/contained backlog, and the
 * report shows that count before and after. detected_at is the issue date at
 * 08:00 Asia/Ho_Chi_Minh; the table has no plant-date or shift column of its
 * own, the `fill_shift_instance` trigger derives the shift instance.
 *
 * Product: one per family (FAM-SC, FAM-VSC, FAM-MONO, FAM-DURA), upserted.
 * Defect code: the curated Q26xxx codes (as many as the defect CSV has) are
 * upserted; a Q26xxx in the row's
 * `car` wins; otherwise the defect string is normalised and matched to a curated
 * code, then the static ALIASES table, then a QLNC-nnn code already in the app
 * with that normalised name (reused), else it becomes its own new QLNC-nnn code,
 * numbered by sorted normalised string after the app's highest QLNC number (so
 * an incremental run never reuses a taken number); a QLNC code is created only
 * when some row points at it, so strings on rows whose `car` is curated create none. A new code whose number is
 * already in defect_codes under a different name fails the run, before and again
 * inside the transaction. A source string that is not the code's
 * own name is kept in the description ("lỗi gốc: ..."), so no defect text is lost.
 * Org unit: the machine's asset, else the area, else the family (all by code).
 * The description also carries bag code, machine (when not an asset), leader
 * (when not exactly one Employee) and operator.
 *
 * ## Re-running
 *
 * Issues are inserted WHERE NOT EXISTS (source 'import', same external_ref),
 * catalogue rows ON CONFLICT DO NOTHING: a second --write inserts 0 of
 * everything. A row that cannot be mapped fails the run and rolls everything back.
 *
 * ## On production, inside the backend container
 *
 * See docs/nc-history-import.md. The container already has DATABASE_URL.
 */

import { readFileSync, existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';
import {
  parseCsvObjects, selectRows, resolveDefects, existingQlncIndex, qlncCollisions, buildCodeTexts, buildFamilyTags, ambiguities, curatedCodeRow, mapRow, normalise, oneLine,
  ALIASES, FAMILY_PRODUCT, FAMILY_NAME
} from './nc-history-mapping.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const NC_COLUMNS = ['nc_id', 'file_name', 'label_no', 'issue_date', 'reference', 'batch_no', 'qty', 'judge', 'defect', 'description', 'car', 'machine_raw', 'ng_qty', 'leader', 'operator', 'family', 'source', 'qty_unit', 'area'];
const DEFECT_COLUMNS = ['car', 'defect_en', 'defect_vi'];

function fail(message) {
  throw new Error(message);
}

export function parseArgs(argv) {
  const args = { write: false };
  const valueOf = (i, name) => {
    if (i + 1 >= argv.length || argv[i + 1].startsWith('--')) fail(`${name} needs a value`);
    return argv[i + 1];
  };
  for (let i = 0; i < argv.length; i += 1) {
    const a = argv[i];
    if (a === '--write') args.write = true;
    else if (a === '--dry-run') args.write = false;
    else if (a === '--account-id') args.accountId = valueOf(i++, a);
    else if (a === '--nc-csv') args.ncCsv = valueOf(i++, a);
    else if (a === '--defect-csv') args.defectCsv = valueOf(i++, a);
    else if (a === '--backend-dir') args.backendDir = valueOf(i++, a);
    else fail(`unknown argument ${a}`);
  }
  if (args.accountId === undefined || !/^[1-9]\d*$/.test(args.accountId)) fail('--account-id <positive integer> is required');
  if (!args.ncCsv) fail('--nc-csv <file> is required');
  if (!args.defectCsv) fail('--defect-csv <file> is required');
  return args;
}

function loadBackend(explicit) {
  const candidates = explicit ? [path.resolve(explicit)] : [path.join(here, '..', 'backend'), path.join(here, '..')];
  const dir = candidates.find((d) => existsSync(path.join(d, 'src', 'platform', 'db.js')));
  if (!dir) fail(`Cannot find the backend (src/platform/db.js) under:\n  ${candidates.join('\n  ')}\nPass --backend-dir.`);
  const req = createRequire(path.join(dir, 'package.json'));
  return { dir, db: req('./src/platform/db') };
}

function readCsv(file, columns, label) {
  let text;
  try {
    text = readFileSync(path.resolve(file), 'utf8');
  } catch (error) {
    if (error.code === 'ENOENT') fail(`No CSV at ${file}`);
    throw error;
  }
  return parseCsvObjects(text, columns, label);
}

const tally = (items, key) => {
  const m = new Map();
  for (const it of items) m.set(key(it), (m.get(key(it)) ?? 0) + 1);
  return [...m.entries()].sort((a, b) => (a[0] < b[0] ? -1 : 1));
};

const OPEN_COUNT_SQL = "SELECT count(*)::int AS n FROM quality_issues WHERE status IN ('open', 'contained')";

/*
 * Runs the import. `log` receives each report line. Returns the figures, so a
 * test can assert them. Throws (and, with write, rolls back) on any failure.
 */
export async function runImport({ ncCsv, defectCsv, accountId, write = false, backendDir, log = console.log }) {
  const { db, dir } = loadBackend(backendDir);
  if (!process.env.DATABASE_URL) fail('DATABASE_URL is required.');
  const pool = db.getPool();
  const allRows = readCsv(ncCsv, NC_COLUMNS, 'nc csv');
  const curated = readCsv(defectCsv, DEFECT_COLUMNS, 'defect csv');
  const curatedCodes = new Set(curated.map((c) => c.car.trim()));
  if (curatedCodes.size !== curated.length) fail('defect csv: a car code appears twice');
  const rows = selectRows(allRows);

  const { rows: accounts } = await pool.query('SELECT id::text AS id, email, is_active, approval_status FROM app_users WHERE id = $1', [accountId]);
  if (accounts.length === 0) fail(`Account ${accountId} does not exist.`);
  if (!accounts[0].is_active) fail(`Account ${accountId} is not active.`);
  if (accounts[0].approval_status !== 'approved') fail(`Account ${accountId} is ${accounts[0].approval_status}, not approved.`);

  // Reference data, by code.
  const { rows: assetRows } = await pool.query(
    'SELECT upper(btrim(a.code)) AS k, a.code AS asset_code, o.code AS org_unit_code FROM assets a JOIN org_units o ON o.id = a.org_unit_id'
  );
  const assets = new Map(assetRows.map((r) => [r.k, { assetCode: r.asset_code, orgUnitCode: r.org_unit_code }]));
  const { rows: empRows } = await pool.query('SELECT id::text AS id, display_name FROM employees WHERE display_name IS NOT NULL');
  const employeesByName = new Map();
  for (const e of empRows) employeesByName.set(e.display_name, [...(employeesByName.get(e.display_name) ?? []), e.id]);

  // QLNC codes already in the app are reused by name; new ones are numbered after its highest.
  const { rows: qlncRows } = await pool.query("SELECT code, name FROM defect_codes WHERE code LIKE 'QLNC-%'");
  const { existing, nextQlnc, names: existingNames } = existingQlncIndex(qlncRows);
  // Rows with a curated code in `car` never resolve by defect string (mapRow), so they must not create QLNC codes.
  const byString = rows.filter((r) => !curatedCodes.has(String(r.car ?? '').trim()));
  const { byKey, qlnc } = resolveDefects(byString, curated, { existing, nextQlnc });
  const codeTexts = buildCodeTexts(curated, qlnc);
  for (const [code, name] of existingNames) codeTexts.set(code, new Set([name]));
  const ctx = { defects: byKey, curatedCodes, codeTexts, familyTags: buildFamilyTags(curated), assets, employeesByName };

  const mapped = rows.map((r) => ({ row: r, ...mapRow(r, ctx) }));
  const failures = mapped.filter((m) => !m.ok);
  const values = mapped.filter((m) => m.ok).map((m) => m.value);

  // Org units and Sites the rows need.
  const unitCodes = [...new Set(values.map((v) => v.orgUnitCode))].sort();
  const { rows: unitRows } = await pool.query(
    'SELECT o.id::text AS id, o.code, o.is_active, s.code AS site FROM org_units o JOIN sites s ON s.id = o.site_id WHERE o.code = ANY($1)',
    [unitCodes]
  );
  const units = new Map();
  for (const u of unitRows) units.set(u.code, [...(units.get(u.code) ?? []), u]);
  for (const code of unitCodes) {
    const found = units.get(code) ?? [];
    if (found.length !== 1) failures.push({ errors: [`Org Unit ${code} matches ${found.length} rows`] });
    else if (!found[0].is_active) failures.push({ errors: [`Org Unit ${code} is not active`] });
  }
  const { rows: existingRows } = await pool.query("SELECT external_ref FROM quality_issues WHERE source = 'import' AND external_ref = ANY($1)", [values.map((v) => v.ncId)]);
  const present = new Set(existingRows.map((r) => r.external_ref));
  const toInsert = values.filter((v) => !present.has(v.ncId));
  const openBefore = (await pool.query(OPEN_COUNT_SQL)).rows[0].n;

  // ---- report ----
  const section = (title, entries) => {
    log(`\n${title}`);
    for (const [k, n] of entries) log(`  ${String(k).padEnd(28)} ${n}`);
  };
  const strings = new Map();
  for (const r of allRows) strings.set(r.defect, (strings.get(r.defect) ?? 0) + 1);
  const direct = [...strings.keys()].filter((s) => normalise(oneLine(s)) && resolveDefects([{ defect: s }], curated).byKey.get(normalise(oneLine(s)))?.kind === 'curated');
  const noQty = allRows.filter((r) => !(Number(r.qty) > 0) && !(Number(r.ng_qty) > 0));
  const machineOf = (r) => String(r.machine_raw ?? '').trim();
  log(`${write ? 'WRITE' : 'DRY RUN'}. ${allRows.length} rows read from ${ncCsv}, ${curated.length} curated codes from ${defectCsv}`);
  log(`Backend ${dir}; Actor ${accounts[0].id} ${accounts[0].email}`);
  log('\nSource facts (all rows)');
  log(`  judge ${tally(allRows, (r) => r.judge).map(([k, n]) => `${k} ${n}`).join(' / ')}`);
  log(`  source ${tally(allRows, (r) => r.source).map(([k, n]) => `${k} ${n}`).join(' / ')}`);
  log(`  family ${tally(allRows, (r) => r.family).sort((a, b) => b[1] - a[1]).map(([k, n]) => `${k} ${n}`).join(' / ')}`);
  log(`  qty_unit ${tally(allRows, (r) => r.qty_unit).sort((a, b) => b[1] - a[1]).map(([k, n]) => `${k} ${n}`).join(' / ')}`);
  log(`  distinct defect strings ${strings.size}; ${direct.length} match a curated code, ${strings.size - direct.length} (${[...strings].filter(([s]) => !direct.includes(s)).reduce((a, [, n]) => a + n, 0)} rows) do not`);
  log(`  rows with no quantity ${noQty.length} (of the NG rows imported: ${rows.filter((r) => !(Number(r.qty) > 0) && !(Number(r.ng_qty) > 0)).length})`);
  const matched = allRows.filter((r) => assets.has(machineOf(r).toUpperCase()));
  log(`  machine: ${matched.length} rows match ${new Set(matched.map((r) => machineOf(r).toUpperCase())).size} assets; ${allRows.filter((r) => machineOf(r) && !assets.has(machineOf(r).toUpperCase())).length} name other machines; ${allRows.filter((r) => !machineOf(r)).length} empty`);
  log(`\nRows: ${allRows.length} read, ${allRows.length - rows.length} skipped (judge OK), ${values.length} mapped`);
  section('By product', tally(values, (v) => v.productCode));
  section('By defect code kind', tally(values, (v) => v.defectKind));
  section('By org unit (code)', tally(values, (v) => v.orgUnitCode));
  section('By detection point', tally(values, (v) => v.detectionPoint));
  section('By unit of measure', tally(values, (v) => v.uomCode));
  section('By quantity rule', tally(values, (v) => v.quantityRule));
  section('By status', [['closed', values.length]]);
  log(`\nAssets set on ${values.filter((v) => v.assetCode).length} rows; detected_by set on ${values.filter((v) => v.detectedBy).length} rows`);
  log(`\nMapping failures ${failures.length}`);
  for (const f of failures) log(`  ${f.value?.ncId ?? ''} ${f.errors.join('; ')}`);
  log(`\nTo insert ${toInsert.length}, already present ${values.length - toInsert.length}`);
  const ambiguous = ambiguities(rows.filter((r) => !curatedCodes.has(String(r.car ?? '').trim())), curated);
  log(`\nAmbiguous defect strings (match several curated codes; the one tagged with the row's family wins, else the lowest code) ${ambiguous.length}`);
  for (const a of ambiguous) {
    log(`  ${[...a.spellings].map((s) => JSON.stringify(s)).join(' | ')}  candidates ${a.candidates.join(', ')}`);
    for (const [family, rec] of [...a.chosen.entries()].sort()) log(`      family ${family}: ${rec.code} (${rec.rows} rows)`);
  }
  log('\nAlias table');
  for (const [text, code, why] of ALIASES) log(`  "${text}" -> ${code}  (${why})`);
  log(`\nQLNC codes (${qlnc.length})`);
  for (const q of qlnc) log(`  ${q.code}  ${q.spellings.map((s) => JSON.stringify(s)).join(' | ')}`);
  log(`QLNC codes reused from the app: ${new Set([...byKey.values()].filter((d) => d.kind === 'existing').map((d) => d.code)).size}`);

  // Defence in depth: a code to create must not already name something else.
  const collisionMessage = (hits) => `QLNC code(s) already taken in defect_codes under a different name; nothing written: ${hits.map((h) => `${h.code} is "${h.dbName}" in the database, intended "${h.name}"`).join('; ')}`;
  const checkCollisions = async (queryable) => {
    const { rows: dbRows } = await queryable.query('SELECT code, name FROM defect_codes WHERE code = ANY($1)', [qlnc.map((q) => q.code)]);
    const hits = qlncCollisions(qlnc, dbRows);
    if (hits.length > 0) fail(collisionMessage(hits));
  };
  await checkCollisions(pool);

  log(`\nOpen/contained before ${openBefore}`);

  if (failures.length > 0) fail(`${failures.length} row(s) cannot be mapped; nothing written.`);

  if (!write) {
    log('Open/contained after  (unchanged in a dry run)');
    log('\nDry run: nothing written. Add --write to load.');
    return { read: allRows.length, mapped: values.length, toInsert: toInsert.length, inserted: 0, products: 0, codes: 0, openBefore, openAfter: openBefore, failures: 0, qlnc: qlnc.length };
  }

  const summary = await db.withActor(accountId, async (client) => {
    let products = 0;
    for (const [family, code] of Object.entries(FAMILY_PRODUCT)) {
      const r = await client.query(
        `INSERT INTO products (code, name, product_type, uom_code) VALUES ($1, $2, 'finished', 'EA') ON CONFLICT (code) DO NOTHING`,
        [code, `${FAMILY_NAME[family]} family (historic NC import)`]
      );
      products += r.rowCount;
    }
    await checkCollisions(client);
    let codes = 0;
    const catalogue = [...curated.map(curatedCodeRow), ...qlnc.map((q) => ({ code: q.code, name: q.name }))];
    for (const c of catalogue) {
      const r = await client.query(
        `INSERT INTO defect_codes (code, name, defect_category, default_severity) VALUES ($1, $2, 'product', 'minor') ON CONFLICT (code) DO NOTHING`,
        [c.code, c.name]
      );
      codes += r.rowCount;
    }
    const { rows: pr } = await client.query('SELECT code, id::text AS id FROM products WHERE code = ANY($1)', [Object.values(FAMILY_PRODUCT)]);
    const productId = new Map(pr.map((r) => [r.code, r.id]));
    const { rows: dr } = await client.query('SELECT code, id::text AS id, default_severity FROM defect_codes WHERE code = ANY($1)', [[...catalogue.map((c) => c.code), ...existingNames.keys()]]);
    const defectId = new Map(dr.map((r) => [r.code, r]));
    const { rows: ar } = await client.query('SELECT upper(btrim(code)) AS k, id::text AS id FROM assets');
    const assetId = new Map(ar.map((r) => [r.k, r.id]));

    let inserted = 0;
    for (const v of toInsert) {
      const unit = units.get(v.orgUnitCode)[0];
      const defect = defectId.get(v.defectCode);
      if (!defect || !productId.get(v.productCode)) fail(`${v.ncId}: product or defect code missing after upsert`);
      const { rows: [{ issue_no: issueNo }] } = await client.query("SELECT next_document_number('NC', $1, $2::int) AS issue_no", [unit.site, Number(v.detectedDate.slice(0, 4))]);
      const r = await client.query(
        `INSERT INTO quality_issues (
           issue_no, org_unit_id, asset_id, product_id, lot_ref, defect_code_id, detection_point, severity,
           quantity_affected, quantity_dispositioned, uom_code, detected_at, detected_by, description,
           status, closed_at, source, external_ref)
         SELECT $1, $2, $3, $4, $5, $6, $7, $8, $9, $9, $10,
                (($11::date + time '08:00') AT TIME ZONE 'Asia/Ho_Chi_Minh'), $12, $13,
                'closed', (($11::date + time '08:00') AT TIME ZONE 'Asia/Ho_Chi_Minh'), 'import', $14
          WHERE NOT EXISTS (SELECT 1 FROM quality_issues WHERE source = 'import' AND external_ref = $14)`,
        [issueNo, unit.id, v.assetCode ? assetId.get(v.assetCode.toUpperCase().trim()) : null, productId.get(v.productCode), v.lotRef,
          defect.id, v.detectionPoint, defect.default_severity, v.quantity, v.uomCode, v.detectedDate, v.detectedBy, v.description, v.ncId]
      );
      inserted += r.rowCount;
    }
    const openAfter = (await client.query(OPEN_COUNT_SQL)).rows[0].n;
    if (openAfter !== openBefore) fail(`open/contained count changed from ${openBefore} to ${openAfter}; rolled back.`);
    return { products, codes, inserted, openAfter };
  });

  log(`Open/contained after  ${summary.openAfter}`);
  log(`\nWRITTEN: issues ${summary.inserted} / products ${summary.products} / defect codes ${summary.codes}`);
  return { read: allRows.length, mapped: values.length, toInsert: toInsert.length, failures: 0, qlnc: qlnc.length, openBefore, ...summary };
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const { db } = loadBackend(args.backendDir);
  try {
    await runImport(args);
  } finally {
    await db.closePool();
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  main().catch((error) => {
    console.error(`\nFAILED: ${error.message}`);
    process.exit(1);
  });
}
