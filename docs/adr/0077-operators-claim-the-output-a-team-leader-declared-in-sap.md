# 0077 — Operators claim the Cutting output a Team Leader declared in SAP

- **Status:** accepted
- **Date:** 2026-12-22
- **Issue:** #715

## Context

On the Cutting machines (work centres `MTU*`) three Team Leaders declare output in SAP
under their own Employee numbers, so SAP says nothing about who ran the machine.
Scanning (ADR-0070, ADR-0071) will credit output to the person who produced it, but
until it replaces SAP declarations the owner wants a pilot: those SAP rows form a
pool, and each operator signs in the day after and claims the rows they actually ran.

## Decision

1. **The `mtu` pool gains a second consumer, and SAP is read in place.** ADR-0055 put
   the KPI catalogue in db `mtu` and reached it through `platform/mtu-db.js`, as the
   role `lean_app`. The SAP declarations (`sap.zppfacman`, with `sap.zppfacman_file`
   for `loaded_at`) live in the same database, so the same pool reads them. ADR-0055's
   reasons hold unchanged: no copy (a second list the Windows loader never updates),
   no `postgres_fdw` (a remote table stalling queries in the Platform's own database,
   and a migration owning an object whose other half it cannot see). Nothing is ever
   written to `sap.*`; the Windows job deletes and re-inserts a file's rows whenever
   it is reloaded. The ops prerequisite is `GRANT SELECT ON sap.zppfacman,
   sap.zppfacman_file TO lean_app`, run once as `etl_sap`.
2. **Claims live in the Platform's own database.** A SAP row is keyed by
   `confirmation` + `counter` (never null, unique over the pilot rows), never by
   `file_name` + `row_no`, which change on a reload. The Platform stores the pool
   configuration, the claims and an append-only claim log, by forward-only
   migrations (ADR-0007). A claim snapshots the row's mã, lô, quantity, time and
   Shift, so a person's total reads without `mtu`.
3. **The pool is configuration, not code.** An entry names a Section (the Cutting
   Org Unit its rows are filed against), the Team Leaders' `employee_no` values
   (`employees.employee_no` is SAP `employee_id`), a work-centre prefix (`MTU`), and
   `valid_from` / `valid_to`. Setting `valid_to` is the cut-over to scanning: rows
   declared after it never enter the pool.
4. **Time.** `date_cet` and `time_cet` are CET (Europe/Berlin, daylight-saving
   aware); they are converted to an instant and filed against the Section's own
   `shift_instances` (the one whose `starts_at <= instant < ends_at`), so a row
   has the same Shift and Production day the scan screen uses. A row that falls in
   no Shift instance of the Section cannot be filed and is reported apart
   (`unfiled`), never guessed into one.
5. **Claiming happens the day after, in a window.** SAP for day D arrives at about
   08:00 on D+1; Friday to Sunday arrive on Monday; a load can be two days late. A
   row is claimable for **3 Production days counted from the Production day its file
   was loaded** (`zppfacman_file.loaded_at`, converted to the Section's Site time),
   that day included, not from D. After the window the row is *expired*: it is
   refused `CLAIM_WINDOW_CLOSED` to an operator and appears on the Team Leader's
   view for assignment. If nobody assigns it, nothing changes: it stays with the
   Team Leader.
6. **The credit goes to the signed-in Account's own Employee, and nobody else's.**
   Whether the Account signed in normally or with the floor PIN (ADR-0016,
   ADR-0047), `app_users.employee_id` is the credit. An Account with no Employee
   link cannot claim (`EMPLOYEE_REQUIRED`); this differs on purpose from the scan
   screen (ADR-0071), where an unlinked Account may name an Employee.
7. **A row has at most one live claim**, enforced by a partial unique index on
   `(confirmation, counter) WHERE state = 'live'`. A claim takes effect at once. The
   Section's Team Leader (an edit Grant on the Section's Org Unit, asked with
   `canAct`) may remove a claim or reassign it to another Employee; both are logged
   with who, what, when, from and to. A removed claim keeps its row
   (`state = 'removed'`) so the row can be claimed again.
8. **SAP dropping a row voids the claim; nothing deletes it.** A live claim whose
   `confirmation` + `counter` no longer exists in `sap.zppfacman` reads as *void*
   to its claimant and to the Team Leader. Void is computed on read, never stored,
   and no job removes the claim.
9. **Availability.** `MTU_DATABASE_URL` unset answers the claim routes 503
   (`sap_pool_unavailable`) after authentication, as `/api/kpi` does; everything else
   keeps working. A person's own claimed total is read from the claims table and so
   needs no `mtu` at all.
10. **Display.** A person's claimed total is a separate line ("Từ SAP (đã nhận)"),
    kept apart from scanned output so nothing is counted twice. The incentive and
    `perf` sources are not changed during the pilot.

## Consequences

- The source of SAP rows sits behind one small seam (`sap-source.js`) so tests stand
  up a fixture `sap` schema in the test database, the way `kpi.test.js` stands up
  `kpi` (the fixture is a mirror of the loader's schema, in `test/fixtures/`).
- Two permission codes are appended to `permissions.js` `LATE_ADDITIONS`:
  `PRD_OUTPUT_CLAIM` (claim and read the pool) and `PRD_OUTPUT_CLAIM_MANAGE` (remove,
  reassign, read the expired rows), seeded as migration 1805200000000 seeded the
  output declaration's.
- Out of scope: cross-checking against PLC run/stop data, partial-quantity claims,
  and any write to SAP or `mtu`.
