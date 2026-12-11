# 0075 — A reader's burst is taken as raw keys, one write per frame

- **Status:** accepted
- **Date:** 2026-12-11
- **Issue:** #705

## Context

ADR-0074 reads a hardware reader through a focused `AppScanField`. On the plant
tablet a ~60-character symbol typed by a reader showed up character by character
and took 1-2 s to commit.

`dev/scan-bench` (section 4, burst) types a 60-character half into the real
`ScannerTemSessionDialog` and measures it. Before any change, in headless Chrome
with software GL, every character went DOM `keydown` -> hidden DOM input -> one
controller write, and nothing was lost: 60/60 byte-exact in 30 of 30 runs. The
text-input path cost 0.3 ms a character. What cost time was the page's frames
(55-65 ms each), which every key waits behind, with 60 controller writes in them.
The last character was seen at 44 ms (reader at 0 ms a key), 163 ms (2 ms) and
595 ms (10 ms, a reader-bound 590); the commit followed at 45, 164 and 633 ms.
The host does not reproduce the tablet's crawl, so the tablet itself is
unmeasured.

## Decision

1. **`AppScanField` has an opt-in `burst` flag, default off.** Only the scanner
   scan session (`ScannerTemSessionDialog`) sets it.
2. **With it on, printable `KeyDown` / `KeyRepeat` events are taken raw.** The
   field's `Focus.onKeyEvent`, an ancestor of `EditableText`, puts the character
   in a buffer and reports the key handled, so the engine prevents the default and
   the character never reaches the hidden DOM input.
3. **The controller is written at most once per frame** (the text at the start of
   the burst plus the buffer), and **committed once, on `Enter`**.
4. **The soft keyboard and `enterText` path is unchanged.** A person typing, or a
   test calling `enterText`, still goes through the text input.

## Consequences

- No IME composition or autocorrect on that field. A reader's field has no use for
  either.
- Keys with `ctrl`, `alt` or `meta` pass through untouched, so shortcuts and paste
  still work.
- The roughly 30 other `AppScanField` uses are unchanged, since the flag is off.
- Measured after, same bench, 10 runs per interval: no character reaches the DOM
  input (0 `input` events in every run), 60/60 byte-exact in 30 of 30 runs,
  controller writes per 60-character half 60 -> 1 / 3 / 10 at 0 / 2 / 10 ms.
  The last character is seen at 44 -> 23 ms (0 ms) and 163 -> 137 ms (2 ms);
  at 10 ms it is 595 -> 600 ms, bounded by the reader's own 590 ms spacing, so no
  gain shows there. The frames are as long as before (about 66 ms), so the render
  floor is untouched; what went is the per-character work on top of it.
- Stand Mode with Multiple Labels per Frame sends two bursts back to back, and the field commits each on its own Enter; `frontend/test/scanner_burst_test.dart` pins it in "Stand Mode: two halves 50 ms apart both reach the session as one pair", "Stand Mode: the second burst typed right after the first Enter, with no frame between, is not lost", "a half read alone is held, and the other half read later completes the pair" and "the identity half first, then the fields half 1 s later, is the same pair".
- The number to read on the tablet is keydown to last-character-seen for one
  60-character half against 59 times the reader's own spacing. A difference of
  hundreds of ms would mean the tablet's frames are the floor, not the reader or
  the field.
