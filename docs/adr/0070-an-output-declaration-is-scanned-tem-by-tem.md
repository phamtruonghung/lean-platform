# 0070 — An output declaration is scanned tem by tem, and a carton is complete when its printed bag count is reached

- **Status:** accepted
- **Date:** 2026-12-01

## Context

The owner asked for the floor to declare what it produced in a shift by scanning
labels, in the way `planning.digitalciapp.com` scans stock, and supplied two
photographs of a printed tem. Decoded with the Platform's own DataMatrix reader
(`web/vendor/zxing`), the carton tem carries **two** symbols:

| symbol | payload |
| --- | --- |
| the label's fields | `*PLAS8NN005TU120*095L-32824*1800*PC*09*` |
| the label's identity | `*CX-40 X 30 X26*15987259*` |

The fields payload is the layout `planning` and this Platform already read for
a Non-conformance: mã vật tư, lô, số lượng, đơn vị, kho. The identity payload is
two fields — a short description and the serial the tem was printed with — and
the same serial is also printed as Code 128 (`S15987259`) beside it.

The rules the owner stated: a bag holds 100 pcs by default, a carton's label
prints its total (2 000 pcs → 20 bags), every bag must be scanned before the
carton is done, and one scan must identify **both** symbols — the serial is what
tells one tem from the next, so it is what stops a tem being counted twice.

The bag photograph (`IMG_7392.JPG`) decoded no DataMatrix at any scale, rotation
or resampling this session tried; only its Code 128 (`S15986227`,
`7194-3475-3A`) and its OCR (`Quant. 100 PC`, `Lot 095L-…`) were readable. The
assumption that a bag's tem carries the same two-symbol layout as a carton's,
with a quantity of 100, is therefore **unverified against a photograph** and is
the first thing to check on the floor.

## Decision

1. **One scan is one tem, and it must produce both symbols.** The camera dialog
   accumulates the payloads it reads across frames (the web reader reports what
   it recognised in a frame, not the label it was pointed at) and hands back only
   when it holds two distinct ones. The API takes `codes: [...]` — the raw
   payloads — and parses them server-side, so the label layout has exactly one
   reader, and a caller cannot pair a quantity with a serial that were never
   printed together. A scan missing either half is refused `LABEL_INCOMPLETE`.
2. **Two tables of their own, not `production_counts`.** A declaration is a box
   a person is holding; a `production_counts` row belongs to a `production_run`
   and carries a period. `production_output_cartons` and
   `production_output_bags` keep the scan, and nothing here writes
   `production_counts`; reconciling the two is the run side's question.
3. **The bag count is fixed when the carton opens.** `expected_bags` is
   `ceil(printed quantity / bag size)`, bag size 100 unless the caller says
   otherwise, and it is stored rather than recomputed: a later change to the
   default must not re-open boxes the floor already counted. A carton of less
   than one bag still expects one.
4. **A bag belongs to the oldest open carton of its mã and lô.** The bag's tem
   carries nothing about its carton, so the server matches the pair; a Screen
   that knows which box it is showing may name it instead, and then the match is
   verified. A bag of another batch, a tem holding more than a bag holds (a
   carton's own tem), and a twenty-first bag in a twenty-bag carton are each
   refused with a sentence that names the reason, as a 409.
5. **A serial is unique across the whole schema.** A tem is a physical object;
   accepting the same serial in a second shift is a second count of the same bag
   with no error anywhere. The unique indexes are global, and the service checks
   first so the floor is told *when and where* the tem was already read instead
   of getting a constraint violation.
6. **Two new permission codes, seeded on every legacy role.** `PRD_OUTPUT_DISPLAY`
   and `PRD_OUTPUT_CHANGE` take positions 89 and 90 of the catalogue and are on
   the six legacy roles from the moment the feature ships. A new feature can take
   nothing away, and the Roles Screen is where the owner narrows it without a
   deploy. Behind the codes the standing is the Section's Grant: a read Grant for
   the read, an edit Grant for the two scans.
7. **The Screen is reached from a Section's shift row.** `Declare output` on the
   Section board opens
   `/production/sections/:orgUnitId/outputs/:shiftInstanceId`; the declaration
   carries the production day in `?date=` the way the board and the handover do.
   Two buttons — a carton's tem, a bag's tem — because the two acts are
   different, and a person who scans the wrong one gets the server's refusal
   rather than a guess by the client.

## Consequences

- A carton is the unit the floor counts, and its quantity is what the label
  says, not what a run planned. Nothing yet ties a declaration to the plan's
  `production_run`, so a carton could be declared against a product the plan
  never scheduled at that Section. The floor's control is the tem itself; a
  planned-vs-declared variance is a later read, not this record's.
- A wrong carton cannot be voided yet: a declaration's rows are written once and
  the only correction is a new carton (a bag tem can never be reused, so a
  mis-scanned bag stays in its carton's count). A void is its own decision and
  needs its own actor and reason.
- The identity layout is read by position: two `*`-separated fields whose second
  is a run of digits. A material-and-lot payload (`*PLAS8NN010*0949-62995*`) is
  not read as one because its lot carries hyphens, but a tem that printed a
  numeric lot in that shape would be. If the plant prints one, the payload should
  gain a prefix rather than this parser gaining a guess.
- The bag tem's layout is assumed, not photographed (see Context). The first
  plant label should be decoded against `labels.js` before the Screen is relied on
  for bags; if a bag tem carries only the identity symbol, the carton's count can
  still be checked against the boxes' weights or the run's count, but not from
  scanning alone.
