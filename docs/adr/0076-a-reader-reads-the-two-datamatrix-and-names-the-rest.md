# 0076 — A reader reads the two DataMatrix and names the rest

- **Status:** accepted
- **Date:** 2026-12-11
- **Issue:** #707

## Context

A tem carries four symbols the reader can see: two DataMatrix and two Code 128.

- DataMatrix, the fields: `*PLAS8NN005TU120*095L-32824*1800*PC*09*`.
- DataMatrix, the identity: `*CX-40 X 30 X26*15987259*`.
- Code 128, the printed serial: `S15987259`, the same number as the identity.
- Code 128, decoys: `Q1800` and `7194-3475-3A`.

The owner's report: "rất dễ bị nhầm mã, dẫn đến quét lâu" (the codes are easy to
mix up, so scanning takes long).

The plant's reader is a corded Datalogic QuickScan QD2500, plugged into a USB-C hub
on an Android phone and used as a USB keyboard (ADR-0074). Before this change the
reader scan session dropped a decoy, or a half it already held, without a word. The
operator saw nothing happen and took the reader for dead.

## Decision

1. **The reader's setting reads the two DataMatrix and not the Code 128.**
   - **Multiple Labels per Frame**, `$CSNML01`, ordered by symbology (`$CSNMS`), so
     one trigger pull sends both DataMatrix.
   - **Code 128 disabled**, `$CC8EN00`, so the decoys and the printed serial are
     never read.
2. **Trigger Single (`$CSNRM00`) is the proven baseline.** **Stand Mode**
   (`$CSNRM05`, with `$CSMVS01` / `$CSMVS02` and `$CSMSE00` / `$CSMSE02`) is the
   target, and it is unproven. On 2026-12-11 the reader entered Stand Mode and did
   not read a presented tem. Until it does, the plant runs Trigger Single.
3. **Pick Mode (`$CSNPM01`) is the documented alternative, not the default.**
   It costs two trigger pulls per tem and is mutually exclusive with Multiple
   Labels. It is right for a crowded bench or warped codes, where the read volume
   catches a neighbour.
4. **Nothing is configured from the app** (ADR-0074). The settings are scanned
   from the printed PRG sheet. The operator's steps are in
   `docs/user-guide/11-dau-doc-qd2500.md`.
5. **The reader scan session names a stray code.** A code that is not a half, or a
   half the session already holds, gets one sentence naming what is still needed:
   the phase (carton tem or bag tem) and the half (fields or identity). It has its
   own cue and is rate-limited to one per 2 s. It is never counted and never
   submitted.
6. **The camera session is unchanged.** Every camera frame carries the decoys, so
   a cue there would be noise.

## Consequences

- **The printed serial no longer feeds the identity on this device.**
  `LabelIdentity.read` accepts `S<digits>` as an identity
  (`frontend/lib/platform/label_scan.dart:312` and `:322-325`, and
  `backend/src/modules/production/labels.js:54` and `:98-100`). With Code 128
  disabled the reader never delivers it, so the identity DataMatrix is the identity.
  The camera path is unaffected, and the fallback stays for it. A tem whose small
  identity DataMatrix does not resolve cannot be completed from this reader; the
  operator uses the camera for that tem.
- **The read volume with Multiple Labels is wider than the aiming cross**, so a
  neighbouring tem can be caught. Which of its codes the session takes is decided
  by the server. What each refusal does (all in
  `backend/src/modules/production/outputs.js`, called from
  `output-routes.js`):

  | Neighbour | Outcome | Where |
  | --- | --- | --- |
  | Tem already recorded | `LABEL_ALREADY_SCANNED` (409), asked first | `:298-305`, `:351-352` (carton), `:473-474` (bag) |
  | Bag of another product or batch, carton named | `BAG_MISMATCH` (409) | `:431-437` |
  | Same, no carton named | `NO_OPEN_CARTON_FOR_EMPLOYEE` (409) | `:453-459` |
  | Carton tem at the bag door | `NOT_A_BAG` (409) | `:488-495` |
  | Bag tem at the carton door | `NOT_A_CARTON` (400) | `:341-348` |
  | Carton already full | `CARTON_COMPLETE` (409) | `:424-430`, `:529-535` |
  | Big box, quantity differs | `BIG_BOX_BAG_MISMATCH` (409) | `:480-486` |

  A refused neighbour is stored as nothing. Two cases the server does not refuse:
  - **A same-product, same-batch bag with a serial not yet recorded** is
    recorded into the open carton, a moment early. The server cannot tell it from
    the bag the operator meant; the operator's own later scan of it is then
    refused as `LABEL_ALREADY_SCANNED`.
  - **A carton tem of another product or batch at the carton door** opens a
    carton (`openCarton`, `:327-397`), because that door checks only the quantity
    and that the tem was not scanned. That is the worst realistic case. The carton
    can be cancelled by the operator (`cancelCarton`, `:555-`), which keeps the
    rows as history.
- A session that names a stray code costs one cue every 2 s at most, so a reader
  held over a crowded bench cannot flood the Screen.
- Pick Mode stays available for a bench where the neighbour risk is real, at the
  price of a second trigger pull for every tem.
