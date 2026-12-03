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

**The bag photograph carries the same two symbols.** `IMG_7392.JPG` decodes, in
one frame, `*PLAS8NN005T0245.*095L-32775*100*PC*09*` (mã, lô, 100 pcs) and
`*ABAG-34X45*15986227*` (description and serial), and its printed Code 128
`S15986227` carries that same serial. An earlier reading of this session found no
DataMatrix on it at all and had to assume the layout; that was the decoder, not
the label. The pure-JS ZXing port the `mobile_scanner` widget uses on the web
(`@zxing/library` 0.23.0) reads **neither symbol on either photograph** at 640,
800, 960, 1024, 1120, 1280, 1600, 1920 or 2560 px, with or without a format
hint — the same conclusion ADR-0004 reached on the MTU tems. zxing-cpp builds do
read them, with one caveat that decides the reader's options: at zxing-cpp's
default `LocalAverage` binarizer the bag tem decodes **nothing** at any of those
sizes, and `GlobalHistogram` reads **both** of its symbols. Measured here with
the vendored zxing-wasm 3.1.6 build, `formats: [DataMatrix, Code128]`,
`tryHarder`, `tryRotate`, 1280 px: both tems yield a complete pair in every one
of the four rotations (the carton from its two DataMatrix symbols; the bag from
its fields symbol plus either its identity symbol or the printed `S15986227`).

## Decision

1. **One scan is one tem, and it must produce both halves.** The camera reports
   the codes it recognised in a frame rather than the label it was pointed at, and
   it reports them frame after frame, so the dialog accumulates what it reads and
   hands back when the label reader says both halves are present — not when two
   codes have been seen. The API takes `codes: [...]` — the raw payloads — and
   parses them server-side, so the label layout has exactly one reader, and a
   caller cannot pair a quantity with a serial that were never printed together.
   A scan missing either half is refused `LABEL_INCOMPLETE`.
2. **The web reads a tem with zxing-cpp, not with the JS ZXing port.** The
   dialog drives its own camera on the web (`lib/platform/tem_camera_web.dart`)
   and decodes with the vendored `web/vendor/zxing-wasm/` build at 1280 px and
   the `GlobalHistogram` binarizer, because that is the reader that reads the
   plant's printed tems (Context). `mobile_scanner` stays for the native builds,
   where ML Kit and Apple Vision read DataMatrix, and for the one-code dialog.
3. **The identity may be the identity symbol or the serial printed beside it.**
   The camera asks for DataMatrix *and* Code 128: a live frame does not always
   resolve the small identity symbol, while the same serial is printed large as
   `S15986227` beside it. The dialog keeps only payloads that read as one of the
   tem's two halves, so the label's quantity (`Q1800`) and lot (`7194-3475-3A`)
   codes are dropped rather than paired with anything.
4. **Two tables of their own, not `production_counts`.** A declaration is a box
   a person is holding; a `production_counts` row belongs to a `production_run`
   and carries a period. `production_output_cartons` and
   `production_output_bags` keep the scan, and nothing here writes
   `production_counts`; reconciling the two is the run side's question.
5. **The bag count is fixed when the carton opens.** `expected_bags` is
   `ceil(printed quantity / bag size)`, bag size 100 unless the caller says
   otherwise, and it is stored rather than recomputed: a later change to the
   default must not re-open boxes the floor already counted. A carton of less
   than one bag still expects one.
