---
status: accepted
---

# 0069 — A Quality role holds what the quality job asks for

Date: 2026-11-29

Issue #628: the owner asked for two Roles about the Kiểm tra function. A
Quality Inspector creates and assigns an Assessment ("ra bài"), marks it
("chấm bài") and reads the results ("xem kết quả"). A Quality Team Leader does
the same and also writes Questions ("tạo câu hỏi"). The one Quality Inspector
on the plant held `app_users.role = 'engineer'` and so carried ROLE_ENGINEER's
68 codes to do work that needs three. Two things stood in the way: no Role
existed for the job, and one code, `PPL_ASSESSMENT_CHANGE`, bundled "ra bài"
with the Question bank writes.

## The decision

**The Question bank gets its own code, `PPL_ASSESSMENT_QUESTION_CHANGE`.** The
four bank writes and the reveal of the answer key ask it.
`PPL_ASSESSMENT_CHANGE` keeps the Assessment lifecycle: create, assign, retake,
end a sitting, close. The four Roles that held CHANGE are given the new code in
the same migration, so no Account gains or loses a door.

**The two Roles are explicit.** `ROLE_QUALITY_INSPECTOR` and
`ROLE_QUALITY_TEAM_LEADER` carry `legacy_role = NULL` and are given to one
Account at a time through `app_user_roles`, from the Roles Screen. Each carries
only its own codes; the default group already brings reading and sitting.

## Why not a rank test in code

The alternative was to leave one code and have the bank routes also check that
the caller is, say, a Team Leader or above. Rejected: ADR-0061 says the code
says what and the Grant says where, and `1804400000000` already states that
"Team Leader and above" is a Role holding a code, never a rank test in code. A
rank test would be invisible on the Roles Screen, so an administrator could not
see or change who writes the bank, and the Inspector's Role would read as
holding a power it is secretly refused. A separate code is visible, assignable
and testable at the same door as every other.

## Why not a sixth `app_users.role`

The alternative was a `quality` value on the account role, earning the Role
automatically. Rejected: `app_roles_legacy_role_check` caps that column to the
five account roles on purpose, and its own comment says a new account role is
the moment to ask whether it needs a new Role too. A Quality Inspector is a
job one person does, not a rank every Account is sorted into, and a sixth value
would be a change to every place that switches on `app_users.role`. An explicit
assignment needs no schema change beyond the new rows and is the use
`app_user_roles` was built for.

## Consequences

- A person who only inspects holds 46 effective codes rather than 68; a Team
  Leader holds 47.
- An administrator must assign these Roles by hand. Nobody receives one
  automatically.
- Any Role an administrator built that holds `PPL_ASSESSMENT_CHANGE` for
  Question-bank authorship must be given the new code too; the migration
  covers only the seeded Roles.
- The permission catalogue is 89 codes, the new one at position 88.
