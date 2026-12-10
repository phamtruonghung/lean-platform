# Importing the historic non-conformance log

## Daily catch-up (scheduled)

The app stays the source of truth. Hermes cron `nc-catchup-daily` runs the
importer at 17:00 Asia/Ho_Chi_Minh (after QC's last 16:00 sync), script-only,
no agent. `scripts/nc-catchup-daily.sh` takes the importer from `origin/main`
(not the checked-out tree), exports the two CSVs read-only from CT100, stages
them into the backend container, previews, writes only if the preview is clean,
verifies counts, and cleans up.

What it does and does not import:

- It inserts only NCs whose `nc_id` is absent as `external_ref`
  (`source='import'`). `nc_id` -> `external_ref` is the only key.
- `judge='OK'` rows are never imported.
- A new defect string reuses an existing QLNC code by name, or gets
  `QLNC-<max+1>`. Nothing is renumbered. A QLNC code is created only when a row
  points at it.
- Curated rows with a blank name are skipped (logged as `skipped-blank-source`).
- Curated codes are upserted on every writing run, so the curated count moves
  (that is how Q26049-Q26052 arrived on 2026-12-10).
- The audit actor is account 2 (`withActor`).

**Known limit.** An NC typed by hand in the app (`source='manual'`, no
`external_ref`) that QC also logs in Excel will be imported a second time. Hand
entry and the QC log must not both record the same NC.

Run by hand: `scripts/nc-catchup-daily.sh --dry-run`. Flags: `--account-id N`,
`--nc-csv FILE`, `--defect-csv FILE`. Env: `NC_CATCHUP_HOSTS`, `NC_CATCHUP_REF`,
`NC_CATCHUP_NO_FETCH`. The Hermes wrapper `~/.hermes/scripts/nc-catchup-daily.sh`
runs the copy at `origin/main`. Log: `/root/.hermes/state/nc-catchup.log`, one
line per run. Disable with `hermes cron pause <id>` (`hermes cron list` shows
the id).

Failure modes:

- CT100 unreachable: `UNVERIFIED`, exit 1, a card.
- Mapping failure: nothing written, exit 1, a card naming the rows.
- Count or open/contained mismatch after write: exit 1, a card (the importer's
  own check rolls back inside the transaction).
- Dirty teardown: `NOT CLEAN`, exit 1.

A report card is filed only when something was inserted or the run failed
(idempotency key `nc-catchup-YYYYMMDD`).

## The original run (kept for the record)

A one-off load of the plant's historic quality log into `quality_issues`, by
`dev/import-nc-history.mjs` (pure mapping in `dev/nc-history-mapping.mjs`). The
rules it applies (which rows, quantity, status, defect codes, Org Unit, issue
numbers) are written at the top of the script. It adds no app code.

The source CSVs hold real plant data. They are never committed; keep them
outside the repository and delete the copies in the container afterwards.

## 1. Export the two CSVs from CT100

Connected to the `mtu` database (`mtu.quality.nc_issue` and
`mtu.quality.nc_defect_code` are the `quality` schema's tables there):

```
\copy quality.nc_issue       TO 'nc_issue.csv'       WITH CSV HEADER
\copy quality.nc_defect_code TO 'nc_defect_code.csv' WITH CSV HEADER
```

Free-text fields contain line breaks inside quoted values; the importer's
parser handles that. Measured 2026-12-10: 456 `nc_issue` rows (441 NG, so 441
are imported) and 52 `nc_defect_code` rows, one per curated code. On 2026-11-30
it was 441/426 and 48. These counts grow; the defect count comes from the
defect CSV.

QLNC numbering is incremental: a defect string already stored as a `QLNC-nnn`
code in the app reuses that code, new strings are numbered after the app's
highest QLNC number, and the run fails (before and inside the transaction) if a
new code's number is already taken under a different name. A QLNC code is created
only when some row points at it: defect strings on rows whose `car` is a curated
code create none.

## 2. Migrate first

The importer relies on migration `1805000000000` (a unique index on
`quality_issues (source, external_ref)`). It refuses to build over duplicate
pairs, and says which ones. Deploy as usual and the migration runs.

## 3. Preview, then load (production)

The backend container already has `DATABASE_URL` in its own environment. It is
read from there on CT100 and is never written into a file, a command line or
the repository.

```
docker exec <backend> mkdir -p /app/dev
docker cp dev/import-nc-history.mjs   <backend>:/app/dev/
docker cp dev/nc-history-mapping.mjs  <backend>:/app/dev/
docker cp nc_issue.csv                <backend>:/tmp/
docker cp nc_defect_code.csv          <backend>:/tmp/

# preview: reads, reports, writes nothing
docker exec <backend> node /app/dev/import-nc-history.mjs --account-id <n> \
  --nc-csv /tmp/nc_issue.csv --defect-csv /tmp/nc_defect_code.csv

# load: one transaction, all or nothing
docker exec <backend> node /app/dev/import-nc-history.mjs --account-id <n> \
  --nc-csv /tmp/nc_issue.csv --defect-csv /tmp/nc_defect_code.csv --write
```

`--account-id` is an active, approved Account; the audit trail names it. Read
the preview first: mapping failures must be 0 and the open/contained count must
be the same before and after. A second `--write` inserts 0 issues, 0 products
and 0 codes **for the rows it imported itself** — it is idempotent against rows
with `source='import'` and a matching `external_ref` only, so it cannot see, and
would duplicate, a Non-conformance entered by hand (see "Daily catch-up
(scheduled)" at the top).
