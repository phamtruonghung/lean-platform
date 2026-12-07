/*
 * The `platform_api` login (ADR-0072, migration 1805700000000_api-login-role)
 * measured in the catalogs: what the migration grants when its role may create
 * roles, what it leaves alone when it may not, and that the operator block in
 * docs/deployment.md ("The API's database login") closes that gap.
 *
 * A named exception to the HTTP seam, like schema.test.js: the subject is the
 * migrated database and its catalog. Everything privileged runs through the
 * owner pool (a superuser in CI and locally). The no-CREATEROLE cases run in a
 * SCRATCH database owned by a scratch role, created and dropped here. Roles are
 * cluster-wide and the suite itself runs as `platform_api` in CI, so this file
 * never drops or alters `platform_api`.
 */

const test = require('node:test');
const assert = require('node:assert');
const path = require('node:path');
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const { Client } = require('pg');
const { ownerPool, ownerUrl } = require('../helpers/owner');

const BACKEND_DIR = path.join(__dirname, '..', '..');
const DEPLOYMENT_DOC = path.join(BACKEND_DIR, '..', 'docs', 'deployment.md');
const MIGRATION_NAME = '1805700000000_api-login-role';

const suffix = `${process.pid}_${Date.now().toString(36)}`;
const scratchRole = `scratch_owner_${suffix}`;
const scratchDb = `scratch_api_role_${suffix}`;
const scratchPassword = `pw_${suffix}`;

let admin;
let scratchUrl;
let roleBefore;

function urlFor(user, password, database) {
  const url = new URL(ownerUrl());
  if (user !== undefined) {
    url.username = user;
    url.password = password;
  }
  if (database !== undefined) url.pathname = `/${database}`;
  return url.toString();
}

function superuserUrlFor(database) {
  const url = new URL(ownerUrl());
  url.pathname = `/${database}`;
  return url.toString();
}

async function apiRoleRow(client) {
  const { rows } = await client.query(
    `SELECT rolname, rolsuper, rolinherit, rolcreaterole, rolcreatedb, rolcanlogin,
            rolreplication, rolbypassrls, rolconnlimit, rolvaliduntil
       FROM pg_roles WHERE rolname = 'platform_api'`
  );
  return rows[0] || null;
}

function migrate(databaseUrl, ...args) {
  const env = {
    ...process.env,
    DATABASE_URL: databaseUrl,
    // node-pg-migrate does not print server notices; this preload does.
    NODE_OPTIONS: `${process.env.NODE_OPTIONS || ''} --require ${path.join(__dirname, '..', 'helpers', 'log-pg-notices.js')}`.trim()
  };
  delete env.MIGRATION_DATABASE_URL;
  delete env.OWNER_DATABASE_URL;
  const result = spawnSync('npm', ['run', 'migrate', ...(args.length ? ['--', ...args] : [])], { cwd: BACKEND_DIR, env, encoding: 'utf8' });
  return { status: result.status, output: `${result.stdout}${result.stderr}` };
}

function ownerBlockSql() {
  const doc = fs.readFileSync(DEPLOYMENT_DOC, 'utf8');
  const match = doc.match(/<!-- platform_api-owner-block:start -->([\s\S]*?)<!-- platform_api-owner-block:end -->/);
  assert.ok(match, 'docs/deployment.md holds the owner block between its markers');
  const fenced = match[1].match(/```sql\n([\s\S]*?)```/);
  assert.ok(fenced, 'the owner block is a sql fence');
  return fenced[1];
}

