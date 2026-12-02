# 0072 — An output read reaches down from the Grant, and nothing else widens it

- **Status:** accepted
- **Date:** 2026-12-03
- **Issue:** #657

## Context

ADR-0071 gave a person's own output a scope of "where they work" and left the
supervisor's reads (the Section summary and its CSV) at `canAct(Section, read)`,
and pinned every Account linked to an Employee to that Employee on the read as
well as the write. The owner's request, 2026-12-03:

> "Manager của người đó có quyền đọc được sản lượng của nhóm nhân viên của họ.
> Supervisor level có thể [đọc] được sản lượng của org/area bên dưới họ quản lý."

Half of that worked, by accident:

| Caller's Grant | Reads a Section's per-person summary | Reads one person's own day |
| --- | --- | --- |
| Section or above (every supervisor, every department manager) | today: yes, all rows. After: unchanged | today: **no**, a linked Account is pinned to itself. After: yes, a person whose work Org Unit is inside the Grant |
| Area only (an Area supervisor; 150 operator Grants are shaped like this) | today: **no**, `canAct` asks at the Section and a descendant never satisfies `target.path <@ granted.path`. After: yes, the rows of the people inside the Area | today: no. After: yes, a person inside the Area |

Measured on production (sha-6ccc45f): 11 Accounts pass the Section read gate, and
150 Grants sit at an Area. "A supervisor reads the Area beneath them" was refused
for exactly the people it names.

The case that exposed the gap is the one #656 reports: Account 905088 (Employee
193, job role Production Shift Supervisor, assigned to Section SC from
2026-12-03) opened Sản lượng at 05:33 plant time and was refused
`SECTION_UNRESOLVED`, because the Assignment was compared in UTC. His single Grant
is at the PROD department, not an Area, so reading the Section was never the
problem; what the case showed is a supervisor-titled person whose reach is
decided by Grants and not by title, and that no route let a linked Account read
the people beneath it. #656 fixed the day; #657 is the rest.

## Decision

1. **A read reaches down from the Grant, and nothing else widens it.** ADR-0061's
   containment, asked about a *person* instead of a place: a caller may read a
   person's output when that person's work Org Unit is inside one of the caller's
   granted Org Units, whatever the Grant's `can_write`. **Work Org Unit** is the
   Assignment in force on the plant's day (the Site's time zone, the newest
   wins), else `default_org_unit_id`: one definition, shared by the Section
   resolution (#656), the named-person read and the summary filter.
2. **Not the Account role, the job role or the level.** `PRD_OUTPUT_DISPLAY` is in
   `ROLE_STANDARD`, so every Account already holds it: the permission code is not
   the gate and does not change. A "supervisor" or "manager" title would be a
   second, unaudited source of reach beside the Grants an administrator already
   maintains. Reach comes from Grants only.
3. **The Section summary is filtered, never widened.** `GET /outputs/summary`
   keeps its address (a Section) and its gate. `canAct(Section, read)` gets
   today's answer, with `scope: { restricted: false, orgUnits: [] }`. A caller
   with a Grant *inside* the Section gets the rows of the Employees whose work Org
   Unit is inside their reach (an Employee with no work Org Unit is not shown),
   `unattributed: null` and `scope: { restricted: true, orgUnits }` naming the
   granted Org Units inside the Section. A caller with no Grant inside is still
   `403 OUTSIDE_GRANTED_ORG_UNITS`. The `format=csv` export serialises the same
   rows, so a payroll file never carries a person the caller may not read.
4. **A person may be named.** `GET /outputs/mine?employeeId=` is allowed for a
   linked Account when the named Employee's work Org Unit is inside its reach, and
   refused `403 OUTSIDE_GRANTED_ORG_UNITS` otherwise (also when they have none). A
   linked Account naming nobody, or itself, reads its own day as before.
5. **`unattributed` stays a Section-level number.** It names nobody, so only a
   caller granted at the Section or above sees it.
6. **The picker is not scoped.** `GET /employees` stays unscoped (ADR-0009: an
   Employee is not owned by an Org Unit); the refusal belongs to the output route,
   and a second scope model in the directory is refused.
7. **Writes are unchanged.** A linked Account credits only its own Employee
   (ADR-0071); an `employeeId` in the body is still ignored for it.

## Consequences

- No migration, no new permission code, and `canAct` is unchanged. People gains
  two read-only lookups, `readReachOrgUnitIds` (every Org Unit the caller's Grants
  reach) and `grantedOrgUnitsWithin` (the caller's granted Org Units inside one).
- The summary of a restricted caller still counts a person's day correctly: the
  numbers are the person's own; only the set of people is narrower.
- A person moved between Areas is read by whoever reaches their Area on the day
  asked about *now*, not on the day of the carton: the reach is of the person's
  current work, as the Section resolution is.
- The Screen must offer the person picker to a linked supervisor and say when the
  summary is restricted; that is the frontend's slice of #657.
