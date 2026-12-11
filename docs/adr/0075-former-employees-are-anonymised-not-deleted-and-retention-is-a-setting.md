---
status: accepted
---

# Former employees are anonymised, not deleted, and retention periods are a setting

Date: 2026-12-06

CONTEXT.md says Departed is a flag, never a deletion: an Employee's id is named
by attendance, training, Safety, Work order and quality records that the plant
must keep for its own ISO and audit purposes. Data protection law (the GDPR
and, for Vietnam, its personal data protection decree) asks the opposite of
personal data that is no longer needed. This ADR reconciles them: the record
stays, the person is removed from it.

## Anonymisation

An administrator (permission code `ADM_ACCOUNTS_CHANGE`) calls
`POST /api/people/employees/:id/anonymise` on a Departed Employee
(`is_active` false). It answers `{ employeeId, reference, anonymisedAt }`;
404 for an unknown Employee, 409 for one still active, 403 when the Employee is
the caller's own linked Account (ADR-0013). A second call answers 200 with the
same body and changes nothing (`employees.anonymised_at` is the marker). One
transaction:

- **Identifiers are updated in place, no business row is deleted.**
  `employee_no` and `first_name` become `ANON-<id>`, `last_name` empty,
  `work_email` NULL. The linked Account keeps its roles and Grants but gets
  email `anon-<id>@anonymised.invalid`, display name `ANON-<id>`, no external
  subject, and is switched off.
- **Credentials and sessions are deleted.** Password, sessions, floor PIN and
  technician identifications are not business records; they exist only to let
  the person in. "Departed is a flag, never a deletion" concerns Employees and
  the records that name them, not these.
- **Signature images are emptied in place** (zero bytes, superseded), because
  training records still point at the Signature row.
- **Personal remarks scoped to the Employee are blanked:** leave request note
  and decision note, attendance note, skill note.
- **The audit trail is scrubbed.** `audit_log` copies whole rows. For the
  Account, Employee, Signatures, floor credentials, leave requests, attendance
  records and skills of the Employee, personal values (names, email, employee
  number, external subject, image, notes, PIN hash) are replaced by
  `[anonymised]` in old and new values, and one explicit audit row records the
  event and who ran it. This is a deliberate, narrow exception to an
  append-only log, justified by the log being a second copy of the personal
  data.

## Not covered

- Free text that may mention the person: Safety incident and observation
  descriptions, action items, Work order descriptions and labour notes,
  shift handover notes, quality and CAPA text, training content.
- Names typed inside other people's free text.
- `audit_log` rows of other tables that reference the Employee by id or hold
  free text about them.
- Database backups and exports taken before anonymisation.
- Injury data, which remains on the incident under ADR-0074 as a pseudonymous
  record.

## Retention

Personal data is kept while the person is employed, and afterwards for the
period the company sets per category in the privacy notice settings (the admin
`retention` list, migration 1805800000000). ISO and audit records are retained
in pseudonymised form. The periods are not set by code: they are for the
company and its counsel to confirm and enter. The operator runs the anonymise
action once a Departed Employee's period has passed; there is no automatic job,
because deciding that the period has passed is a company decision.

A request to correct personal data goes through the existing Employee edit.