// Every privilege the API needs, read from the catalogs of the database the
// client is connected to. Returns the roles that own platform_api's default ACLs.
async function assertApiGrants(client) {
  const { rows: [role] } = await client.query(
    `SELECT oid, rolcanlogin, rolbypassrls, rolsuper, rolcreatedb, rolcreaterole
       FROM pg_roles WHERE rolname = 'platform_api'`
  );
  assert.ok(role, 'platform_api exists');
  assert.strictEqual(role.rolcanlogin, true, 'it can log in');
  assert.strictEqual(role.rolbypassrls, true, 'it bypasses row level security');
  assert.strictEqual(role.rolsuper, false, 'it is not a superuser');
  assert.strictEqual(role.rolcreatedb, false, 'it cannot create databases');
  assert.strictEqual(role.rolcreaterole, false, 'it cannot create roles');

  // What GRANT ... ON ALL TABLES covers: tables, partitioned tables, views,
  // materialized views and foreign tables.
  const { rows: tables } = await client.query(
    `SELECT c.relname,
            array(SELECT DISTINCT a.privilege_type
                    FROM aclexplode(c.relacl) a WHERE a.grantee = $1
                  ORDER BY 1) AS privs
       FROM pg_class c
      WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
      ORDER BY c.relname`,
    [role.oid]
  );
  assert.ok(tables.length > 0, 'public holds tables');
  for (const table of tables) {
    assert.deepStrictEqual(table.privs, ['DELETE', 'INSERT', 'SELECT', 'UPDATE'], `table ${table.relname}`);
  }

  const { rows: sequences } = await client.query(
    `SELECT c.relname,
            array(SELECT DISTINCT a.privilege_type
                    FROM aclexplode(c.relacl) a WHERE a.grantee = $1
                  ORDER BY 1) AS privs
       FROM pg_class c
      WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'S'
      ORDER BY c.relname`,
    [role.oid]
  );
  assert.ok(sequences.length > 0, 'public holds sequences');
  for (const sequence of sequences) {
    assert.deepStrictEqual(sequence.privs, ['SELECT', 'UPDATE', 'USAGE'], `sequence ${sequence.relname}`);
  }

  // ON ALL FUNCTIONS covers functions, aggregates and window functions, not procedures.
  const { rows: functions } = await client.query(
    `SELECT p.oid::regprocedure::text AS signature,
            EXISTS (SELECT 1 FROM aclexplode(p.proacl) a
                     WHERE a.grantee = $1 AND a.privilege_type = 'EXECUTE') AS can_execute
       FROM pg_proc p
      WHERE p.pronamespace = 'public'::regnamespace AND p.prokind IN ('f', 'a', 'w')
      ORDER BY 1`,
    [role.oid]
  );
  assert.ok(functions.length > 0, 'public holds functions');
  for (const fn of functions) {
    assert.strictEqual(fn.can_execute, true, `function ${fn.signature}`);
  }

  const { rows: [schema] } = await client.query(
    `SELECT EXISTS (SELECT 1 FROM aclexplode((SELECT nspacl FROM pg_namespace WHERE nspname = 'public')) a
                     WHERE a.grantee = $1 AND a.privilege_type = 'USAGE') AS usage`,
    [role.oid]
  );
  assert.strictEqual(schema.usage, true, 'USAGE on schema public');

  const { rows: [db] } = await client.query(
    `SELECT EXISTS (SELECT 1 FROM aclexplode((SELECT datacl FROM pg_database WHERE datname = current_database())) a
                     WHERE a.grantee = $1 AND a.privilege_type = 'CONNECT') AS connect`,
    [role.oid]
  );
  assert.strictEqual(db.connect, true, 'CONNECT on the current database');

  // Tables, sequences and functions created later must reach the API too.
  const { rows: defaults } = await client.query(
    `SELECT d.defaclobjtype AS kind, pg_get_userbyid(d.defaclrole) AS owner,
            array(SELECT DISTINCT a.privilege_type
                    FROM aclexplode(d.defaclacl) a WHERE a.grantee = $1
                  ORDER BY 1) AS privs
       FROM pg_default_acl d
      WHERE d.defaclnamespace = 'public'::regnamespace
      ORDER BY d.defaclobjtype, 2`,
    [role.oid]
  );
  const expected = {
    r: ['DELETE', 'INSERT', 'SELECT', 'UPDATE'],
    S: ['SELECT', 'UPDATE', 'USAGE'],
    f: ['EXECUTE']
  };
  const owners = new Set();
  for (const [kind, privs] of Object.entries(expected)) {
    const found = defaults.filter((d) => d.kind === kind && d.privs.length > 0);
    assert.ok(found.length > 0, `a default ACL for object type ${kind}`);
    for (const d of found) {
      assert.deepStrictEqual(d.privs, privs, `default ACL ${kind} of ${d.owner}`);
      owners.add(d.owner);
    }
  }
  return [...owners].sort();
}

