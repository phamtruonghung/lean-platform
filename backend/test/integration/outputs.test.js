/*
 * Output declarations over HTTP (the card's "khai báo sản lượng"): opening a
 * carton from its tem, filling it with bag tems until the printed quantity is
 * covered, and reading a shift's declaration back — against a real database and
 * a real local session, the same seam as handovers.test.js (see that file's own
 * header).
 *
 * The payloads are the two symbols the owner's own tem photographs decoded to:
 * a fields symbol `*mã*lô*số lượng*đơn vị*kho*` and an identity symbol
 * `*mô tả*serial*`. Each test builds its serials under this process's pid so two
 * runs cannot collide on the schema-wide unique index, and every row this file
 * inserts is deleted again in `test.after()`, in foreign-key order.
 *
 * Needs a database with every migration applied. Set DATABASE_URL first — see
 * the README's Tests section.
 */

const test = require('node:test');
const assert = require('node:assert');
const { tokenFor } = require('../helpers/session');

const TIMEZONE = 'Asia/Ho_Chi_Minh';
const PRODUCTION_DATE = '2026-06-08';

let server;
let base;
let pool;
let closePool;

const insertedAccountIds = [];
const insertedSiteIds = [];
const insertedOrgUnitIds = [];
const insertedShiftDefinitionIds = [];
const insertedShiftInstanceIds = [];

let site;
let section;
let otherSection;
let shift;
let otherSectionShift;
let operator; // edit Grant on the section
let reader; // read Grant on the section only
let outsider; // edit Grant on the other section

let counter = 0;
function serial() {
  counter += 1;
  return `${process.pid}${String(counter).padStart(4, '0')}`;
}

function temPayload({ productCode = 'PLAS8NN005TU120', batch = '095L-32824', quantity = 1800, unit = 'PC', warehouse = '09' } = {}) {
  return `*${productCode}*${batch}*${quantity}*${unit}*${warehouse}*`;
}

function idPayload({ description = 'CX-40 X 30 X26', id = serial() } = {}) {
  return `*${description}*${id}*`;
}

async function authHeader(subject) {
  const token = await tokenFor(subject);
  return { authorization: `Bearer ${token}` };
}

async function insertAccount({ grants = [] } = {}) {
  const subject = `outacct${process.pid}${(counter += 1)}`;
  const { rows: [account] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status)
     VALUES ($1, 'Output Test Account', 'operator', $2, TRUE, 'approved') RETURNING id`,
    [`${subject}@example.com`, subject]
  );
  insertedAccountIds.push(account.id);
  for (const grant of grants) {
    await pool.query(
      'INSERT INTO app_user_org_units (app_user_id, org_unit_id, can_write) VALUES ($1, $2, $3)',
      [account.id, grant.orgUnitId, grant.write ?? true]
    );
  }
  return { id: account.id, token: await authHeader(subject) };
}

async function insertOrgUnit(parentId, unitType, name) {
  const { rows: [orgUnit] } = await pool.query(
    `INSERT INTO org_units (site_id, parent_id, code, name, unit_type)
     VALUES ($1, $2, $3, $4, $5) RETURNING id, code, name`,
    [site.id, parentId, `OUTOU${process.pid}${(counter += 1)}`, name, unitType]
  );
  insertedOrgUnitIds.push(orgUnit.id);
  return orgUnit;
}

async function insertShiftInstance(orgUnitId, shiftDefinitionId) {
  const { rows: [row] } = await pool.query(
    `INSERT INTO shift_instances
       (site_id, org_unit_id, shift_definition_id, production_date, starts_at, ends_at,
        planned_production_minutes)
     VALUES ($1, $2, $3, $4, '2026-06-07T23:00:00Z', '2026-06-08T07:00:00Z', 450)
     RETURNING id`,
    [site.id, orgUnitId, shiftDefinitionId, PRODUCTION_DATE]
  );
  insertedShiftInstanceIds.push(row.id);
  return row;
}

async function json(response) {
  return { status: response.status, body: await response.json() };
}

function outputsPath(orgUnitId = section.id, shiftInstanceId = shift.id) {
  return `/sections/${orgUnitId}/shift-instances/${shiftInstanceId}/outputs`;
}

async function get(token, path) {
  return json(await fetch(`${base}/api/production${path}`, { headers: token }));
}

async function post(token, path, body) {
  return json(
    await fetch(`${base}/api/production${path}`, {
      method: 'POST',
      headers: { ...token, 'content-type': 'application/json' },
      body: JSON.stringify(body)
    })
  );
}

function openCarton(token, body) {
  return post(token, outputsPath(), body);
}

function scanBag(token, body) {
  return post(token, `${outputsPath()}/bags`, body);
}

function scan({ tem, id }) {
  return { codes: [tem, id] };
}

test.before(async () => {
  process.env.BACKEND_PORT = '0';

  ({ server } = require('../../src/index'));
  ({ closePool } = require('../../src/platform/db'));
  pool = require('../../src/platform/db').getPool();

  if (!server.listening) {
    await new Promise((resolve, reject) => {
      server.once('listening', resolve);
      server.once('error', reject);
    });
  }
  base = `http://127.0.0.1:${server.address().port}`;

  ({ rows: [site] } = await pool.query(
    `INSERT INTO sites (code, name, timezone) VALUES ($1, 'Output Test Site', $2) RETURNING id`,
    [`OUTS${process.pid}`, TIMEZONE]
  ));
  insertedSiteIds.push(site.id);

  const department = await insertOrgUnit(null, 'department', 'Output Department');
  section = await insertOrgUnit(department.id, 'section', 'Cutting MTU');
  otherSection = await insertOrgUnit(department.id, 'section', 'Shapping');

  const { rows: [shiftDefinition] } = await pool.query(
    `INSERT INTO shift_definitions (site_id, code, name, start_time, duration_minutes, break_minutes)
     VALUES ($1, $2, 'Day shift', '06:00', 480, 30) RETURNING id`,
    [site.id, `OUTSD${process.pid}`]
  );
  insertedShiftDefinitionIds.push(shiftDefinition.id);

  shift = await insertShiftInstance(section.id, shiftDefinition.id);
  otherSectionShift = await insertShiftInstance(otherSection.id, shiftDefinition.id);

  operator = await insertAccount({ grants: [{ orgUnitId: section.id }] });
  reader = await insertAccount({ grants: [{ orgUnitId: section.id, write: false }] });
  outsider = await insertAccount({ grants: [{ orgUnitId: otherSection.id }] });
});

