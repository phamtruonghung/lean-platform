/*
 * The privacy notice's settings and acknowledgement, over HTTP, against a real
 * database and a real local session — the same seam as plant.test.js (see that
 * file's header). Inserts its own `app_users` rows and removes them again; the
 * single settings row is restored to its starting values in `test.after()`, and
 * this file's acknowledgements go with their Accounts (ON DELETE CASCADE).
 *
 * Needs a database with every migration applied. Set DATABASE_URL first.
 */

const test = require('node:test');
const assert = require('node:assert');
const { tokenFor } = require('../helpers/session');

let server;
let base;
let pool;
let closePool;
let adminHeaders;
let memberHeaders;
let original;
const insertedAccountIds = [];

async function headersFor(subject) {
  return { authorization: `Bearer ${await tokenFor(subject)}` };
}

function json(headers) {
  return { ...headers, 'content-type': 'application/json' };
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

  const adminSubject = `privacy-admin-${process.pid}`;
  const memberSubject = `privacy-member-${process.pid}`;
  const { rows: [admin] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active)
     VALUES ($1, 'Privacy Test Admin', 'admin', $2, TRUE) RETURNING id`,
    [`${adminSubject}@example.com`, adminSubject]
  );
  const { rows: [member] } = await pool.query(
    `INSERT INTO app_users (email, display_name, role, external_subject, is_active)
     VALUES ($1, 'Privacy Test Member', 'operator', $2, TRUE) RETURNING id`,
    [`${memberSubject}@example.com`, memberSubject]
  );
  insertedAccountIds.push(admin.id, member.id);
  adminHeaders = await headersFor(adminSubject);
  memberHeaders = await headersFor(memberSubject);

  ({ rows: [original] } = await pool.query('SELECT * FROM privacy_notice_settings WHERE id = 1'));
  // Start from the unset state, whatever an earlier run or an operator left.
  await pool.query(
    `UPDATE privacy_notice_settings
        SET company_legal_name = NULL, company_address = NULL, dpo_name = NULL,
            dpo_email = NULL, dpo_phone = NULL, retention = '[]'::jsonb, notice_version = 1
      WHERE id = 1`
  );
});

test.after(async () => {
  await pool.query('DELETE FROM app_users WHERE id = ANY($1)', [insertedAccountIds]);
  await pool.query(
    `UPDATE privacy_notice_settings
        SET company_legal_name = $1, company_address = $2, dpo_name = $3, dpo_email = $4,
            dpo_phone = $5, retention = $6::jsonb, notice_version = $7, updated_by = NULL
      WHERE id = 1`,
    [
      original.company_legal_name,
      original.company_address,
      original.dpo_name,
      original.dpo_email,
      original.dpo_phone,
      JSON.stringify(original.retention),
      original.notice_version
    ]
  );
  await new Promise((resolve) => server.close(resolve));
  await closePool();
});

const put = (headers, body) =>
  fetch(`${base}/api/people/privacy-notice`, {
    method: 'PUT',
    headers: json(headers),
    body: JSON.stringify(body)
  });

const ackGet = (headers) => fetch(`${base}/api/people/privacy-notice/acknowledgement`, { headers });
const ackPost = (headers, body) =>
  fetch(`${base}/api/people/privacy-notice/acknowledgement`, {
    method: 'POST',
    headers: json(headers),
    body: JSON.stringify(body)
  });

test('the public notice is all nulls until an administrator fills it in, then shows the values', async () => {
  let response = await fetch(`${base}/api/auth/privacy-notice`);
  assert.strictEqual(response.status, 200);
  assert.deepStrictEqual(await response.json(), {
    notice: {
      version: 1,
      companyLegalName: null,
      companyAddress: null,
      dataProtectionContact: { name: null, email: null, phone: null },
      retention: []
    }
  });

  response = await put(adminHeaders, {
    companyLegalName: '  Test Co Ltd  ',
    companyAddress: '1 Test Street',
    dataProtectionContact: { name: 'Test DPO', email: 'dpo@example.com', phone: '' },
    retention: [{ category: 'Payroll', period: '10 years' }]
  });
  assert.strictEqual(response.status, 200);
  const expected = {
    notice: {
      version: 1,
      companyLegalName: 'Test Co Ltd',
      companyAddress: '1 Test Street',
      dataProtectionContact: { name: 'Test DPO', email: 'dpo@example.com', phone: null },
      retention: [{ category: 'Payroll', period: '10 years' }]
    }
  };
  assert.deepStrictEqual(await response.json(), expected);

  response = await fetch(`${base}/api/auth/privacy-notice`);
  assert.deepStrictEqual(await response.json(), expected);

  response = await fetch(`${base}/api/people/privacy-notice`, { headers: memberHeaders });
  assert.strictEqual(response.status, 200);
  assert.deepStrictEqual(await response.json(), expected);
});

test('a partial update leaves the other fields alone and an empty string clears one', async () => {
  const response = await put(adminHeaders, { companyAddress: '   ' });
  assert.strictEqual(response.status, 200);
  const { notice } = await response.json();
  assert.strictEqual(notice.companyAddress, null);
  assert.strictEqual(notice.companyLegalName, 'Test Co Ltd');
});

test('an Account without the permission cannot change the notice', async () => {
  const response = await put(memberHeaders, { companyLegalName: 'Nope' });
  assert.strictEqual(response.status, 403);
});

test('an unauthenticated write or read of the signed-in notice is refused', async () => {
  let response = await fetch(`${base}/api/people/privacy-notice`);
  assert.strictEqual(response.status, 401);
  response = await fetch(`${base}/api/people/privacy-notice`, {
    method: 'PUT',
    headers: { 'content-type': 'application/json' },
    body: '{}'
  });
  assert.strictEqual(response.status, 401);
});

test('invalid settings are refused with 400 and change nothing', async () => {
  const bad = [
    { companyLegalName: 5 },
    { companyLegalName: 'x'.repeat(501) },
    { dataProtectionContact: 'x' },
    { retention: 'x' },
    { retention: [{ category: 'Payroll' }] },
    { retention: [{ category: 'Payroll', period: 7 }] },
    { retention: ['x'] },
    { version: 0 },
    { version: 1.5 },
    { version: '2' }
  ];
  for (const body of bad) {
    const response = await put(adminHeaders, body);
    assert.strictEqual(response.status, 400, JSON.stringify(body));
  }
  const response = await fetch(`${base}/api/auth/privacy-notice`);
  assert.strictEqual((await response.json()).notice.companyLegalName, 'Test Co Ltd');
});

test('the acknowledgement flow: not yet, then acknowledged, idempotently', async () => {
  let response = await ackGet(memberHeaders);
  assert.strictEqual(response.status, 200);
  assert.deepStrictEqual(await response.json(), {
    currentVersion: 1,
    acknowledged: false,
    acknowledgedAt: null
  });

  response = await ackPost(memberHeaders, { version: 1 });
  assert.strictEqual(response.status, 200);
  const first = await response.json();
  assert.strictEqual(first.currentVersion, 1);
  assert.strictEqual(first.acknowledged, true);
  assert.ok(first.acknowledgedAt);

  response = await ackPost(memberHeaders, { version: 1 });
  assert.strictEqual(response.status, 200);
  assert.deepStrictEqual(await response.json(), first);

  response = await ackGet(memberHeaders);
  assert.deepStrictEqual(await response.json(), first);
});

test('acknowledging a version other than the current one is a 409', async () => {
  let response = await ackPost(memberHeaders, { version: 2 });
  assert.strictEqual(response.status, 409);
  response = await ackPost(adminHeaders, { version: 99 });
  assert.strictEqual(response.status, 409);
  response = await ackPost(adminHeaders, {});
  assert.strictEqual(response.status, 400);
});

test('bumping the version makes the Account unacknowledged again, and the version cannot go down', async () => {
  let response = await put(adminHeaders, { version: 2 });
  assert.strictEqual(response.status, 200);
  assert.strictEqual((await response.json()).notice.version, 2);

  response = await ackGet(memberHeaders);
  assert.deepStrictEqual(await response.json(), {
    currentVersion: 2,
    acknowledged: false,
    acknowledgedAt: null
  });

  response = await ackPost(memberHeaders, { version: 1 });
  assert.strictEqual(response.status, 409);

  response = await ackPost(memberHeaders, { version: 2 });
  assert.strictEqual((await response.json()).acknowledged, true);

  response = await put(adminHeaders, { version: 1 });
  assert.strictEqual(response.status, 400);
});

test('an unauthenticated acknowledgement is refused', async () => {
  let response = await fetch(`${base}/api/people/privacy-notice/acknowledgement`);
  assert.strictEqual(response.status, 401);
  response = await fetch(`${base}/api/people/privacy-notice/acknowledgement`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ version: 2 })
  });
  assert.strictEqual(response.status, 401);
});
