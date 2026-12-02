# 0071 — Output is credited to an Employee, and a bag fills its own person's carton

- **Status:** accepted
- **Date:** 2026-12-02
- **Issue:** #644

## Context

ADR-0070 put the output declaration in the app, but recorded it against the
**shift**, with the **Account** that scanned it (`opened_by_account_id`,
`scanned_by_account_id`), and reached it only from a shift row on a Section board.
The owner's request was the other way round: record output **for each person**, as
recognition of their labour, not as a shift handover record, and put it on the main
menu where an operator finds it without knowing what a shift instance is.

"Who typed it" and "whose output it is" are two facts. An Account is a login; the
person at the machine is an Employee, and 25 of 193 active Employees have no
Account at all, while an Account may be used by someone standing next to a
colleague. Folding them into one column would have answered neither question.

## Decision

1. **Output is credited to an Employee.** `production_output_cartons` and
   `production_output_bags` both carry `employee_id` (`employees.id`). The scanning
   Account stays as the audit, unchanged. A write without an Employee is refused
   `EMPLOYEE_REQUIRED` (400): an anonymous output record defeats the purpose of
   recording it per person.
2. **Where the credit comes from.** The signed-in Account's `app_users.employee_id`
   when it has one. An Account without one must name the Employee in the request
   (`employeeId`) — the Screen has the person pick themselves from the Section's
   Employees — and the server checks the Employee exists and is active
   (`EMPLOYEE_INVALID` otherwise). **When the Account has a link, it wins and a
   differing `employeeId` is ignored, not refused**: the credit can only ever be
   the person at the screen, and a client that sends both loses nothing. Crediting
   a *colleague* is therefore not possible from a linked Account; an Account with
   no link is the only door to naming someone, and the audit column says which
   Account did.
3. **A bag fills its own person's carton.** ADR-0070 matched a bag to the oldest
   open carton of the shift with the same mã and lô. It is now the oldest open
   carton of the same mã and lô **credited to the same Employee**; when that
   person has none the scan is refused `NO_OPEN_CARTON_FOR_EMPLOYEE` (409, as
   `NO_OPEN_CARTON` was) rather than filling a colleague's box and handing them
   the credit. A named `cartonId` is verified — same shift, same mã and lô, open,
   and the same Employee (`CARTON_OF_ANOTHER_EMPLOYEE`, 409). The bag row's
   `employee_id` is the scanner's, so a bag and its carton always agree.
4. **Existing rows are backfilled, not orphaned.** The migration sets `employee_id`
   from the stored Account's `app_users.employee_id` where there is one (carton:
   its opener; bag: its scanner). The rest keep NULL. NULL is only ever "stored
   before this ADR and not resolvable": the per-person summary leaves those rows
   out of its Employee rows and reports them as `unattributed`.
5. **The Screen resolves the shift, the day and the Section; the API keeps the
   shift instance.** `GET /api/production/outputs/mine` answers for the caller's
   own Employee on a Site-local day (`plant_date`, the Site's time zone, not UTC),
   in the Employee's own Section (the Assignment in force, else the default Org
   Unit, up to the nearest Section; `orgUnitId` overrides) and returns the shift
   running now at that Section — whatever its production date, so a night shift that
   started yesterday still resolves. With no `date` the day is the running
   shift's, else the Site's today. The day's shift list comes back in the same
   response for the picker shown when none is running. Writes still address
   `/sections/:orgUnitId/shift-instances/:id/outputs`, unchanged.
6. **A supervisor summary.** `GET /api/production/outputs/summary` is one row per
   Employee (cartons, bags, pcs) for a Section's day or one shift, with
   `format=csv` for payroll. It rides the same codes as the rest: `PRD_OUTPUT_DISPLAY`
   opens it and the Section's read Grant gates it (ADR-0061). There is **no new
   permission code**; the owner narrows the supervisor tab on the Roles Screen if
   the floor should not see each other's numbers.
7. **A person's own output is scoped to where they work (#646).** The first
   release asked `canAct(Section, read|write)` of every route, and on production
   that refused the floor: all 150 operator Grants are an **Area** inside the
   Section with `can_write = false`, and only the 15 Section Grants (supervisors,
   `can_write = true`) sit at the Section. `canAct` asks whether the place being
   acted at is inside a granted place, so a Grant at the Area never reaches the
   Section above it; 11 accounts passed the Section-2 read gate and 9 the write
   gate. A person's own output (`GET /outputs/mine` and the two writes) is now
   gated by `people.canActWithinOrgUnit`: a Grant at the Section, above it, or at
   any Org Unit inside it, whatever its `can_write`. This wider scope applies
   only to an Account linked to an Employee, whose credit is then always that
   Employee; an unlinked Account may name any Employee, so it keeps
   `canAct` read for `mine` and `canAct` write for the writes. The writes keep
   `PRD_OUTPUT_CHANGE` as their gate. The summary (and its CSV) and the shift's list, which
   shows colleagues' cartons, stay `canAct(Section, read)`: they are the
   Section's record, not a person's own. Flipping `can_write` on the 150 Grants
   was rejected: it is the Platform-wide write authority, so every Module's
   `canAct(..., write)` at those Areas would open with it. No new permission
   code, no migration.

## Consequences

- `pcs` is `SUM(bags.quantity)` of that Employee's own bags: a carton's printed
  quantity is what it *expects*, a bag is what was *counted*.
- A carton opened by one person is finished only by that person. If they leave a
  box half full at the end of a shift, a colleague cannot top it up; a void or a
  hand-over of a carton is a decision of its own, not made here.
- The CSV carries Employee rows only. The unattributed counts are in the JSON and
  stay out of the payroll file on purpose.
- The existing board entry (`/production/sections/:orgUnitId/outputs/:shiftInstanceId`)
  keeps working; it is now the second path, not the only one.
- A linked operator reaches their own output with a read-only Area Grant, but not the
  summary or the shift list: those still need a Grant at the Section or above.
  `canAct` is unchanged; `canActWithinOrgUnit` is for a linked Account's own output
  (an unlinked one stays under `canAct`) and is not a weaker `canAct` to reach for when it refuses.
- Out of scope, as in ADR-0070: voiding or correcting a carton, tying a declaration
  to a `production_run`, and what a piece is worth (payroll's question).
