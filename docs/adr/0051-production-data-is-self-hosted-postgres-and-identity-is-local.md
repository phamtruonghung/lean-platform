---
status: accepted
---

# Production data is self-hosted PostgreSQL, and identity is local passwords

Date: 2026-10-19

Partly supersedes ADR-0002, which put Postgres and authentication in Supabase
Cloud. That is no longer how production runs, and the docs saying so misled an
operator.

## What production is

The production deployment ("VIProd") runs the API and the frontend on LXC
CT102 from `deploy/compose.yml`. Its PostgreSQL is self-hosted on LXC CT100,
not Supabase. The API reaches it through `DATABASE_URL`, which the Release
workflow takes from the repository secret of that name. The database on CT100
is the identity store; Supabase is out of the picture for this deployment.

Sign-in uses the Platform's own passwords (issue #267; ADR-0022 for the
Employee link, ADR-0045 for the administrator who has none). The repository
variable `AUTH_PASSWORD_MODE` is `local`. The `SUPABASE_*` repository
variables are still set but nothing reads them while the mode is `local`.

## What stays true of ADR-0002

The API is still a Node service in an LXC container we operate, and the k3s
platform is still not used. The Supabase code paths are kept on purpose:
`AUTH_PASSWORD_MODE=supabase` (the default when unset) verifies a Supabase
JWT, and a second deployment, the home LXC 150 box named in issue #267, still
runs that way against Supabase. Both doors are supported; production is the
`local` one on self-hosted Postgres.

## What this reverses from ADR-0002

ADR-0002 chose Supabase so that we would not operate a database, a backup
regime or an identity provider. For production we now operate the database
(CT100) and hold the credentials (`account_credentials`, scrypt hashes,
revocable sessions). Backups, upgrades and recovery of CT100 are ours.

## Recorded

Measured on CT100 on 2026-12-06 13:46 UTC, against database `leanplatform`, by
a read-only probe run as the OS user `postgres`.

| Fact | Value |
| --- | --- |
| `version()` | `PostgreSQL 18.6 (Ubuntu 18.6-1.pgdg24.04+2) on x86_64-pc-linux-gnu, compiled by gcc (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0, 64-bit` |
| `server_version_num` | 180006 |
| Database / schema | `leanplatform` / `public` (156 tables, 65 migrations applied) |
| `pg_cron` available | no (no row in `pg_available_extensions`) |
| `pg_cron` installed | no (no row in `pg_extension`) |
| `shared_preload_libraries` | `pg_stat_statements` |
| `cron.job` | does not exist |
| Newest partitions | `measurements_202710` and `audit_log_202710`, `FROM ('2027-10-01 00:00:00+00') TO ('2027-11-01 00:00:00+00')` |
| Default partitions | `measurements_default` 0 rows, `audit_log_default` 0 rows |

Consequences. CI and `docker compose` now pin `postgres:18-alpine` to match
CT100's major version. `pg_cron` is absent on CT100, so `sqdcp_maintenance()`
is not scheduled there and partitions exist only through October 2027: from
2027-11-01 00:00 UTC, inserts land in the default partitions. The remediation
is the owner's call and is tracked in #694.

To re-run the measurement, point the probe at `docs/ct100-probe.sql`. It sets
`default_transaction_read_only = on` and contains no DDL or DML. The connection
shape used, with `$B64` the base64 of the file:

```sh
ssh pve-vps "pct exec 100 -- bash -c 'echo $B64 | base64 -d > /tmp/ct100_probe.sql; runuser -u postgres -- psql -d leanplatform -X -v ON_ERROR_STOP=1 -f /tmp/ct100_probe.sql'"
```

## Not recorded

These facts are not in the repository and are deliberately not guessed here.
Confirm them on CT100 and amend this ADR or the docs that point at it.

- CT100's backup arrangement: not recorded.
- Whether `powerbi_reader` is reachable on CT100, and by what host: not recorded.
- Whether the Supabase-provisioned roles `anon` and `authenticated` exist on
  CT100: not recorded.

## Consequences

Migrations are unchanged and remain immutable history; several migration
comments still say "Supabase Cloud" and describe the world as it was when they
were written. They are not edited.