test.after(async () => {
  await pool.query(
    `DELETE FROM production_output_bags
      WHERE shift_instance_id = ANY($1)`,
    [insertedShiftInstanceIds]
  );
  await pool.query(
    'DELETE FROM production_output_cartons WHERE shift_instance_id = ANY($1)',
    [insertedShiftInstanceIds]
  );
  await pool.query('DELETE FROM shift_instances WHERE id = ANY($1)', [insertedShiftInstanceIds]);
  await pool.query('DELETE FROM shift_definitions WHERE id = ANY($1)', [insertedShiftDefinitionIds]);
  await pool.query('DELETE FROM app_user_org_units WHERE app_user_id = ANY($1)', [insertedAccountIds]);
  await pool.query('DELETE FROM app_users WHERE id = ANY($1)', [insertedAccountIds]);
  await pool.query('DELETE FROM org_units WHERE id = ANY($1)', [insertedOrgUnitIds]);
  await pool.query('DELETE FROM sites WHERE id = ANY($1)', [insertedSiteIds]);
  await new Promise((resolve) => server.close(resolve));
  await closePool();
});

// ---------------------------------------------------------------------------
// The read, and who may make it.
// ---------------------------------------------------------------------------

test('a shift with nothing declared yet reads as an empty declaration', async () => {
  const { status, body } = await get(operator.token, outputsPath());
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.deepStrictEqual(body.cartons, []);
  assert.strictEqual(body.summary.cartons, 0);
  assert.strictEqual(body.summary.declaredQuantity, 0);
  assert.strictEqual(body.shift.shiftInstanceId, String(shift.id));
  assert.strictEqual(body.shift.productionDate, PRODUCTION_DATE);
});

