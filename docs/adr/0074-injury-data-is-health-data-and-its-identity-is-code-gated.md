---
status: accepted
---

# Injury data is health data, and reading who was hurt is gated by a permission code

Date: 2026-12-06

Who a Safety incident's injury happened to, what the injury was, and where on
the body it was, is information about a person's health. ADR-0037 restricted
those three structured fields by the Grant alone. ADR-0061 then made a
permission a code and a role an editable group of codes, so an administrator
can now take a code off a role in the Roles Screen — and an Account left
without `SAF_CLASSIFY` ("record or read an injured person's diagnosis") still
read the diagnosis through its Grant. A test written for this ADR showed it:
the register and the detail both answered with `employeeId`, the injury type
and the body part for an Account whose roles no longer held the code.

## The decision

The identified Employee, Injury type and Body part of a Safety incident are
readable only by:

- an Account that holds the permission code `SAF_CLASSIFY` **and** a Grant
  carrying Safety authority that reaches the incident's Org Unit
  (`people.safetyAuthorityOrgUnitIds` answers empty for an Account without the
  code), or
- the Account whose own `app_users.employee_id` names the injured Employee,
  whatever its roles and Grants — a person may always read their own record.

Everyone else gets the fields absent from the response, not nulled, as ADR-0037
already says, and the `classification` rows are dropped from the incident's
events. The incident itself — severity, kind, description, days lost — stays
readable by anyone who can see the Site. This applies to every response that
carries an incident, writes included: the register, the detail, recording, and
the classify, severity, days, close and status answers all pass through the
same two functions in `safety-incident-routes.js`. The floor door always
strips, and the safety KPI queries never select the three columns.

An administrator holds every code, so the check changes nothing for an
administrator; ADR-0037's rule that an administrator without a Safety Grant
reads nothing still stands.

## Legal basis

Injury data is health data and so sensitive personal data. That it is
processed at all, and on what legal basis, is for the company to confirm with
counsel; this ADR makes no claim about it. The laws in view are Law
91/2025/QH15 and Decree 356/2025. The access rule above is the technical
control; it is listed in `docs/legal/personal-data-checklist.md`, which
references this ADR.

## Residual risk

The restriction covers the three structured fields and nothing else, as
ADR-0037 states. `description`, `immediate_action` and any Concern raised from
an incident are free text, readable by anyone who can see the Site, and a
recorder who writes the injured person's name or diagnosis into them defeats
the gate. That is a risk the Platform accepts and guards only with guidance to
those who write the text, not with a mechanism.

## Consequences

Removing `SAF_CLASSIFY` from a role now removes the read as well as the
classify write. A role meant to see injured people's identity must carry the
code and its holder a Safety Grant; either alone is not enough.
`backend/test/integration/safety-injury-access.test.js` measures this over
HTTP.
