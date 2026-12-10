# Importing the historic non-conformance log

## Retired: one-off only

**This importer ran once, on 2026-11-30, and must not be run again.** That load
(426 Non-conformances, PR #632) was a single migration of the plant's historic
Excel log into `quality_issues`; it was not the start of a pipeline.

Since 2026-11-30 a Non-conformance is entered by a person in the app
(`/non-conformances`), and the app is the source of truth for them. The
`mtu.quality` schema — filled from the QC laptop by `sync_nc.py` — is only a
**reporting feed** for Power BI from now on, never the source the app reads. No
cron job, systemd timer or other automation pulls it back into the app.

Do not run `dev/import-nc-history.mjs --write` again. It de-duplicates only on
`(source='import', external_ref)`, and a Non-conformance entered by hand in the
app carries `source='manual'` with `external_ref = NULL`. The importer cannot
see those rows, so a re-run inserts a **duplicate** for every Non-conformance
that has been entered by hand since the import.

There is exactly one exception: a single catch-up run for Non-conformances
raised before the switch to hand entry, and only for those nobody has entered
yet — check `external_ref` against the app first and leave anything already
entered by hand untouched.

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
parser handles that. Expect 441 `nc_issue` rows (426 NG, 15 OK, so 426 are
imported) and one `nc_defect_code` row per curated code (48 at the first load; the count comes from the defect CSV).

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
would duplicate, a Non-conformance entered by hand (see "Retired: one-off only"
at the top).