test('a read-only Grant reaches a 403 that names the Section', async () => {
  const read = await get(reader.token, outputsPath());
  assert.strictEqual(read.status, 200, JSON.stringify(read.body));

  const written = await openCarton(reader.token, scan({ tem: temPayload(), id: idPayload() }));
  assert.strictEqual(written.status, 403);
  assert.strictEqual(written.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');
});

test('an Account with no Grant at the Section is refused the read', async () => {
  const { status, body } = await get(outsider.token, outputsPath());
  assert.strictEqual(status, 403);
  assert.strictEqual(body.code, 'OUTSIDE_GRANTED_ORG_UNITS');
});

test('a shift instance of another Section is refused, and a non-Section Org Unit too', async () => {
  const wrongShift = await get(
    operator.token,
    `/sections/${section.id}/shift-instances/${otherSectionShift.id}/outputs`
  );
  assert.strictEqual(wrongShift.status, 400);
  assert.strictEqual(wrongShift.body.code, 'SHIFT_NOT_AT_SECTION');

  const area = await insertOrgUnit(section.id, 'area', 'Cutting area');
  const notASection = await get(operator.token, `/sections/${area.id}/shift-instances/${shift.id}/outputs`);
  assert.strictEqual(notASection.status, 400);
  assert.strictEqual(notASection.body.code, 'NOT_A_SECTION');
});

// ---------------------------------------------------------------------------
// Opening a carton.
// ---------------------------------------------------------------------------

test('a carton tem opens a carton whose bag count comes from its printed quantity', async () => {
  const tem = temPayload({ quantity: 1800 });
  const id = idPayload();
  const { status, body } = await openCarton(operator.token, scan({ tem, id }));

  assert.strictEqual(status, 201, JSON.stringify(body));
  const carton = body.carton;
  assert.ok(carton, 'the answer names the carton the scan opened');
  assert.strictEqual(carton.productCode, 'PLAS8NN005TU120');
  assert.strictEqual(carton.batch, '095L-32824');
  assert.strictEqual(carton.declaredQuantity, 1800);
  assert.strictEqual(carton.uom, 'PC');
  assert.strictEqual(carton.warehouseCode, '09');
  // 1800 pcs at 100 a bag is eighteen bags.
  assert.strictEqual(carton.bagSize, 100);
  assert.strictEqual(carton.expectedBags, 18);
  assert.strictEqual(carton.scannedBags, 0);
  assert.strictEqual(carton.status, 'open');
  assert.strictEqual(carton.completedAt, null);
  assert.strictEqual(carton.openedByAccountId, String(operator.id));
  assert.deepStrictEqual(carton.bags, []);

  // The serial the identity symbol carried is what the carton is keyed on.
  assert.strictEqual(carton.labelId, id.split('*')[2]);

  const read = await get(operator.token, outputsPath());
  assert.strictEqual(read.status, 200, JSON.stringify(read.body));
  assert.strictEqual(read.body.cartons.length, 1);
  assert.strictEqual(read.body.summary.expectedBags, 18);
  assert.strictEqual(read.body.summary.declaredQuantity, 1800);
});

test('a bag size of 50 makes the same 1800-pc carton thirty-six bags', async () => {
  const { status, body } = await openCarton(
    operator.token,
    { ...scan({ tem: temPayload({ batch: '095L-BAGSIZE', quantity: 1800 }), id: idPayload() }), bagSize: 50 }
  );
  assert.strictEqual(status, 201, JSON.stringify(body));
  assert.strictEqual(body.carton.bagSize, 50);
  assert.strictEqual(body.carton.expectedBags, 36);
});

test('the same carton tem scanned twice is refused, naming when it was read', async () => {
  const tem = temPayload({ batch: '095L-DUPCARTON', quantity: 200 });
  const id = idPayload();
  const first = await openCarton(operator.token, scan({ tem, id }));
  assert.strictEqual(first.status, 201, JSON.stringify(first.body));

  const second = await openCarton(operator.token, scan({ tem, id }));
  assert.strictEqual(second.status, 409);
  assert.strictEqual(second.body.code, 'LABEL_ALREADY_SCANNED');
  assert.match(second.body.message, /already scanned/);
});

test('a scan carrying only one of the two symbols is refused rather than stored', async () => {
  const fieldsOnly = await openCarton(operator.token, { codes: [temPayload({ batch: '095L-HALF' })] });
  assert.strictEqual(fieldsOnly.status, 400);
  assert.strictEqual(fieldsOnly.body.code, 'LABEL_INCOMPLETE');

  const idOnly = await openCarton(operator.token, { codes: [idPayload()] });
  assert.strictEqual(idOnly.status, 400);
  assert.strictEqual(idOnly.body.code, 'LABEL_INCOMPLETE');

  const nothing = await openCarton(operator.token, {});
  assert.strictEqual(nothing.status, 400);
  assert.strictEqual(nothing.body.code, 'LABEL_INCOMPLETE');
});

// ---------------------------------------------------------------------------
// Filling it.
// ---------------------------------------------------------------------------

async function openCartonForTest(batch, quantity) {
  const { status, body } = await openCarton(
    operator.token,
    scan({ tem: temPayload({ batch, quantity }), id: idPayload() })
  );
  assert.strictEqual(status, 201, JSON.stringify(body));
  return body.carton;
}

test('the bags of a carton fill it, and the bag that reaches the count completes it', async () => {
  const carton = await openCartonForTest('095L-FILL', 300); // three bags
  assert.strictEqual(carton.expectedBags, 3);

  const first = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-FILL', quantity: 100 }), id: idPayload() }),
    cartonId: carton.id
  });
  assert.strictEqual(first.status, 201, JSON.stringify(first.body));
  assert.strictEqual(first.body.carton.scannedBags, 1);
  assert.strictEqual(first.body.carton.status, 'open');
  assert.strictEqual(first.body.cartonComplete, false);
  assert.strictEqual(first.body.carton.bags.length, 1);
  assert.strictEqual(first.body.carton.bags[0].quantity, 100);
  assert.ok(first.body.carton.bags[0].scannedAt, 'the scan time is stored');
  assert.strictEqual(first.body.carton.bags[0].scannedByAccountId, String(operator.id));

  for (let index = 0; index < 2; index += 1) {
    const next = await scanBag(operator.token, {
      ...scan({ tem: temPayload({ batch: '095L-FILL', quantity: 100 }), id: idPayload() })
    });
    assert.strictEqual(next.status, 201, JSON.stringify(next.body));
  }
  // The third bag (the second of the loop) completed it; read it back to be
  // sure the state is the server's, not the last answer's.
  const read = await get(operator.token, outputsPath());
  assert.strictEqual(read.status, 200);
  const filled = read.body.cartons.find((candidate) => String(candidate.id) === String(carton.id));
  assert.strictEqual(filled.scannedBags, 3);
  assert.strictEqual(filled.status, 'complete');
  assert.ok(filled.completedAt, 'a complete carton carries when it completed');
  assert.strictEqual(read.body.summary.completeCartons >= 1, true);

  const tooMany = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-FILL', quantity: 100 }), id: idPayload() }),
    cartonId: carton.id
  });
  assert.strictEqual(tooMany.status, 409);
  assert.strictEqual(tooMany.body.code, 'CARTON_COMPLETE');
});

