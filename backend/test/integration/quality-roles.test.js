/*
 * The Quality Roles (issue #628, migration 1804800000000), measured over HTTP
 * against a real database. A Quality Inspector holds PPL_ASSESSMENT_CHANGE
 * without PPL_ASSESSMENT_QUESTION_CHANGE: he creates an Assessment and is
 * refused the Question bank. The Quality Team Leader holds both. A supervisor
 * with neither new Role still adds a Question, because the code moved with the
 * Roles that held CHANGE before.
 *
 * The Account's base `app_users.role` is the ordinary 'operator', so every door
 * it opens comes from a row in `app_user_roles`, never from its rank. The test
 * deletes exactly the rows it inserted.
 */

const test = require('node:test');
const assert = require('node:assert');
const { tokenFor } = require('../helpers/session');

let server;
let base;
let pool;
let closePool;

const insertedAccountIds = [];
const insertedSiteIds = [];
const insertedOrgUnitIds = [];

let counter = 0;
function unique(prefix) {
  counter += 1;
  return `${prefix}${process.pid}${counter}`;
}

async function insertAccount({ role }) {
  const subject = unique('qr');
  const { rows: [row] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active, approval_status)
     VALUES ($1, 'Quality Role Test Account', $2, $3, true, 'approved') RETURNING id`,
    [`${subject}@example.com`, role, subject]
  );
  insertedAccountIds.push(row.id);
  return { id: row.id, token: { authorization: `Bearer ${await tokenFor(subject)}` } };
}

async function giveRole(account, roleCode) {
  await pool.query(
    `INSERT INTO app_user_roles (app_user_id, app_role_id)
     SELECT $1, id FROM app_roles WHERE code = $2`,
    [account.id, roleCode]
  );
}

async function call(account, path, { method = 'GET', body } = {}) {
  const response = await fetch(`${base}${path}`, {
    method,
    headers: {
      ...account.token,
      ...(body === undefined ? {} : { 'content-type': 'application/json' })
    },
    body: body === undefined ? undefined : JSON.stringify(body)
  });
  const payload = await response.json().catch(() => null);
  return { status: response.status, payload };
}

let inspector;
let supervisor;
let processUnitId;

async function seedQuestions(orgUnitId, count) {
  for (let i = 1; i <= count; i += 1) {
    await pool.query(
      `INSERT INTO assessment_questions
         (org_unit_id, question_text, option_a, option_b, option_c, correct_option, explanation)
       VALUES ($1, $2, $3, $4, $5, 'C', $6)`,
      [orgUnitId, `Câu ${i} của quy trình này là gì?`, `Phương án A ${i}`, `Phương án B ${i}`, `Phương án C ${i}`, `Lý do ${i}.`]
    );
  }
}

function newQuestion(tag) {
  return {
    orgUnitId: processUnitId,
    questionText: `Câu hỏi mới ${tag} về braiding là gì?`,
    optionA: `Phương án A ${tag}`,
    optionB: `Phương án B ${tag}`,
    optionC: `Phương án C ${tag}`,
    correctOption: 'C',
    explanation: 'Lý do.'
  };
}

function newAssessment(tag) {
  return { orgUnitId: processUnitId, title: `Kiểm tra chất lượng ${tag}`, questionCount: 10 };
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

  const { rows: [site] } = await pool.query(
    `INSERT INTO sites (code, name, timezone)
     VALUES ($1, 'Quality Role Test Site', 'Asia/Ho_Chi_Minh') RETURNING id`,
    [unique('ST')]
  );
  insertedSiteIds.push(site.id);

  const { rows: [unit] } = await pool.query(
    `INSERT INTO org_units (site_id, parent_id, code, name, unit_type)
     VALUES ($1, NULL, $2, 'Quality Role Process', 'area') RETURNING id`,
    [site.id, unique('OU')]
  );
  processUnitId = unit.id;
  insertedOrgUnitIds.push(unit.id);
  await seedQuestions(processUnitId, 10);

  inspector = await insertAccount({ role: 'operator' });
  supervisor = await insertAccount({ role: 'supervisor' });
  for (const account of [inspector, supervisor]) {
    await pool.query(
      'INSERT INTO app_user_org_units (app_user_id, org_unit_id, can_write) VALUES ($1, $2, true)',
      [account.id, processUnitId]
    );
  }
  await giveRole(inspector, 'ROLE_QUALITY_INSPECTOR');
});

test.after(async () => {
  await pool.query('DELETE FROM assessments WHERE site_id = ANY($1)', [insertedSiteIds]);
  await pool.query('DELETE FROM assessment_questions WHERE org_unit_id = ANY($1)', [insertedOrgUnitIds]);
  await pool.query('DELETE FROM app_user_roles WHERE app_user_id = ANY($1)', [insertedAccountIds]);
  await pool.query('DELETE FROM app_user_org_units WHERE app_user_id = ANY($1)', [insertedAccountIds]);
  await pool.query('DELETE FROM app_users WHERE id = ANY($1)', [insertedAccountIds]);
  await pool.query('DELETE FROM org_units WHERE id = ANY($1)', [insertedOrgUnitIds]);
  await pool.query('DELETE FROM sites WHERE id = ANY($1)', [insertedSiteIds]);
  await new Promise((resolve) => server.close(resolve));
  await closePool();
});

test('a Quality Inspector creates an Assessment but is refused the Question bank', async () => {
  const created = await call(inspector, '/api/people/assessments', {
    method: 'POST',
    body: newAssessment('inspector')
  });
  assert.ok([200, 201].includes(created.status), JSON.stringify(created.payload));

  const refused = await call(inspector, '/api/people/assessment-questions', {
    method: 'POST',
    body: newQuestion('inspector')
  });
  assert.strictEqual(refused.status, 403, JSON.stringify(refused.payload));
  assert.strictEqual(refused.payload.code, 'PERMISSION_REQUIRED');
  assert.strictEqual(refused.payload.permission, 'PPL_ASSESSMENT_QUESTION_CHANGE');
});

test('the same Account in the Quality Team Leader Role does both', async () => {
  await giveRole(inspector, 'ROLE_QUALITY_TEAM_LEADER');

  const created = await call(inspector, '/api/people/assessments', {
    method: 'POST',
    body: newAssessment('team leader')
  });
  assert.ok([200, 201].includes(created.status), JSON.stringify(created.payload));

  const added = await call(inspector, '/api/people/assessment-questions', {
    method: 'POST',
    body: newQuestion('team leader')
  });
  assert.ok([200, 201].includes(added.status), JSON.stringify(added.payload));
});

test('a supervisor with no Quality Role still adds a Question', async () => {
  const added = await call(supervisor, '/api/people/assessment-questions', {
    method: 'POST',
    body: newQuestion('supervisor')
  });
  assert.ok([200, 201].includes(added.status), JSON.stringify(added.payload));
});