// Every ACL in the connected database that names platform_api.
async function apiAclMentions(client) {
  const { rows } = await client.query(
    `WITH api AS (SELECT oid FROM pg_roles WHERE rolname = 'platform_api'),
          acls AS (
            SELECT 'pg_class' AS source, relacl AS acl FROM pg_class
            UNION ALL SELECT 'pg_proc', proacl FROM pg_proc
            UNION ALL SELECT 'pg_namespace', nspacl FROM pg_namespace
            UNION ALL SELECT 'pg_type', typacl FROM pg_type
            UNION ALL SELECT 'pg_attribute', attacl FROM pg_attribute
            UNION ALL SELECT 'pg_database', datacl FROM pg_database WHERE datname = current_database()
            UNION ALL SELECT 'pg_default_acl', defaclacl FROM pg_default_acl
          )
     SELECT acls.source, count(*)::int AS n
       FROM acls, api, aclexplode(acls.acl) a
      WHERE a.grantee = api.oid OR a.grantor = api.oid
      GROUP BY acls.source`
  );
  return rows;
}

test.before(async () => {
  admin = ownerPool();
  roleBefore = await apiRoleRow(admin);
  await admin.query(
    `CREATE ROLE ${scratchRole} WITH LOGIN PASSWORD '${scratchPassword}' NOSUPERUSER NOCREATEROLE NOCREATEDB`
  );
  await admin.query(`CREATE DATABASE ${scratchDb} OWNER ${scratchRole}`);
  scratchUrl = urlFor(scratchRole, scratchPassword, scratchDb);

  // Migrations before this one (deny-all-rls alters the cluster's powerbi_reader
  // role) need more than a plain database owner, so the scratch owner is a
  // superuser only while the earlier migrations run and becomes a plain owner
  // again before the one under test does. The schema stays owned by it.
  const earlier = fs.readdirSync(path.join(BACKEND_DIR, 'migrations'))
    .filter((file) => file.endsWith('.js') && file < `${MIGRATION_NAME}.js`);
  await admin.query(`ALTER ROLE ${scratchRole} SUPERUSER`);
  const prepared = migrate(scratchUrl, String(earlier.length));
  await admin.query(`ALTER ROLE ${scratchRole} NOSUPERUSER`);
  assert.strictEqual(prepared.status, 0, prepared.output);
});

test.after(async () => {
  try {
    await admin.query('SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = $1', [scratchDb]);
    await admin.query(`DROP DATABASE IF EXISTS ${scratchDb}`);
    await admin.query(`DROP ROLE IF EXISTS ${scratchRole}`);
  } finally {
    await admin.end();
  }
});

test('a migrating role without CREATEROLE logs a notice, grants nothing and still records the migration', async (t) => {
  const first = migrate(scratchUrl);
  assert.strictEqual(first.status, 0, first.output);
  assert.match(first.output, new RegExp(`platform_api not created: ${scratchRole} lacks CREATEROLE`));
  const [notice] = first.output.match(/^NOTICE: platform_api not created: .* see docs\/deployment\.md$/m) || [];
  assert.ok(notice, 'the notice is printed on its own line');
  t.diagnostic(notice);

  const client = new Client({ connectionString: superuserUrlFor(scratchDb) });
  await client.connect();
  try {
    const { rows } = await client.query('SELECT 1 FROM pgmigrations WHERE name = $1', [MIGRATION_NAME]);
    assert.strictEqual(rows.length, 1, 'the migration is recorded as applied');
    assert.deepStrictEqual(await apiAclMentions(client), [], 'no privilege in the scratch database names platform_api');
  } finally {
    await client.end();
  }

  assert.deepStrictEqual(await apiRoleRow(admin), roleBefore, 'platform_api is exactly as it was');

  const second = migrate(scratchUrl);
  assert.strictEqual(second.status, 0, second.output);
  assert.match(second.output, /No migrations to run/i);
});

test('the migration run by a superuser leaves the API every privilege it needs', async () => {
  const owners = await assertApiGrants(admin);
  assert.ok(owners.length > 0, 'default privileges belong to the migrating role');
});

test('the documented owner block, run twice by a superuser, gives the API every privilege and default privileges on the scratch owner', async () => {
  const sql = ownerBlockSql();
  const client = new Client({ connectionString: superuserUrlFor(scratchDb) });
  await client.connect();
  try {
    await client.query(sql);
    await client.query(sql);
    assert.deepStrictEqual(await assertApiGrants(client), [scratchRole]);
  } finally {
    await client.end();
  }
});