test('a tem already stored is refused as itself, even after its carton was filled', async () => {
  const carton = await openCartonForTest('095L-DUPCOMPLETE', 100); // one bag
  const bag = {
    codes: [temPayload({ batch: '095L-DUPCOMPLETE', quantity: 100 }), idPayload()],
    cartonId: carton.id
  };
  const first = await scanBag(operator.token, bag);
  assert.strictEqual(first.status, 201, JSON.stringify(first.body));
  assert.strictEqual(first.body.cartonComplete, true);

  // The carton is complete and the tem is stored: the refusal the person
  // holding the bag needs is that the bag was already read, not that some
  // carton is full.
  const again = await scanBag(operator.token, bag);
  assert.strictEqual(again.status, 409);
  assert.strictEqual(again.body.code, 'LABEL_ALREADY_SCANNED');
});

test('a bag tem is matched to the open carton of its own mã and lô without being told which', async () => {
  const carton = await openCartonForTest('095L-MATCH', 200);
  const { status, body } = await scanBag(
    operator.token,
    scan({ tem: temPayload({ batch: '095L-MATCH', quantity: 100 }), id: idPayload() })
  );
  assert.strictEqual(status, 201, JSON.stringify(body));
  assert.strictEqual(String(body.cartonId), String(carton.id));
  assert.strictEqual(body.carton.scannedBags, 1);
});

test('a bag with no open carton of its batch is refused, and so is one of another mã', async () => {
  const none = await scanBag(
    operator.token,
    scan({ tem: temPayload({ batch: '095L-NOCARTON', quantity: 100 }), id: idPayload() })
  );
  assert.strictEqual(none.status, 409);
  assert.strictEqual(none.body.code, 'NO_OPEN_CARTON');

  const carton = await openCartonForTest('095L-OWNER', 200);
  const wrong = await scanBag(operator.token, {
    ...scan({
      tem: temPayload({ productCode: 'PLAS8NN010', batch: '095L-OWNER', quantity: 100 }),
      id: idPayload()
    }),
    cartonId: carton.id
  });
  assert.strictEqual(wrong.status, 409);
  assert.strictEqual(wrong.body.code, 'BAG_MISMATCH');
});

test('a carton tem sent to the bag route is refused as not a bag', async () => {
  const carton = await openCartonForTest('095L-NOTABAG', 200);
  const { status, body } = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-NOTABAG', quantity: 200 }), id: idPayload() }),
    cartonId: carton.id
  });
  assert.strictEqual(status, 409);
  assert.strictEqual(body.code, 'NOT_A_BAG');
});

test('the same bag tem scanned twice is refused', async () => {
  const carton = await openCartonForTest('095L-DUPBAG', 300);
  const bag = {
    codes: [temPayload({ batch: '095L-DUPBAG', quantity: 100 }), idPayload()],
    cartonId: carton.id
  };
  const first = await scanBag(operator.token, bag);
  assert.strictEqual(first.status, 201, JSON.stringify(first.body));

  const second = await scanBag(operator.token, bag);
  assert.strictEqual(second.status, 409);
  assert.strictEqual(second.body.code, 'LABEL_ALREADY_SCANNED');
});