6. **A bag belongs to the oldest open carton of its mã and lô.** The bag's tem
   carries nothing about its carton, so the server matches the pair; a Screen
   that knows which box it is showing may name it instead, and then the match is
   verified. A bag of another batch, a tem holding more than a bag holds (a
   carton's own tem), and a twenty-first bag in a twenty-bag carton are each
   refused with a sentence that names the reason, as a 409.
7. **A serial is unique across the whole schema.** A tem is a physical object;
   accepting the same serial in a second shift is a second count of the same bag
   with no error anywhere. The unique indexes are global, and the service checks
   first so the floor is told *when and where* the tem was already read instead
   of getting a constraint violation.
8. **Two new permission codes, seeded on every legacy role.** `PRD_OUTPUT_DISPLAY`
   and `PRD_OUTPUT_CHANGE` take positions 89 and 90 of the catalogue and are on
   the six legacy roles from the moment the feature ships. A new feature can take
   nothing away, and the Roles Screen is where the owner narrows it without a
   deploy. Behind the codes the standing is the Section's Grant: a read Grant for
   the read, an edit Grant for the two scans.
9. **The Screen is reached from a Section's shift row.** `Declare output` on the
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
- **The fields symbol is still the one thing that must read.** A scan is
  `LABEL_INCOMPLETE` without it, and no linear code duplicates it (the label's
  other Code 128s are a quantity and a lot fragment). Both photographed tems give
  it at every size and rotation tried, so the risk sits on a tem printed too
  faintly or a lens too close, not on the reader's reach.
- The web camera is the Platform's own code (`lib/platform/tem_camera_web.dart`
  and `web/vendor/zxing-wasm/tem_scan.js`), so `flutter test` cannot execute it —
  what is tested is the rule it feeds (`CameraPairScanDialog` driven from a
  stream, plus the label readers). The camera itself was exercised in a headless
  browser with a fake camera playing `IMG_7391.JPG`, which returned both carton
  symbols through the vendored reader. On the bag photograph re-encoded as camera
  video only the fields symbol came back, which is why the printed serial is an
  accepted identity (Decision 3); the identity symbol itself resolved from the
  original JPEG, not from that lossy re-encode.
- The first scan of a session fetches ~1.2 MB (the reader script and its
  WebAssembly) from the app itself — once, in parallel with opening the camera,
  and only for someone who declares output.

## Amended by ADR-0073

The **capture protocol** is amended; the rule is not. A tem is still both symbols,
posted as `codes: [fields, identity]`, and `LABEL_INCOMPLETE`, the serial's global
uniqueness and the carton rule (Decision 6) stand. What changes is that the camera
no longer needs both symbols in one hold: it reads one, holds it for at most
`TemCapture.holdWindow` (45 s), asks for the other, and hands the tem back as
`[fields, identity]` whichever came first. Both symbols in one frame still finish
in that frame. A torch button and a glare hint were added; the reader (1280 px,
`GlobalHistogram`) is unchanged — see ADR-0073.

## Amended by ADR-0071

Two rules of this ADR are amended; the rest — one scan is one tem, the two tables,
the serial's global uniqueness, the printed bag count, the two permission codes —
stands. **Decision 6**: a bag belongs to the oldest open carton of its mã and lô
*credited to the same Employee*, not to the shift's oldest of that pair; none is
`NO_OPEN_CARTON_FOR_EMPLOYEE`. **Decision 9**: the Screen is no longer reached only
from a Section's shift row; it is also a main-menu Destination, "Sản lượng"
(`/production/outputs`), and the shift row's entry stays. Every carton and bag now
also carries the Employee whose labour it is, beside the Account that scanned it —
see ADR-0071.

## Amended by issue #663: the two doors are disjoint, and a big box holds one bag

Two rules are added and Decision 6's "a carton tem opens a carton, every other tem
fills a bag" is made exact. **The quantity is the door.** A tem belongs to exactly
one route: carton if its printed quantity is more than a bag holds (100 pcs, or the
bag size the request names when that is larger), bag if it is at most a bag. The bag
door already refused a carton tem (`NOT_A_BAG`); the carton door now refuses a bag
tem (`NOT_A_CARTON`, 400) before anything is stored, so the label is not consumed
and the same tem still scans as a bag. The guard lives in the output declaration's
own domain code (`openCarton`), not the route, so every caller gets it; the Screen
checks the same rule before posting, to keep the camera running, but the server is
the authority.

**A carton has a bag type.** `standard` (the default: bags of the bag size, 100) or
`big_box`: one bag holds the whole carton, stored as `bag_size = declared_quantity`
and `expected_bags = 1`, and the bag's tem must print exactly the carton's quantity
(`BIG_BOX_BAG_MISMATCH`, 409). "Big box" and "full box" are one stored value. The
label carries no field that says which, so the operator picks it on the Screen
before a carton is opened and it is never inferred from a tem nor editable after;
`production_output_cartons.bag_type` records it. A carton of 100 pcs or fewer is
refused even as a big box. Totals are not re-derived: a big box is one bag and its
pcs still come from its bag's quantity. Driving the bag type from SAP or a product
master is not decided here.
