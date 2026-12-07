# 0072. The API runs as a role that owns nothing; migrations run as the owner

## Status

Accepted. The role exists after migration `1805700000000_api-login-role`; a
deployment opts in by setting two secrets (below). Until then nothing changes.

## Context

The API has always connected as the role that ran every migration (`src/platform/db.js`).
That role owns every table and, on a self-hosted cluster such as CT100, is
usually a superuser. So the blast radius of one bad query in one route was the
whole cluster: DROP, ALTER, TRUNCATE, `COPY ... TO PROGRAM`, reading
`pg_authid`. The deny-all RLS floor (ADR-0004) does not narrow this, because it
was built to keep the hosted provider's `anon` and `authenticated` out, and the
API's own role bypasses it.

The second database already works the other way: the API reaches the MTU KPI
catalogue (ADR-0055) as `lean_app`, which can read and append and nothing else.

## Decision

The API connects as `platform_api`: LOGIN, BYPASSRLS, not a superuser, owning
nothing, with SELECT/INSERT/UPDATE/DELETE on every table in `public`, use of
every sequence and EXECUTE on every function, and the same by default on
whatever the owner creates later. Migrations keep running as the owner, through
`MIGRATION_DATABASE_URL` in `deploy/deploy.sh`.

**BYPASSRLS is kept on purpose.** The API's authorization is each Module's own
checks (Grants, Org Unit scope, permission codes), not RLS. Writing
per-table policies for the API would be a second, parallel authorization
model to keep in step with the first; that is a different decision, not this
one. What this one removes is ownership and superuser, which no request needs.

## Consequences

- CI runs the integration suite as `platform_api`, so a table, sequence or
  function the API cannot reach fails a pull request, not a deploy.
- A migration that creates objects as a different role from the one that ran
  this migration must grant them to `platform_api` itself; default privileges
  only cover objects created by the role that set them.
- To opt in on a deployment: `ALTER ROLE platform_api WITH PASSWORD '...'`, set
  the repository secret `MIGRATION_DATABASE_URL` to the current (owner)
  `DATABASE_URL`, then set `DATABASE_URL` to the `platform_api` login. Rolling
  back is setting `DATABASE_URL` back.
- The migration creates `platform_api` only where the migrating role may create
  roles (a superuser, or CREATEROLE with BYPASSRLS); elsewhere it logs a notice
  and an operator creates the role with the block in `docs/deployment.md`
  (2026-12-06).
