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
const { ownerPool } = require('../helpers/owner');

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
const insertedEmployeeIds = [];

let site;
let section;
let otherSection;
let shift;
let otherSectionShift;
let operator; // edit Grant on the section
let reader; // read Grant on the section only
let outsider; // edit Grant on the other section
let operatorEmployee; // the Employee the operator Account is linked to
let colleague; // another linked Account with an edit Grant
let colleagueEmployee;
let floater; // an Account with an edit Grant and NO Employee link
let namedEmployee; // an active Employee with no Account, for the floater to name
let departedEmployee; // an Employee who no longer works here
let liveSection; // a Section with a shift running right now
let liveArea; // an Area under it: where the operator's Employee works
let liveShift;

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

async function insertEmployee({ firstName = 'Out', lastName = 'Put', orgUnitId = null, active = true } = {}) {
  const { rows: [employee] } = await pool.query(
    `INSERT INTO employees (employee_no, first_name, last_name, default_org_unit_id, is_active)
     VALUES ($1, $2, $3, $4, $5) RETURNING id, display_name`,
    [`OUTE${process.pid}${(counter += 1)}`, firstName, lastName, orgUnitId, active]
  );
  insertedEmployeeIds.push(employee.id);
  return employee;
}

async function insertAccount({ grants = [], employeeId = null } = {}) {
  const subject = `outacct${process.pid}${(counter += 1)}`;
  const { rows: [account] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status, employee_id)
     VALUES ($1, 'Output Test Account', 'operator', $2, TRUE, 'approved', $3) RETURNING id`,
    [`${subject}@example.com`, subject, employeeId]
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

async function insertOrgUnit(parentId, unitType, name, siteId = site.id) {
  const { rows: [orgUnit] } = await pool.query(
    `INSERT INTO org_units (site_id, parent_id, code, name, unit_type)
     VALUES ($1, $2, $3, $4, $5) RETURNING id, code, name`,
    [siteId, parentId, `OUTOU${process.pid}${(counter += 1)}`, name, unitType]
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
  pool = ownerPool();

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

  liveSection = await insertOrgUnit(department.id, 'section', 'Live MTU');
  liveArea = await insertOrgUnit(liveSection.id, 'area', 'Live area');
  const { rows: [running] } = await pool.query(
    `INSERT INTO shift_instances
       (site_id, org_unit_id, shift_definition_id, production_date, starts_at, ends_at,
        planned_production_minutes)
     VALUES ($1, $2, $3, plant_date($2, now()), now() - interval '1 hour', now() + interval '6 hours', 400)
     RETURNING id, to_char(production_date, 'YYYY-MM-DD') AS production_date`,
    [site.id, liveSection.id, shiftDefinition.id]
  );
  insertedShiftInstanceIds.push(running.id);
  liveShift = running;

  operatorEmployee = await insertEmployee({ firstName: 'Operator', lastName: 'Tester', orgUnitId: liveArea.id });
  colleagueEmployee = await insertEmployee({ firstName: 'Colleague', lastName: 'Comma, "Quote"', orgUnitId: liveSection.id });
  namedEmployee = await insertEmployee({ firstName: 'Named', lastName: 'Person', orgUnitId: section.id });
  departedEmployee = await insertEmployee({ firstName: 'Gone', lastName: 'Away', active: false });

  operator = await insertAccount({
    grants: [{ orgUnitId: section.id }, { orgUnitId: liveSection.id }],
    employeeId: operatorEmployee.id
  });
  colleague = await insertAccount({ grants: [{ orgUnitId: liveSection.id }, { orgUnitId: section.id }], employeeId: colleagueEmployee.id });
  floater = await insertAccount({ grants: [{ orgUnitId: section.id }] });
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
  await pool.query('DELETE FROM employee_assignments WHERE employee_id = ANY($1)', [insertedEmployeeIds]);
  await pool.query('DELETE FROM employees WHERE id = ANY($1)', [insertedEmployeeIds]);
  await pool.query('DELETE FROM org_units WHERE id = ANY($1)', [insertedOrgUnitIds]);
  await pool.query('DELETE FROM sites WHERE id = ANY($1)', [insertedSiteIds]);
  await new Promise((resolve) => server.close(resolve));
  await closePool();
  await pool.end();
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
// The two doors are disjoint by quantity (issue #663).
// ---------------------------------------------------------------------------

test('a 100-pcs bag tem on the carton door is refused as not a carton, stores nothing, and still scans as a bag', async () => {
  const before = await get(operator.token, outputsPath());
  const bagTem = temPayload({ batch: '095L-DOOR100', quantity: 100 });
  const id = idPayload();

  const refused = await openCarton(operator.token, scan({ tem: bagTem, id }));
  assert.strictEqual(refused.status, 400, JSON.stringify(refused.body));
  assert.strictEqual(refused.body.code, 'NOT_A_CARTON');
  assert.match(refused.body.message, /bag tem/);
  assert.match(refused.body.message, /100/);

  const after = await get(operator.token, outputsPath());
  assert.strictEqual(after.body.cartons.length, before.body.cartons.length, 'no carton row was stored');

  // The refusal did not consume the label: the same tem is a bag of a real carton.
  await openCartonForTest('095L-DOOR100', 200);
  const asBag = await scanBag(operator.token, scan({ tem: bagTem, id }));
  assert.strictEqual(asBag.status, 201, JSON.stringify(asBag.body));
  assert.strictEqual(asBag.body.carton.scannedBags, 1);
});

test('the carton door opens from 101 pcs up, 1800 included', async () => {
  const small = await openCarton(operator.token, scan({ tem: temPayload({ batch: '095L-DOOR101', quantity: 101 }), id: idPayload() }));
  assert.strictEqual(small.status, 201, JSON.stringify(small.body));
  assert.strictEqual(small.body.carton.declaredQuantity, 101);
  assert.strictEqual(small.body.carton.expectedBags, 2);

  const large = await openCarton(operator.token, scan({ tem: temPayload({ batch: '095L-DOOR1800', quantity: 1800 }), id: idPayload() }));
  assert.strictEqual(large.status, 201, JSON.stringify(large.body));
  assert.strictEqual(large.body.carton.expectedBags, 18);
});

test('a standard carton takes a 100-pcs bag and still refuses a 1800-pcs bag as not a bag', async () => {
  const carton = await openCartonForTest('095L-DOORBAG', 1800);
  const bag = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-DOORBAG', quantity: 100 }), id: idPayload() }),
    cartonId: carton.id
  });
  assert.strictEqual(bag.status, 201, JSON.stringify(bag.body));

  const tooBig = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-DOORBAG', quantity: 1800 }), id: idPayload() }),
    cartonId: carton.id
  });
  assert.strictEqual(tooBig.status, 409);
  assert.strictEqual(tooBig.body.code, 'NOT_A_BAG');
});

test('a bag size above 100 widens what the carton door refuses', async () => {
  const refused = await openCarton(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-DOORSIZE', quantity: 150 }), id: idPayload() }),
    bagSize: 150
  });
  assert.strictEqual(refused.status, 400, JSON.stringify(refused.body));
  assert.strictEqual(refused.body.code, 'NOT_A_CARTON');
});

test('a big box carton stores its bag type, one bag the size of the carton, and completes on that bag', async () => {
  const opened = await openCarton(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-BIG', quantity: 1800 }), id: idPayload() }),
    bagType: 'big_box'
  });
  assert.strictEqual(opened.status, 201, JSON.stringify(opened.body));
  const carton = opened.body.carton;
  assert.strictEqual(carton.bagType, 'big_box');
  assert.strictEqual(carton.bagSize, 1800);
  assert.strictEqual(carton.expectedBags, 1);

  const bag = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-BIG', quantity: 1800 }), id: idPayload() }),
    cartonId: carton.id
  });
  assert.strictEqual(bag.status, 201, JSON.stringify(bag.body));
  assert.strictEqual(bag.body.cartonComplete, true);
  assert.strictEqual(bag.body.carton.bagType, 'big_box');
});

test('a big box refuses a bag of any other quantity, a 100-pcs bag included', async () => {
  const opened = await openCarton(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-BIGMISMATCH', quantity: 1800 }), id: idPayload() }),
    bagType: 'big_box'
  });
  assert.strictEqual(opened.status, 201, JSON.stringify(opened.body));

  for (const quantity of [100, 900, 1801]) {
    const refused = await scanBag(operator.token, {
      ...scan({ tem: temPayload({ batch: '095L-BIGMISMATCH', quantity }), id: idPayload() }),
      cartonId: opened.body.carton.id
    });
    assert.strictEqual(refused.status, 409, `${quantity}: ${JSON.stringify(refused.body)}`);
    assert.strictEqual(refused.body.code, 'BIG_BOX_BAG_MISMATCH');
    assert.match(refused.body.message, /big box/);
  }
});

test('a 100-pcs carton tem is refused even as a big box', async () => {
  const refused = await openCarton(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-BIG100', quantity: 100 }), id: idPayload() }),
    bagType: 'big_box'
  });
  assert.strictEqual(refused.status, 400, JSON.stringify(refused.body));
  assert.strictEqual(refused.body.code, 'NOT_A_CARTON');
});

test('an unknown bag type is refused, and an omitted one is standard', async () => {
  const giant = await openCarton(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-GIANT', quantity: 1800 }), id: idPayload() }),
    bagType: 'giant'
  });
  assert.strictEqual(giant.status, 400, JSON.stringify(giant.body));
  assert.strictEqual(giant.body.code, 'BAG_TYPE_INVALID');

  const plain = await openCarton(operator.token, scan({ tem: temPayload({ batch: '095L-PLAIN', quantity: 1800 }), id: idPayload() }));
  assert.strictEqual(plain.status, 201, JSON.stringify(plain.body));
  assert.strictEqual(plain.body.carton.bagType, 'standard');

  const nulled = await openCarton(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-NULLTYPE', quantity: 1800 }), id: idPayload() }),
    bagType: null
  });
  assert.strictEqual(nulled.status, 201, JSON.stringify(nulled.body));
  assert.strictEqual(nulled.body.carton.bagType, 'standard');
});

test('the list carries bagType on every carton and a big box counts one expected bag in the totals', async () => {
  const read = await get(operator.token, outputsPath());
  assert.strictEqual(read.status, 200);
  for (const carton of read.body.cartons) {
    assert.ok(['standard', 'big_box'].includes(carton.bagType), `carton ${carton.id}: ${carton.bagType}`);
  }
  const big = read.body.cartons.find((carton) => carton.batch === '095L-BIGMISMATCH');
  assert.strictEqual(big.bagType, 'big_box');
  assert.strictEqual(big.expectedBags, 1);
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
  const carton = await openCartonForTest('095L-DUPCOMPLETE', 200); // two bags
  const bag = {
    codes: [temPayload({ batch: '095L-DUPCOMPLETE', quantity: 100 }), idPayload()],
    cartonId: carton.id
  };
  const first = await scanBag(operator.token, bag);
  assert.strictEqual(first.status, 201, JSON.stringify(first.body));
  const second = await scanBag(operator.token, {
    codes: [temPayload({ batch: '095L-DUPCOMPLETE', quantity: 100 }), idPayload()],
    cartonId: carton.id
  });
  assert.strictEqual(second.body.cartonComplete, true);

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
  assert.strictEqual(none.body.code, 'NO_OPEN_CARTON_FOR_EMPLOYEE');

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

// ---------------------------------------------------------------------------
// Output is credited to an Employee (ADR-0071).
// ---------------------------------------------------------------------------

test('a carton opened by an Account linked to an Employee is credited to that Employee', async () => {
  const { status, body } = await openCarton(
    operator.token,
    scan({ tem: temPayload({ batch: '095L-CREDIT', quantity: 200 }), id: idPayload() })
  );
  assert.strictEqual(status, 201, JSON.stringify(body));
  assert.strictEqual(body.carton.employeeId, String(operatorEmployee.id));
  assert.strictEqual(body.carton.employeeName, operatorEmployee.display_name);
  assert.strictEqual(body.carton.openedByAccountId, String(operator.id));
});

test('an Account with no Employee link and no named Employee is refused EMPLOYEE_REQUIRED', async () => {
  const { status, body } = await openCarton(
    floater.token,
    scan({ tem: temPayload({ batch: '095L-NOEMP', quantity: 200 }), id: idPayload() })
  );
  assert.strictEqual(status, 400);
  assert.strictEqual(body.code, 'EMPLOYEE_REQUIRED');

  const bag = await scanBag(floater.token, scan({ tem: temPayload({ batch: '095L-NOEMP', quantity: 100 }), id: idPayload() }));
  assert.strictEqual(bag.status, 400);
  assert.strictEqual(bag.body.code, 'EMPLOYEE_REQUIRED');
});

test('an Account with no link names the Employee, and both ids are stored', async () => {
  const opened = await openCarton(floater.token, {
    ...scan({ tem: temPayload({ batch: '095L-NAMED', quantity: 200 }), id: idPayload() }),
    employeeId: namedEmployee.id
  });
  assert.strictEqual(opened.status, 201, JSON.stringify(opened.body));
  assert.strictEqual(opened.body.carton.employeeId, String(namedEmployee.id));
  assert.strictEqual(opened.body.carton.openedByAccountId, String(floater.id));

  const bag = await scanBag(floater.token, {
    ...scan({ tem: temPayload({ batch: '095L-NAMED', quantity: 100 }), id: idPayload() }),
    employeeId: namedEmployee.id
  });
  assert.strictEqual(bag.status, 201, JSON.stringify(bag.body));
  assert.strictEqual(bag.body.carton.bags[0].employeeId, String(namedEmployee.id));
  assert.strictEqual(bag.body.carton.bags[0].scannedByAccountId, String(floater.id));

  const unknown = await openCarton(floater.token, {
    ...scan({ tem: temPayload({ batch: '095L-NAMED2', quantity: 200 }), id: idPayload() }),
    employeeId: departedEmployee.id
  });
  assert.strictEqual(unknown.status, 400);
  assert.strictEqual(unknown.body.code, 'EMPLOYEE_INVALID');
});

test('an Account linked to an Employee is credited as itself, whatever employeeId it sends', async () => {
  const { status, body } = await openCarton(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-OWNWINS', quantity: 200 }), id: idPayload() }),
    employeeId: namedEmployee.id
  });
  assert.strictEqual(status, 201, JSON.stringify(body));
  assert.strictEqual(body.carton.employeeId, String(operatorEmployee.id));
});

test('a bag whose only open carton is a colleague\'s is refused, and fills the scanner\'s own', async () => {
  const theirs = await openCarton(
    colleague.token,
    scan({ tem: temPayload({ batch: '095L-OWNBOX', quantity: 200 }), id: idPayload() })
  );
  assert.strictEqual(theirs.status, 201, JSON.stringify(theirs.body));

  const bagTem = () => scan({ tem: temPayload({ batch: '095L-OWNBOX', quantity: 100 }), id: idPayload() });
  const refused = await scanBag(operator.token, bagTem());
  assert.strictEqual(refused.status, 409);
  assert.strictEqual(refused.body.code, 'NO_OPEN_CARTON_FOR_EMPLOYEE');

  const mine = await openCarton(
    operator.token,
    scan({ tem: temPayload({ batch: '095L-OWNBOX', quantity: 200 }), id: idPayload() })
  );
  const filled = await scanBag(operator.token, bagTem());
  assert.strictEqual(filled.status, 201, JSON.stringify(filled.body));
  assert.strictEqual(String(filled.body.cartonId), String(mine.body.carton.id));
  assert.strictEqual(filled.body.carton.bags[0].employeeId, String(operatorEmployee.id));

  const read = await get(operator.token, outputsPath());
  const colleaguesBox = read.body.cartons.find((c) => String(c.id) === String(theirs.body.carton.id));
  assert.strictEqual(colleaguesBox.scannedBags, 0);
});

test('a named cartonId credited to another Employee is refused', async () => {
  const theirs = await openCarton(
    colleague.token,
    scan({ tem: temPayload({ batch: '095L-NAMEDBOX', quantity: 200 }), id: idPayload() })
  );
  const refused = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-NAMEDBOX', quantity: 100 }), id: idPayload() }),
    cartonId: theirs.body.carton.id
  });
  assert.strictEqual(refused.status, 409);
  assert.strictEqual(refused.body.code, 'CARTON_OF_ANOTHER_EMPLOYEE');
});

// ---------------------------------------------------------------------------
// "Mine" and the summary.
// ---------------------------------------------------------------------------

function livePath() {
  return outputsPath(liveSection.id, liveShift.id);
}

async function declare(account, batch, cartonPcs, bagPcs, bags) {
  const opened = await post(account.token, livePath(), scan({ tem: temPayload({ batch, quantity: cartonPcs }), id: idPayload() }));
  assert.strictEqual(opened.status, 201, JSON.stringify(opened.body));
  for (let index = 0; index < bags; index += 1) {
    const bag = await post(account.token, `${livePath()}/bags`, scan({ tem: temPayload({ batch, quantity: bagPcs }), id: idPayload() }));
    assert.strictEqual(bag.status, 201, JSON.stringify(bag.body));
  }
}

test('mine returns the caller\'s cartons and totals, never a colleague\'s, and the running shift', async () => {
  await declare(operator, '095L-MINE-A', 300, 100, 2); // 2 of 3 bags, 200 pcs
  await declare(colleague, '095L-MINE-B', 200, 50, 2); // 100 pcs, not the operator's

  const { status, body } = await get(operator.token, '/outputs/mine');
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.strictEqual(body.date, liveShift.production_date);
  assert.strictEqual(body.employee.id, String(operatorEmployee.id));
  // The Employee works at an Area; the Section is the nearest ancestor.
  assert.strictEqual(body.section.id, String(liveSection.id));
  assert.strictEqual(body.shift.shiftInstanceId, String(liveShift.id));
  assert.ok(body.shifts.some((candidate) => candidate.shiftInstanceId === String(liveShift.id)));
  assert.strictEqual(body.cartons.length, 1);
  assert.strictEqual(body.cartons[0].batch, '095L-MINE-A');
  assert.strictEqual(body.cartons[0].scannedBags, 2);
  assert.strictEqual(body.cartons[0].expectedBags, 3);
  assert.strictEqual(body.cartons[0].status, 'open');
  assert.deepStrictEqual(body.totals, { cartons: 1, bags: 2, pcs: 200 });

  const named = await get(operator.token, `/outputs/mine?date=${liveShift.production_date}&orgUnitId=${liveSection.id}`);
  assert.deepStrictEqual(named.body.totals, { cartons: 1, bags: 2, pcs: 200 });
  assert.strictEqual(named.body.shift.shiftInstanceId, String(liveShift.id));

  const otherDay = await get(operator.token, `/outputs/mine?date=2000-01-01&orgUnitId=${liveSection.id}`);
  assert.deepStrictEqual(otherDay.body.totals, { cartons: 0, bags: 0, pcs: 0 });
  assert.deepStrictEqual(otherDay.body.shifts, []);
  assert.equal(otherDay.body.shift, null);

  const bad = await get(operator.token, '/outputs/mine?date=2026-13-40');
  assert.strictEqual(bad.status, 400);
});

test('mine for an Account with no Employee link needs a named Employee', async () => {
  const none = await get(floater.token, `/outputs/mine?orgUnitId=${section.id}`);
  assert.strictEqual(none.status, 400);
  assert.strictEqual(none.body.code, 'EMPLOYEE_REQUIRED');

  const named = await get(floater.token, `/outputs/mine?orgUnitId=${section.id}&employeeId=${namedEmployee.id}`);
  assert.strictEqual(named.status, 200, JSON.stringify(named.body));
  assert.strictEqual(named.body.employee.id, String(namedEmployee.id));
});

test('summary has one row per Employee and counts the unattributed apart; csv carries the same numbers', async () => {
  // A row from before output was credited: no Employee on it.
  const { rows: [legacy] } = await pool.query(
    `INSERT INTO production_output_cartons
       (site_id, org_unit_id, shift_instance_id, product_code, batch, declared_quantity,
        expected_bags, label_id, label_raw)
     VALUES ($1, $2, $3, 'PLAS8NN005TU120', '095L-LEGACY', 100, 1, $4, 'raw') RETURNING id`,
    [site.id, liveSection.id, liveShift.id, `LEGACY${serial()}`]
  );
  await pool.query(
    `INSERT INTO production_output_bags
       (carton_id, shift_instance_id, product_code, batch, quantity, label_id, label_raw)
     VALUES ($1, $2, 'PLAS8NN005TU120', '095L-LEGACY', 100, $3, 'raw')`,
    [legacy.id, liveShift.id, `LEGACYBAG${serial()}`]
  );

  const path = `/outputs/summary?orgUnitId=${liveSection.id}&date=${liveShift.production_date}`;
  const { status, body } = await get(operator.token, path);
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.strictEqual(body.rows.length, 2);
  const byId = Object.fromEntries(body.rows.map((row) => [row.employeeId, row]));
  assert.deepStrictEqual(byId[String(operatorEmployee.id)], {
    employeeId: String(operatorEmployee.id), employeeName: operatorEmployee.display_name, cartons: 1, bags: 2, pcs: 200
  });
  assert.deepStrictEqual(byId[String(colleagueEmployee.id)], {
    employeeId: String(colleagueEmployee.id), employeeName: colleagueEmployee.display_name, cartons: 1, bags: 2, pcs: 100
  });
  assert.deepStrictEqual(body.unattributed, { cartons: 1, bags: 1, pcs: 100 });

  const oneShift = await get(operator.token, `/outputs/summary?orgUnitId=${liveSection.id}&shiftInstanceId=${liveShift.id}`);
  assert.strictEqual(oneShift.status, 200, JSON.stringify(oneShift.body));
  assert.strictEqual(oneShift.body.rows.length, 2);

  const response = await fetch(`${base}/api/production${path}&format=csv`, { headers: operator.token });
  assert.strictEqual(response.status, 200);
  assert.match(response.headers.get('content-type'), /^text\/csv/);
  const csv = (await response.text()).replace(/^\uFEFF/, '');
  const lines = csv.trimEnd().split('\r\n');
  assert.strictEqual(lines[0], 'employeeId,employeeName,cartons,bags,pcs');
  assert.strictEqual(lines.length, 3);
  assert.ok(lines.includes(`${operatorEmployee.id},${operatorEmployee.display_name},1,2,200`), csv);
  // The comma and the quotes in the name are escaped, not split.
  assert.ok(lines.includes(`${colleagueEmployee.id},"Colleague Comma, ""Quote""",1,2,100`), csv);
});

test('both new reads are refused without PRD_OUTPUT_DISPLAY and outside the Section\'s Grant', async () => {
  const outside = await get(outsider.token, `/outputs/summary?orgUnitId=${liveSection.id}`);
  assert.strictEqual(outside.status, 403);
  assert.strictEqual(outside.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');

  const outsideMine = await get(outsider.token, `/outputs/mine?orgUnitId=${liveSection.id}&employeeId=${namedEmployee.id}`);
  assert.strictEqual(outsideMine.status, 403);
  assert.strictEqual(outsideMine.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');

  const { rows: seeded } = await pool.query(
    `SELECT app_role_id FROM app_role_permissions WHERE permission_code = 'PRD_OUTPUT_DISPLAY'`
  );
  await pool.query(`DELETE FROM app_role_permissions WHERE permission_code = 'PRD_OUTPUT_DISPLAY'`);
  try {
    for (const path of [`/outputs/mine?orgUnitId=${liveSection.id}`, `/outputs/summary?orgUnitId=${liveSection.id}`]) {
      const refused = await get(operator.token, path);
      assert.strictEqual(refused.status, 403, path);
      assert.strictEqual(refused.body.code, 'PERMISSION_REQUIRED');
      assert.strictEqual(refused.body.permission, 'PRD_OUTPUT_DISPLAY');
    }
  } finally {
    for (const row of seeded) {
      await pool.query(
        `INSERT INTO app_role_permissions (app_role_id, permission_code) VALUES ($1, 'PRD_OUTPUT_DISPLAY')`,
        [row.app_role_id]
      );
    }
  }
});

test('the migration backfills a stored row from its Account\'s Employee, and only where it was empty', async () => {
  // A row stored before ADR-0071: the Account is known, the Employee is not.
  const { rows: [carton] } = await pool.query(
    `INSERT INTO production_output_cartons
       (site_id, org_unit_id, shift_instance_id, product_code, batch, declared_quantity,
        expected_bags, label_id, label_raw, opened_by_account_id)
     VALUES ($1, $2, $3, 'PLAS8NN005TU120', '095L-BACKFILL', 100, 1, $4, 'raw', $5) RETURNING id`,
    [site.id, section.id, shift.id, `BACKFILL${serial()}`, operator.id]
  );
  await pool.query(
    `INSERT INTO production_output_bags
       (carton_id, shift_instance_id, product_code, batch, quantity, label_id, label_raw, scanned_by_account_id)
     VALUES ($1, $2, 'PLAS8NN005TU120', '095L-BACKFILL', 100, $3, 'raw', $4)`,
    [carton.id, shift.id, `BACKFILLBAG${serial()}`, colleague.id]
  );

  // Run the migration's own statements again, as a second `npm run migrate`
  // would not (it is recorded): they are idempotent by design.
  const statements = [];
  require('../../migrations/1805300000000_output-credited-to-employee').up({ sql: (text) => statements.push(text) });
  for (const statement of statements) await pool.query(statement);

  const read = await get(operator.token, outputsPath());
  const backfilled = read.body.cartons.find((candidate) => String(candidate.id) === String(carton.id));
  assert.strictEqual(backfilled.employeeId, String(operatorEmployee.id));
  // A bag is credited to whoever scanned it, not to its carton's opener.
  assert.strictEqual(backfilled.bags[0].employeeId, String(colleagueEmployee.id));
});

// ---------------------------------------------------------------------------
// A person's own output is scoped to where they work (#646).
// ---------------------------------------------------------------------------

async function insertScopeFixture() {
  const department = await insertOrgUnit(null, 'department', 'Scope Department');
  const scopeSection = await insertOrgUnit(department.id, 'section', 'Scope Section');
  const scopeArea = await insertOrgUnit(scopeSection.id, 'area', 'Scope Area');
  const siblingSection = await insertOrgUnit(department.id, 'section', 'Scope Sibling');
  const scopeShift = await insertShiftInstance(scopeSection.id, insertedShiftDefinitionIds[0]);
  return { department, scopeSection, scopeArea, siblingSection, scopeShift };
}

test('an operator whose only Grant is a read-only Area, as account 900320 holds, declares his own output', async () => {
  const { scopeSection, scopeArea, scopeShift } = await insertScopeFixture();
  const employee = await insertEmployee({ firstName: 'Area', lastName: 'Operator', orgUnitId: scopeArea.id });
  const areaOperator = await insertAccount({
    grants: [{ orgUnitId: scopeArea.id, write: false }],
    employeeId: employee.id
  });
  const path = outputsPath(scopeSection.id, scopeShift.id);

  // His own day, with the Section named and with it worked out from the Employee.
  const named = await get(areaOperator.token, `/outputs/mine?orgUnitId=${scopeSection.id}`);
  assert.strictEqual(named.status, 200, JSON.stringify(named.body));
  const resolved = await get(areaOperator.token, '/outputs/mine');
  assert.strictEqual(resolved.status, 200, JSON.stringify(resolved.body));
  assert.strictEqual(resolved.body.section.id, String(scopeSection.id));

  // Open a carton and scan a bag; both are credited to him.
  const batch = `095L-AREA${serial()}`;
  const opened = await post(areaOperator.token, path, scan({ tem: temPayload({ batch, quantity: 200 }), id: idPayload() }));
  assert.strictEqual(opened.status, 201, JSON.stringify(opened.body));
  assert.strictEqual(opened.body.carton.employeeId, String(employee.id));
  const bag = await post(areaOperator.token, `${path}/bags`, scan({ tem: temPayload({ batch, quantity: 100 }), id: idPayload() }));
  assert.strictEqual(bag.status, 201, JSON.stringify(bag.body));

  const { rows: cartons } = await pool.query(
    'SELECT employee_id FROM production_output_cartons WHERE shift_instance_id = $1', [scopeShift.id]
  );
  assert.deepStrictEqual(cartons.map((row) => String(row.employee_id)), [String(employee.id)]);
  const { rows: bags } = await pool.query(
    `SELECT employee_id FROM production_output_bags WHERE shift_instance_id = $1`, [scopeShift.id]
  );
  assert.strictEqual(bags.length, 1);
  assert.strictEqual(String(bags[0].employee_id), String(employee.id));

  const mine = await get(areaOperator.token, `/outputs/mine?orgUnitId=${scopeSection.id}&date=${PRODUCTION_DATE}`);
  assert.deepStrictEqual(mine.body.totals, { cartons: 1, bags: 1, pcs: 100 });

  // Where he does not work, he is still refused.
  const elsewhereMine = await get(areaOperator.token, `/outputs/mine?orgUnitId=${otherSection.id}`);
  assert.strictEqual(elsewhereMine.status, 403);
  assert.strictEqual(elsewhereMine.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');
  for (const suffix of ['', '/bags']) {
    const refused = await post(
      areaOperator.token,
      `${outputsPath(otherSection.id, otherSectionShift.id)}${suffix}`,
      scan({ tem: temPayload(), id: idPayload() })
    );
    assert.strictEqual(refused.status, 403);
    assert.strictEqual(refused.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');
  }

  // The shift list stays behind a Grant at the Section, which only a supervisor
  // holds. The summary is filtered, not refused, for a Grant inside the Section
  // (ADR-0072): he sees his own Area's people and no Section total.
  const summary = await get(areaOperator.token, `/outputs/summary?orgUnitId=${scopeSection.id}&date=${PRODUCTION_DATE}`);
  assert.strictEqual(summary.status, 200, JSON.stringify(summary.body));
  assert.strictEqual(summary.body.scope.restricted, true);
  assert.deepStrictEqual(summary.body.rows.map((row) => row.employeeId), [String(employee.id)]);
  assert.strictEqual(summary.body.unattributed, null);
  const list = await get(areaOperator.token, path);
  assert.strictEqual(list.status, 403);
  assert.strictEqual(list.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');

  const supervisor = await insertAccount({ grants: [{ orgUnitId: scopeSection.id }] });
  const supervised = await get(supervisor.token, `/outputs/summary?orgUnitId=${scopeSection.id}&date=${PRODUCTION_DATE}`);
  assert.strictEqual(supervised.status, 200, JSON.stringify(supervised.body));
  assert.strictEqual(supervised.body.rows.length, 1);
});

test('an unlinked Account with only a read-only Area Grant cannot declare or read for a named Employee', async () => {
  const { scopeSection, scopeArea, scopeShift } = await insertScopeFixture();
  const victim = await insertEmployee({ firstName: 'Named', lastName: 'Colleague', orgUnitId: scopeArea.id });
  const unlinked = await insertAccount({ grants: [{ orgUnitId: scopeArea.id, write: false }] });
  const path = outputsPath(scopeSection.id, scopeShift.id);
  const refused = (result) => {
    assert.strictEqual(result.status, 403, JSON.stringify(result.body));
    assert.strictEqual(result.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');
  };

  refused(await get(unlinked.token, `/outputs/mine?orgUnitId=${scopeSection.id}&employeeId=${victim.id}`));
  const body = { employeeId: String(victim.id), ...scan({ tem: temPayload(), id: idPayload() }) };
  refused(await post(unlinked.token, path, body));
  refused(await post(unlinked.token, `${path}/bags`, body));

  const { rows: [counts] } = await pool.query(
    `SELECT (SELECT count(*) FROM production_output_cartons WHERE shift_instance_id = $1)::int AS cartons,
            (SELECT count(*) FROM production_output_bags WHERE shift_instance_id = $1)::int AS bags`,
    [scopeShift.id]
  );
  assert.deepStrictEqual(counts, { cartons: 0, bags: 0 });
});

test('canActWithinOrgUnit: a Grant at, above or inside the Org Unit passes; a sibling, none and an administrator', async () => {
  const people = require('../../src/modules/people');
  const { department, scopeSection, scopeArea, siblingSection } = await insertScopeFixture();
  const atArea = await insertAccount({ grants: [{ orgUnitId: scopeArea.id, write: false }] });
  const atSection = await insertAccount({ grants: [{ orgUnitId: scopeSection.id, write: false }] });
  const atDepartment = await insertAccount({ grants: [{ orgUnitId: department.id, write: false }] });
  const atSibling = await insertAccount({ grants: [{ orgUnitId: siblingSection.id }] });
  const nowhere = await insertAccount();
  const ask = (account, orgUnitId = scopeSection.id) =>
    people.canActWithinOrgUnit({ account: { id: account.id, role: 'operator' }, orgUnitId });

  assert.strictEqual(await ask(atArea), true, 'a Grant inside the Org Unit');
  assert.strictEqual(await ask(atSection), true, 'a Grant at the Org Unit');
  assert.strictEqual(await ask(atDepartment), true, 'a Grant above the Org Unit');
  assert.strictEqual(await ask(atSibling), false, 'a Grant at a sibling Section');
  assert.strictEqual(await ask(nowhere), false, 'no Grant');
  assert.strictEqual(await ask(atArea, null), false, 'no Org Unit');
  assert.strictEqual(
    await people.canActWithinOrgUnit({ account: { id: nowhere.id, role: 'admin' }, orgUnitId: scopeSection.id }),
    true
  );
  // canAct itself keeps its direction: the Area Grant does not reach the Section.
  assert.strictEqual(await people.canAct({ account: { id: atArea.id, role: 'operator' }, orgUnitId: scopeSection.id }), false);

  // The `write` option (owner rule 2026-12-04) keeps only can_write Grants.
  const writeAtArea = await insertAccount({ grants: [{ orgUnitId: scopeArea.id, write: true }] });
  const askWrite = (account, orgUnitId = scopeSection.id) =>
    people.canActWithinOrgUnit({ account: { id: account.id, role: 'operator' }, orgUnitId, write: true });
  assert.strictEqual(await askWrite(writeAtArea), true, 'a write Grant inside the Org Unit');
  assert.strictEqual(await askWrite(atArea), false, 'a read-only Grant inside, write asked');
  assert.strictEqual(await askWrite(atSection), false, 'a read-only Grant at the Org Unit, write asked');
  assert.strictEqual(await askWrite(atSibling), false, 'a write Grant at a sibling Section');
});

test('a write Grant in the area may cancel a carton; a sibling Section or a read-only Grant may not (2026-12-04)', async () => {
  const { scopeSection, scopeArea, scopeShift, siblingSection } = await insertScopeFixture();
  // An Employee links to at most one Account, so each Account gets its own.
  const operatorEmployee = await insertEmployee({ firstName: 'Cancel', lastName: 'Operator', orgUnitId: scopeArea.id });
  const writerEmployee = await insertEmployee({ firstName: 'Cancel', lastName: 'Writer', orgUnitId: scopeArea.id });
  const siblingEmployee = await insertEmployee({ firstName: 'Cancel', lastName: 'Sibling', orgUnitId: siblingSection.id });
  const areaOperator = await insertAccount({
    grants: [{ orgUnitId: scopeArea.id, write: false }],
    employeeId: operatorEmployee.id
  });
  const areaWriter = await insertAccount({
    grants: [{ orgUnitId: scopeArea.id, write: true }],
    employeeId: writerEmployee.id
  });
  const siblingWriter = await insertAccount({
    grants: [{ orgUnitId: siblingSection.id, write: true }],
    employeeId: siblingEmployee.id
  });
  const path = outputsPath(scopeSection.id, scopeShift.id);
  const mineUrl = `/outputs/mine?orgUnitId=${scopeSection.id}`;

  const opened = await post(
    areaOperator.token,
    path,
    scan({ tem: temPayload({ batch: `095L-AREAW${serial()}`, quantity: 200 }), id: idPayload() })
  );
  assert.strictEqual(opened.status, 201, JSON.stringify(opened.body));
  const cartonId = opened.body.carton.id;
  const cancelUrl = `${path}/cartons/${cartonId}/cancel`;

  const readOnly = await get(areaOperator.token, mineUrl);
  assert.strictEqual(readOnly.body.canCancelCartons, false);
  const refusedReadOnly = await post(areaOperator.token, cancelUrl, { reason: 'read only' });
  assert.strictEqual(refusedReadOnly.status, 403, JSON.stringify(refusedReadOnly.body));
  assert.strictEqual(refusedReadOnly.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');

  const sibling = await get(siblingWriter.token, mineUrl);
  assert.strictEqual(sibling.status, 403, JSON.stringify(sibling.body));
  const refusedSibling = await post(siblingWriter.token, cancelUrl, { reason: 'wrong section' });
  assert.strictEqual(refusedSibling.status, 403, JSON.stringify(refusedSibling.body));
  assert.strictEqual(refusedSibling.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');

  const writer = await get(areaWriter.token, mineUrl);
  assert.strictEqual(writer.status, 200, JSON.stringify(writer.body));
  assert.strictEqual(writer.body.canCancelCartons, true);
  const cancelled = await post(areaWriter.token, cancelUrl, { reason: 'wrong box' });
  assert.strictEqual(cancelled.status, 200, JSON.stringify(cancelled.body));
  const { rows } = await pool.query(
    'SELECT cancelled_by_account_id, cancel_reason FROM production_output_cartons WHERE id = $1',
    [cartonId]
  );
  assert.strictEqual(String(rows[0].cancelled_by_account_id), String(areaWriter.id));
  assert.strictEqual(rows[0].cancel_reason, 'wrong box');
});

test('GET /outputs/mine says whether the Account may cancel a carton, as the cancel route would answer (#651)', async () => {
  const { scopeSection, scopeArea, scopeShift } = await insertScopeFixture();
  const employee = await insertEmployee({ firstName: 'Flag', lastName: 'Operator', orgUnitId: scopeArea.id });
  const areaOperator = await insertAccount({
    grants: [{ orgUnitId: scopeArea.id, write: false }],
    employeeId: employee.id
  });
  const supervisor = await insertAccount({ grants: [{ orgUnitId: scopeSection.id }] });
  const mineUrl = `/outputs/mine?orgUnitId=${scopeSection.id}`;

  const operatorRead = await get(areaOperator.token, mineUrl);
  assert.strictEqual(operatorRead.status, 200, JSON.stringify(operatorRead.body));
  assert.strictEqual(operatorRead.body.canCancelCartons, false);

  const supervisorRead = await get(supervisor.token, `${mineUrl}&employeeId=${employee.id}`);
  assert.strictEqual(supervisorRead.status, 200, JSON.stringify(supervisorRead.body));
  assert.strictEqual(supervisorRead.body.canCancelCartons, true);

  // The flag is only a hint: the cancel route still refuses the operator.
  const path = outputsPath(scopeSection.id, scopeShift.id);
  const opened = await post(
    areaOperator.token,
    path,
    scan({ tem: temPayload({ batch: `095L-FLAG${serial()}`, quantity: 200 }), id: idPayload() })
  );
  assert.strictEqual(opened.status, 201, JSON.stringify(opened.body));
  const refused = await post(areaOperator.token, `${path}/cartons/${opened.body.carton.id}/cancel`, {
    reason: 'not my call'
  });
  assert.strictEqual(refused.status, 403, JSON.stringify(refused.body));
  assert.strictEqual(refused.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');
});

// ---------------------------------------------------------------------------
// Cancelling a carton scanned by mistake (issue #648): a state, not a delete.
// ---------------------------------------------------------------------------

function cancelPath(cartonId) {
  return `${outputsPath()}/cartons/${cartonId}/cancel`;
}

function cancelCarton(token, cartonId, reason) {
  return post(token, cancelPath(cartonId), { reason });
}

test('cancelling an open carton keeps it and its bags, marked, and drops them from the summary', async () => {
  const before = (await get(operator.token, outputsPath())).body.summary;
  const bagId = idPayload();
  const cartonTem = temPayload({ batch: '095L-CANCEL-OPEN', quantity: 300 });
  const cartonId = idPayload();
  const opened = await openCarton(operator.token, scan({ tem: cartonTem, id: cartonId }));
  assert.strictEqual(opened.status, 201, JSON.stringify(opened.body));
  const carton = opened.body.carton;
  const bagTem = temPayload({ batch: '095L-CANCEL-OPEN', quantity: 100 });
  const bag = await scanBag(operator.token, { ...scan({ tem: bagTem, id: bagId }), cartonId: carton.id });
  assert.strictEqual(bag.status, 201, JSON.stringify(bag.body));

  const cancelled = await cancelCarton(operator.token, carton.id, '  wrong box  ');
  assert.strictEqual(cancelled.status, 200, JSON.stringify(cancelled.body));
  const kept = cancelled.body.cartons.find((candidate) => String(candidate.id) === String(carton.id));
  assert.ok(kept, 'a cancelled carton stays in the shift list');
  assert.strictEqual(kept.status, 'cancelled');
  assert.ok(kept.cancelledAt);
  assert.strictEqual(kept.cancelledByDisplayName, 'Output Test Account');
  assert.strictEqual(kept.cancelReason, 'wrong box');
  assert.strictEqual(kept.bags.length, 1);
  assert.ok(kept.bags[0].cancelledAt, 'the bags are cancelled with the carton');
  assert.strictEqual(kept.bags[0].cancelReason, 'wrong box');
  assert.deepStrictEqual(cancelled.body.summary, before, 'cancelled output is not counted');

  const { rows } = await pool.query(
    'SELECT cancelled_by_account_id FROM production_output_cartons WHERE id = $1',
    [carton.id]
  );
  assert.strictEqual(String(rows[0].cancelled_by_account_id), String(operator.id));

  // The labels are released: the same bag goes into a NEW carton, and the
  // cancelled carton's own tem opens a new carton again.
  const reopened = await openCarton(operator.token, scan({ tem: cartonTem, id: cartonId }));
  assert.strictEqual(reopened.status, 201, JSON.stringify(reopened.body));
  assert.notStrictEqual(String(reopened.body.carton.id), String(carton.id));
  assert.strictEqual(reopened.body.carton.status, 'open');
  const again = await scanBag(operator.token, { ...scan({ tem: bagTem, id: bagId }), cartonId: reopened.body.carton.id });
  assert.strictEqual(again.status, 201, JSON.stringify(again.body));
  assert.strictEqual(again.body.carton.scannedBags, 1);
});

test('a complete carton can be cancelled too, and keeps when it completed', async () => {
  const carton = await openCartonForTest('095L-CANCEL-DONE', 200);
  await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-CANCEL-DONE', quantity: 100 }), id: idPayload() }),
    cartonId: carton.id
  });
  const filled = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-CANCEL-DONE', quantity: 100 }), id: idPayload() }),
    cartonId: carton.id
  });
  assert.strictEqual(filled.body.cartonComplete, true);

  const cancelled = await cancelCarton(operator.token, carton.id, 'scanned twice by mistake');
  assert.strictEqual(cancelled.status, 200, JSON.stringify(cancelled.body));
  const kept = cancelled.body.cartons.find((candidate) => String(candidate.id) === String(carton.id));
  assert.strictEqual(kept.status, 'cancelled');
  assert.ok(kept.completedAt, 'history keeps when it was full');
});

test('cancelling twice is a 409 naming who cancelled it', async () => {
  const carton = await openCartonForTest('095L-CANCEL-TWICE', 200);
  assert.strictEqual((await cancelCarton(operator.token, carton.id, 'first')).status, 200);
  const second = await cancelCarton(colleague.token, carton.id, 'second');
  assert.strictEqual(second.status, 409);
  assert.strictEqual(second.body.code, 'CARTON_ALREADY_CANCELLED');
  assert.match(second.body.message, /Output Test Account/);
});

test('a reason shorter than three characters is a 400 naming the field', async () => {
  const carton = await openCartonForTest('095L-CANCEL-REASON', 200);
  for (const reason of ['ab', '  a ', '', undefined, 42, 'x'.repeat(201)]) {
    const refused = await cancelCarton(operator.token, carton.id, reason);
    assert.strictEqual(refused.status, 400, String(reason));
    assert.strictEqual(refused.body.code, 'REASON_INVALID');
    assert.match(refused.body.message, /reason/);
  }
  const read = await get(operator.token, outputsPath());
  assert.strictEqual(read.body.cartons.find((c) => String(c.id) === String(carton.id)).status, 'open');
});

test('an Account without an edit Grant at the Section cannot cancel, and an unknown carton is a 404', async () => {
  const carton = await openCartonForTest('095L-CANCEL-SCOPE', 200);
  const readOnly = await cancelCarton(reader.token, carton.id, 'not allowed');
  assert.strictEqual(readOnly.status, 403);
  assert.strictEqual(readOnly.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');
  const elsewhere = await cancelCarton(outsider.token, carton.id, 'not allowed');
  assert.strictEqual(elsewhere.status, 403);

  const missing = await cancelCarton(operator.token, '999999999', 'no such carton');
  assert.strictEqual(missing.status, 404);
  const malformed = await cancelCarton(operator.token, 'abc', 'no such carton');
  assert.strictEqual(malformed.status, 400);
});

test('a bag cannot be scanned into a cancelled carton by its id', async () => {
  const carton = await openCartonForTest('095L-CANCEL-BAG', 200);
  assert.strictEqual((await cancelCarton(operator.token, carton.id, 'opened by mistake')).status, 200);
  const refused = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-CANCEL-BAG', quantity: 100 }), id: idPayload() }),
    cartonId: carton.id
  });
  assert.strictEqual(refused.status, 409);
  assert.strictEqual(refused.body.code, 'CARTON_CANCELLED');

  // Without an id the bag finds no open carton either.
  const unnamed = await scanBag(operator.token, {
    ...scan({ tem: temPayload({ batch: '095L-CANCEL-BAG', quantity: 100 }), id: idPayload() })
  });
  assert.strictEqual(unnamed.status, 409);
  assert.strictEqual(unnamed.body.code, 'NO_OPEN_CARTON_FOR_EMPLOYEE');
});

async function insertAssignment(employeeId, orgUnitId, effectiveFrom, effectiveTo = null) {
  await pool.query(
    `INSERT INTO employee_assignments (employee_id, org_unit_id, effective_from, effective_to)
     VALUES ($1, $2, $3, $4)`,
    [employeeId, orgUnitId, effectiveFrom, effectiveTo]
  );
}

test('findSectionOfEmployee judges an Assignment on the plant\'s day, not UTC (#656)', async () => {
  const outputs = require('../../src/modules/production/outputs');
  const department = await insertOrgUnit(null, 'department', 'Assignment day department');
  const ownSection = await insertOrgUnit(department.id, 'section', 'Assignment day section');
  const employee = await insertEmployee({ firstName: 'Plant', lastName: 'Day' });
  await insertAssignment(employee.id, department.id, '2026-12-01', '2026-12-03');
  await insertAssignment(employee.id, ownSection.id, '2026-12-03');

  // 22:33Z on 02/12 is 05:33 on 03/12 at the Site: Assignment B has started.
  const afterMidnight = await outputs.findSectionOfEmployee(employee.id, { at: new Date('2026-12-02T22:33:00Z') });
  assert.strictEqual(afterMidnight && afterMidnight.id, ownSection.id);

  // 22:33Z on 01/12 is 05:33 on 02/12: only A is in force, and a Department is no Section.
  const before = await outputs.findSectionOfEmployee(employee.id, { at: new Date('2026-12-01T22:33:00Z') });
  assert.strictEqual(before, null);
});

test('findSectionOfEmployee: the newer of two Assignments both in force wins, deterministically (#656)', async () => {
  const outputs = require('../../src/modules/production/outputs');
  const { rows: [honolulu] } = await pool.query(
    `INSERT INTO sites (code, name, timezone) VALUES ($1, 'Output Test Site Honolulu', 'Pacific/Honolulu') RETURNING id`,
    [`OUTH${process.pid}`]
  );
  insertedSiteIds.push(honolulu.id);
  const islandSection = await insertOrgUnit(null, 'section', 'Honolulu section', honolulu.id);
  const plantSection = await insertOrgUnit(null, 'section', 'Plant section');
  const employee = await insertEmployee({ firstName: 'Both', lastName: 'InForce' });
  await insertAssignment(employee.id, islandSection.id, '2026-11-01', '2026-12-03');
  await insertAssignment(employee.id, plantSection.id, '2026-12-03');
  // 22:33Z on 02/12 is still 02/12 in Honolulu (A in force) and already 03/12 at the plant (B in force).
  for (let call = 0; call < 5; call += 1) {
    const found = await outputs.findSectionOfEmployee(employee.id, { at: new Date('2026-12-02T22:33:00Z') });
    assert.strictEqual(found && found.id, plantSection.id);
  }
});

test('findSectionOfEmployee is null, not an error, for an Employee with no Org Unit at all (#656)', async () => {
  const outputs = require('../../src/modules/production/outputs');
  const employee = await insertEmployee({ firstName: 'No', lastName: 'Unit' });
  assert.strictEqual(await outputs.findSectionOfEmployee(employee.id, { at: new Date('2026-12-02T22:33:00Z') }), null);
});

// ---------------------------------------------------------------------------
// A read reaches down from the Grant (#657, ADR-0072).
// ---------------------------------------------------------------------------

// Department PROD > Section SC > Areas MTU and PACK, plus a Section elsewhere.
// Each Area has one Employee credited with one carton and one bag on the day.
async function insertReachFixture() {
  const prod = await insertOrgUnit(null, 'department', 'PROD reach');
  const sc = await insertOrgUnit(prod.id, 'section', 'SC reach');
  const mtu = await insertOrgUnit(sc.id, 'area', 'SC-CUTTING-MTU reach');
  const pack = await insertOrgUnit(sc.id, 'area', 'SC-PACK reach');
  const elsewhere = await insertOrgUnit(prod.id, 'section', 'Elsewhere reach');
  const scShift = await insertShiftInstance(sc.id, insertedShiftDefinitionIds[0]);
  const inMtu = await insertEmployee({ firstName: 'InMtu', lastName: `Reach${serial()}`, orgUnitId: mtu.id });
  const inPack = await insertEmployee({ firstName: 'InPack', lastName: `Reach${serial()}`, orgUnitId: pack.id });
  const nowhere = await insertEmployee({ firstName: 'NoUnit', lastName: `Reach${serial()}` });
  for (const employee of [inMtu, inPack, nowhere]) {
    await creditCarton(sc, scShift, employee);
  }
  return { prod, sc, mtu, pack, elsewhere, scShift, inMtu, inPack, nowhere };
}

async function creditCarton(unit, instance, employee) {
  const { rows: [carton] } = await pool.query(
    `INSERT INTO production_output_cartons
       (site_id, org_unit_id, shift_instance_id, product_code, batch, declared_quantity,
        expected_bags, label_id, label_raw, employee_id)
     VALUES ($1, $2, $3, 'PLAS8NN005TU120', '095L-REACH', 100, 1, $4, 'raw', $5) RETURNING id`,
    [site.id, unit.id, instance.id, `REACH${serial()}`, employee.id]
  );
  await pool.query(
    `INSERT INTO production_output_bags
       (carton_id, shift_instance_id, product_code, batch, quantity, label_id, label_raw, employee_id)
     VALUES ($1, $2, 'PLAS8NN005TU120', '095L-REACH', 100, $3, 'raw', $4)`,
    [carton.id, instance.id, `REACHBAG${serial()}`, employee.id]
  );
}

function reachSummaryPath(fixture, format = '') {
  return `/outputs/summary?orgUnitId=${fixture.sc.id}&date=${PRODUCTION_DATE}${format}`;
}

test('an Area supervisor reads the people of his own Area in the Section summary, and nobody else (#657)', async () => {
  const fixture = await insertReachFixture();
  const areaSupervisor = await insertAccount({ grants: [{ orgUnitId: fixture.mtu.id, write: false }] });
  const { status, body } = await get(areaSupervisor.token, reachSummaryPath(fixture));
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.deepStrictEqual(body.rows.map((row) => row.employeeId), [String(fixture.inMtu.id)]);
  assert.strictEqual(body.scope.restricted, true);
  assert.deepStrictEqual(body.scope.orgUnits, [{ id: String(fixture.mtu.id), code: fixture.mtu.code, name: fixture.mtu.name }]);
  assert.strictEqual(body.unattributed, null);
});

test('a Section supervisor reads every row and the unattributed total (#657)', async () => {
  const fixture = await insertReachFixture();
  const supervisor = await insertAccount({ grants: [{ orgUnitId: fixture.sc.id }] });
  const { status, body } = await get(supervisor.token, reachSummaryPath(fixture));
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.strictEqual(body.rows.length, 3);
  assert.deepStrictEqual(body.unattributed, { cartons: 0, bags: 0, pcs: 0 });
  assert.deepStrictEqual(body.scope, { restricted: false, orgUnits: [] });
});

test('a Department manager reads every Section beneath, all rows, unrestricted (#657)', async () => {
  const fixture = await insertReachFixture();
  const manager = await insertAccount({ grants: [{ orgUnitId: fixture.prod.id, write: false }] });
  const { status, body } = await get(manager.token, reachSummaryPath(fixture));
  assert.strictEqual(status, 200, JSON.stringify(body));
  assert.strictEqual(body.rows.length, 3);
  assert.strictEqual(body.scope.restricted, false);
  assert.notStrictEqual(body.unattributed, null);
});

test('a caller granted only in another Section is refused the summary, as JSON and as CSV (#657)', async () => {
  const fixture = await insertReachFixture();
  const stranger = await insertAccount({ grants: [{ orgUnitId: fixture.elsewhere.id }] });
  for (const format of ['', '&format=csv']) {
    const { status, body } = await get(stranger.token, reachSummaryPath(fixture, format));
    assert.strictEqual(status, 403, format);
    assert.strictEqual(body.code, 'OUTSIDE_GRANTED_ORG_UNITS', format);
  }
});

test('the CSV of a restricted caller carries exactly the visible rows (#657)', async () => {
  const fixture = await insertReachFixture();
  const areaSupervisor = await insertAccount({ grants: [{ orgUnitId: fixture.mtu.id, write: false }] });
  const response = await fetch(`${base}/api/production${reachSummaryPath(fixture, '&format=csv')}`, { headers: areaSupervisor.token });
  assert.strictEqual(response.status, 200);
  const csv = await response.text();
  assert.ok(csv.includes(fixture.inMtu.display_name), csv);
  assert.ok(!csv.includes(fixture.inPack.display_name), csv);
  assert.ok(!csv.includes(fixture.nowhere.display_name), csv);
  assert.strictEqual(csv.replace(/^\uFEFF/, '').trimEnd().split('\r\n').length, 2);
});

test('a linked Area supervisor reads a named person inside his Area, not one outside it (#657)', async () => {
  const fixture = await insertReachFixture();
  const own = await insertEmployee({ firstName: 'Area', lastName: `Supervisor${serial()}`, orgUnitId: fixture.mtu.id });
  const areaSupervisor = await insertAccount({ grants: [{ orgUnitId: fixture.mtu.id, write: false }], employeeId: own.id });
  const day = `date=${PRODUCTION_DATE}`;

  const inside = await get(areaSupervisor.token, `/outputs/mine?employeeId=${fixture.inMtu.id}&${day}`);
  assert.strictEqual(inside.status, 200, JSON.stringify(inside.body));
  assert.strictEqual(inside.body.employee.id, String(fixture.inMtu.id));
  assert.strictEqual(inside.body.cartons.length, 1);
  assert.deepStrictEqual(inside.body.totals, { cartons: 1, bags: 1, pcs: 100 });

  const outside = await get(areaSupervisor.token, `/outputs/mine?employeeId=${fixture.inPack.id}&${day}`);
  assert.strictEqual(outside.status, 403);
  assert.strictEqual(outside.body.code, 'OUTSIDE_GRANTED_ORG_UNITS');

  const noWorkUnit = await get(areaSupervisor.token, `/outputs/mine?employeeId=${fixture.nowhere.id}&orgUnitId=${fixture.sc.id}&${day}`);
  assert.strictEqual(noWorkUnit.status, 403);

  const mine = await get(areaSupervisor.token, `/outputs/mine?${day}`);
  assert.strictEqual(mine.status, 200, JSON.stringify(mine.body));
  assert.strictEqual(mine.body.employee.id, String(own.id));

  // A write still credits the caller, whoever employeeId names (#646).
  const opened = await post(
    areaSupervisor.token,
    outputsPath(fixture.sc.id, fixture.scShift.id),
    { ...scan({ tem: temPayload({ batch: `095L-REACHW${serial()}`, quantity: 200 }), id: idPayload() }), employeeId: String(fixture.inMtu.id) }
  );
  assert.strictEqual(opened.status, 201, JSON.stringify(opened.body));
  assert.strictEqual(opened.body.carton.employeeId, String(own.id));
});

test('an Employee with no work Org Unit is absent for an Area supervisor and present for a Section supervisor (#657)', async () => {
  const fixture = await insertReachFixture();
  const areaSupervisor = await insertAccount({ grants: [{ orgUnitId: fixture.mtu.id, write: false }] });
  const sectionSupervisor = await insertAccount({ grants: [{ orgUnitId: fixture.sc.id }] });
  const restricted = await get(areaSupervisor.token, reachSummaryPath(fixture));
  assert.ok(!restricted.body.rows.some((row) => row.employeeId === String(fixture.nowhere.id)));
  const full = await get(sectionSupervisor.token, reachSummaryPath(fixture));
  assert.ok(full.body.rows.some((row) => row.employeeId === String(fixture.nowhere.id)));
});

// ---------------------------------------------------------------------------
// Scans racing a cancel, and racing the other door (issue #709).
// ---------------------------------------------------------------------------

// Waits, bounded, until some backend is blocked on a lock: the racing scan has
// reached the carton the cancel holds. Falls through after the bound so a
// miss reads as a failed assertion, never a hang.
async function waitForBlockedBackend() {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    const { rowCount } = await pool.query(
      `SELECT 1 FROM pg_stat_activity
        WHERE datname = current_database() AND wait_event_type = 'Lock' AND pid <> pg_backend_pid()`
    );
    if (rowCount > 0) return;
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
}

test('a bag scanned while its carton is being cancelled is told the carton was cancelled (#709)', async () => {
  const carton = await openCartonForTest('095L-CANCEL-RACE', 300);
  const holder = await pool.connect();
  try {
    await holder.query('BEGIN');
    await holder.query('SELECT id FROM production_output_cartons WHERE id = $1 FOR UPDATE', [carton.id]);
    await holder.query(
      `UPDATE production_output_cartons
          SET status = 'cancelled', cancelled_at = now(),
              cancelled_by_account_id = $2, cancel_reason = 'race test'
        WHERE id = $1`,
      [carton.id, operator.id]
    );
    const racing = scanBag(operator.token, {
      ...scan({ tem: temPayload({ batch: '095L-CANCEL-RACE', quantity: 100 }), id: idPayload() }),
      cartonId: carton.id
    });
    await waitForBlockedBackend();
    await holder.query('COMMIT');
    const answer = await racing;
    assert.strictEqual(answer.status, 409, JSON.stringify(answer.body));
    assert.strictEqual(answer.body.code, 'CARTON_CANCELLED', JSON.stringify(answer.body));
  } finally {
    await holder.query('ROLLBACK').catch(() => {});
    holder.release();
  }
});

test('a tem read at the carton door and the bag door at once is stored once (#709)', async () => {
  for (let round = 0; round < 15; round += 1) {
    const batch = `095L-DOORS-${round}`;
    // A carton whose bags hold 200, so a 150-pcs tem is a bag here and a carton
    // at the default door (more than 100).
    const wide = await openCarton(operator.token, {
      ...scan({ tem: temPayload({ batch, quantity: 2000 }), id: idPayload() }),
      bagSize: 200
    });
    assert.strictEqual(wide.status, 201, JSON.stringify(wide.body));
    const tem = temPayload({ batch, quantity: 150 });
    const symbol = idPayload();
    const labelId = symbol.split('*')[2];

    const [asCarton, asBag] = await Promise.all([
      openCarton(operator.token, scan({ tem, id: symbol })),
      scanBag(operator.token, { ...scan({ tem, id: symbol }), cartonId: wide.body.carton.id })
    ]);
    const statuses = [asCarton.status, asBag.status].sort();
    assert.ok(
      statuses[0] === 201 && statuses[1] === 409,
      `round ${round}: ${JSON.stringify([asCarton, asBag])}`
    );
    const refused = asCarton.status === 409 ? asCarton : asBag;
    assert.strictEqual(refused.body.code, 'LABEL_ALREADY_SCANNED');

    const { rows: [live] } = await pool.query(
      `SELECT (SELECT count(*) FROM production_output_cartons WHERE label_id = $1 AND cancelled_at IS NULL)
            + (SELECT count(*) FROM production_output_bags WHERE label_id = $1 AND cancelled_at IS NULL) AS live`,
      [labelId]
    );
    assert.strictEqual(Number(live.live), 1, `round ${round}: stored ${live.live} times`);
  }
});
