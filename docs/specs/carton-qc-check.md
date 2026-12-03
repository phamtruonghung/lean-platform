# Carton QC check — spec (issue #669, Kanban t_145a31ca)

## Problem

A QC inspector (Quality Inspector) needs one desktop Screen that shows every carton the floor has opened or filled, so an unfinished carton stands out at a glance, and lets the inspector confirm a carton's count by scanning its tem. On some cartons the inspector opens one bag and measures it — overlap (2 samples) and length (8 samples) — and that measurement has to be recorded against that bag and carton.

Owner's request (card t_145a31ca, Vietnamese), decisions agreed "đồng ý hết" on the card's round-1 questions Q1–Q6 and decisions D1–D4.

## Settled decisions

- **D1 — Where.** A new main-menu Destination in the **Quality** group, title VI "Kiểm tra thùng (QC)" / EN "Carton QC check". The data belongs to the **Production** Module (it hangs off `production_output_cartons` / `production_output_bags`); the client Screen may live under `frontend/lib/production/` (or `quality/` reading through Production's entry point) — no Module reaches another's internals (ADR-0006, `tool/check_module_seams.dart`).
- **D2 — Permissions.** Two new codes `PRD_CARTON_QC_DISPLAY` (read the matrix, the carton detail, the measurement list/CSV) and `PRD_CARTON_QC_RECORD` (confirm a carton, record a measurement, cancel either). Seeded by an idempotent forward-only migration on `ROLE_QUALITY_INSPECTOR`, `ROLE_QUALITY_TEAM_LEADER`, `ROLE_MANAGER`, `ROLE_ADMIN` — **not** on `ROLE_STANDARD` and not on the operator role. Appended at the end of `LATE_ADDITIONS` in `backend/src/modules/people/permissions.js`, mirrored in `roles.test.js`'s ordering assertion.
- **D3 — Never deleted.** A QC confirmation or a measurement is cancelled with a required reason (trimmed, 3–200 chars) + account + time, exactly like a cancelled carton (`cancelled_at`, `cancelled_by_account_id`, `cancel_reason`, CHECK tying the timestamp to the status). The row stays and is shown as cancelled; a second cancel is 409 naming who/when.
- **D4 — Refresh.** The matrix re-reads itself every 30 s while the Screen is visible.
- **Q1 — Matrix.** One tile per carton: mã hàng (`product_code`), lô (`batch`), `scanned_bags/expected_bags`. Colour: **red** = not yet full (`status = open`), **green** = full (`complete`), **blue + ✓** = QC confirmed **Đạt** (a live confirmation with result pass); a live **Không đạt** confirmation shows red-ish/amber with ✗ (decided: amber outline + ✗ so it is distinct from "not full"). Cancelled cartons are hidden. A tile with a live measurement shows a ruler icon. Filters: production date (default plant's today), shift, Section. Red cartons from earlier dates stay at the top until they are full or cancelled. Rows grouped by shift; inside a shift ordered by `opened_at`.
- **Q2 — Lookup by one scan.** The inspector scans **one** identity code (the small DataMatrix or the Code128 `S…` serial) — no two-symbol pair. The tem of the carton **or of any bag in it** opens that carton's detail: mã hàng, lô, declared quantity, `scanned/expected` bags, who opened it and when, and every live bag (serial, quantity, who scanned it, when, credited employee). Tapping a tile opens the same detail. A serial that matches nothing → 404 with a clear message; a serial of a cancelled carton/bag says so.
- **Q3 — Confirmation.** From the detail the inspector records **Đạt** or **Không đạt**; Không đạt requires a note. Stored: carton, result, note, account, time. **Đạt is refused (400/409) while the carton is not `complete`**; Không đạt is allowed on any non-cancelled carton. **At most one live confirmation per carton** (partial unique index `WHERE cancelled_at IS NULL`); to change it, cancel then record again. No automatic Non-conformance in this version.
- **Q4 — Who picks the sample.** The inspector chooses the carton, opens one bag, and **scans that bag's tem** — the measurement attaches to that bag and its carton. No system random draw, no frequency rule in this version.
- **Q5 — Measurement sheet.** Exactly 2 overlap values + 8 length values, unit **mm**, numeric with up to 1 decimal, all 10 required (> 0). The server stores them and returns min/max/average for each group; the inspector picks a conclusion Đạt/Không đạt + optional note (note required for Không đạt). No per-product standard/tolerance in this version (products carry none) — no automatic grading. Multiple measurements per bag/carton are allowed (no uniqueness).
- **Q6 — Review.** The carton detail has a "Phiếu đo" section listing its measurements. A separate list of measurements filterable by date range / mã hàng / lô, with CSV export (`format=csv`). No Power BI view in this version.

## Scope of reach

Reads and writes are gated by the codes above plus the caller's Site; a Quality Inspector usually has no Section Grant, so do **not** require `canAct` at a Section for these routes — Section is a filter, not a gate. (If the existing code's Site/tenant scoping requires something, follow it and say so in the PR.)

## Schema (decided here so every slice uses the same names)

- `production_carton_qc_checks`: `id`, `carton_id` → `production_output_cartons`, `result` CHECK in (`pass`,`fail`), `note` text (required when `fail`, CHECK), `checked_at` timestamptz default now(), `checked_by_account_id` → `app_users`, `status` (`live`,`cancelled`), `cancelled_at`, `cancelled_by_account_id`, `cancel_reason` (CHECK ties `cancelled_at` to `status`), partial unique index on `carton_id WHERE cancelled_at IS NULL`.
- `production_bag_measurements`: `id`, `bag_id` → `production_output_bags`, `carton_id` → `production_output_cartons`, `overlap_mm numeric(6,1)[]` CHECK `array_length = 2`, `length_mm numeric(7,1)[]` CHECK `array_length = 8`, `result` (`pass`,`fail`), `note` (required when `fail`), `measured_at`, `measured_by_account_id`, same cancellation columns/CHECK. Index on `(carton_id)` and `(measured_at)`.
- Codes `PRD_CARTON_QC_DISPLAY` / `PRD_CARTON_QC_RECORD` per D2.

## Routes (decided here; Production's router is mounted at `/api/production`, so these are `/api/production/carton-qc/...`)

- `GET  /api/production/carton-qc/cartons?date=&shiftId=&sectionId=` — matrix (DISPLAY)
- `GET  /api/production/carton-qc/lookup?serial=` — carton detail for a carton **or** bag serial; response carries `scannedBag` when the serial was a bag (DISPLAY)
- `GET  /api/production/carton-qc/cartons/:cartonId` — carton detail incl. bags, live/cancelled checks, measurements (DISPLAY)
- `POST /api/production/carton-qc/cartons/:cartonId/checks` `{result, note}` — confirm (RECORD)
- `POST /api/production/carton-qc/checks/:checkId/cancel` `{reason}` (RECORD)
- `POST /api/production/carton-qc/measurements` `{serial, overlapMm:[2], lengthMm:[8], result, note}` — serial must be a live **bag** tem (RECORD)
- `POST /api/production/carton-qc/measurements/:id/cancel` `{reason}` (RECORD)
- `GET  /api/production/carton-qc/measurements?from=&to=&productCode=&batch=&format=csv` (DISPLAY)

## Slices (one PR each, TDD; tickets #670 S1, #671 S2, #672 S3, #673 S4, #674 S5)

1. **S1 schema** — one migration: both tables + the two codes + `permissions.js` / `roles.test.js`. Schema-only PR, owner approves the migration before merge.
2. **S2 backend: matrix, lookup, confirmation** — new `carton-qc.js` + `carton-qc-routes.js` in Production, mounted in the Module's index; HTTP integration tests. After S1.
3. **S3 backend: measurements** — measurement functions/routes in new files (`bag-measurements.js` + routes), list + CSV; tests. After S2 (shares the mount).
4. **S4 client: the matrix Screen** — Destination, matrix, 30 s refresh, scan-to-detail, confirm/cancel dialogs, widget tests, design-gate. After S2.
5. **S5 client: measurement sheet** — scan bag → dialog with 2+8 inputs and live min/max/avg, "Phiếu đo" section in the detail, measurement list with CSV, widget tests, design-gate. After S3 and S4.

## Out of scope

Automatic Non-conformance, per-product tolerance/grading, random draw / sampling frequency, Power BI views.
