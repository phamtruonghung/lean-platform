# Importing the historic non-conformance log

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
imported) and 48 `nc_defect_code` rows.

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
and 0 codes.
