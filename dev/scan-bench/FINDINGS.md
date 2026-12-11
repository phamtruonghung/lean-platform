Written by hand from the tables above. Row labels are the tables' own. Every number is from this
machine's headless Chrome and its fake camera, not a tablet.

**What changed.** `tem_scan.js` now asks for `facingMode` ideal `environment` plus width ideal 1920 and
height ideal 1080 (ideal only, so a camera that cannot still opens), and its header states what is
true: the canvas is `min(1280, videoWidth)`. `MAX_WIDTH` and `OPTIONS` are untouched. `check.mjs` pins
the behaviour.

**What the after numbers show.**
- Camera (section 2): the pre-fix request ("before: facingMode only") gets 640x480 although the device
  reports up to 3840x2160; the shipped request ("tem_scan.js as shipped (parsed from its source)") gets
  1920x1080. So the canvas is 1280 instead of 640 (summary table, row "canvas width").
- Hit rate (section 1, `base`, owner carton and owner bag, widths 640 and 1280): at 640 fields 100 %,
  identity 0 %, both 0 % on both photos; at 1280 all three 100 % on both photos (the bag's identity
  comes only from the printed `S<serial>`: "identity DM / S-serial seen" 0 / 30). The summary table's last
  two rows are those cells.
- End to end (section 3): row "s: tem_scan.js as shipped ... (1920x1080)" completes in 0.35 s p50 / 0.36 s
  p95 with 1 attempt; row "f: pre-fix facingMode-only request ... (640x480)" takes 0.79 s with 3 attempts.
  On the synthetic tem the gain is about 0.45 s, not a failure turned into a success, because the
  synthetic tem reads at 640 (section 1, fixture base 640: both 100 %). The owner photos are where 640
  fails (above).
- Cost: `readBarcodes` mean is 57.1 ms in row "s" against 19.7 ms in row "f". That mean is one cold
  first call per run (row "s" `reads p50` 1); steady-state at 1280 is 19.3 ms for the fixture and 53.5 ms for
  the bag (section 1, 1280, `base`, read p50). Drawing a 1920x1080 frame into the 1280 canvas costs
  about 7 ms here (section 1, fixture base, 1280, draw p50 7.0; a still image, not a video frame, so a
  proxy). `skipped p50` is 0 in every row.

**Is "drawn at 1024 px" or `MAX_WIDTH = 1280` what happens?** `MAX_WIDTH`: "canvas w" is 1280 in
rows s and b2 and 640 in row f; 1024 never happens. At 1024 the owner bag reads fields only (section 1,
owner bag, 1024, `base`: identity 0 %), which is why the header no longer claims it.

**Flags** (unchanged by this slice; section 1). `tryHarder:false` loses the fields half on every fixture
frame and on the bag at every width, so it cannot go. `binarizer:LocalAverage` reads none of the bag's
fields at any width. `tryRotate:false` and `maxNumberOfSymbols:3` keep every hit count of `base` in all
20 image x width cells and cut `readBarcodes` time (fixture base 1920: 33 to 21 and 16 ms; owner bag
1280: 54 to 26 and 22 ms); they are the candidates if decode cost ever matters, and are not changed
here.

**Not measured.**
- The real plant tablet camera: whether it honours ideal 1920x1080, what it really delivers, and its
  framing, focus and exposure. The fake device is Chrome's own.
- Real tablet CPU decode cost at 1280. Here `readBarcodes` at 1280 is about 19 ms (fixture base 19.3,
  owner carton 18.9) to 54 ms (owner bag 53.5). A tablet stays under the 250 ms attempt interval only if it is
  less than roughly 5x slower than this Xeon (for the bag; about 13x for the fixture or carton). If
  it is slower, `_busy` prevents overlap, so the effect is fewer attempts per second, not a pile-up.
- Hand shake, motion blur and glare, which the steady fake frames do not have.
- The headline slowness the owner reported was not reproduced in absolute terms (every run completes within
  0.8 s); the measured effect of the fix is the 640-wide failure on the owner photographs, which
  cannot be resolved without the actual device.

## Burst: a 60-character reader burst into the real scan field (section 4)

Measured with the real `ScannerTemSessionDialog` built from `lib/` (bench-only entry, fake submit), 10 runs per
interval, before any fix. Every number is headless Chrome 159 on this Xeon with software GL, not the tablet.

- **The text-input path is not the floor.** DOM `keydown` to DOM `input` is 0.2 ms p50 (0.3-0.4 p95), DOM `input` to
  the controller changing is 0.1 ms (0.2-0.3 p95). In 30 timed bursts (0, 2 and 10 ms schedules) there was no lost,
  duplicated or reordered character, 60/60 byte-exact every time, in the controller and in the DOM input. At a 0 ms
  schedule all 60 characters are in the controller 44 ms after the first key (p95 51), i.e. 0.7 ms a character, many
  characters per frame; it is not "one character per frame".
- **What costs time is the frame.** The page's long frames are 56-79 ms each (p50 66 ms at 10 ms, 69 ms at 2 ms; 101 ms
  in the single frame of the 0 ms burst). At a 10 ms schedule there are about 10 of them in the 600 ms burst, one
  per ~6 keys, and the keys are delivered to the page in the same batches (consecutive `keydown` spacing p50 1.0 ms,
  p95 60.8 ms, mean 10.6): the page is busy rendering a frame and the keys queue behind it. Their rendering step
  starts 2-13 ms into the frame, so about 55 ms of each is the render step (build, paint, raster of the dialog under
  software GL), not input handling. At the 0 ms schedule the 60 keys are handled first (about 45 ms), then one frame.
  Not separable from these numbers: how much of the frame is Dart build and layout and how much is raster, and
  whether a tablet GPU makes the frame cheaper than this software one.
- **Where the burst ends.** Last character seen at 44 ms (0 ms), 163 ms (2 ms, mean key spacing 2.8 ms) and
  595 ms (10 ms, mean 10.6 ms): the controller keeps up with the keys the page receives, within one frame.
  Commit (the field's `clear()`) follows the last character by 1 ms, except 38 ms at 10 ms (a frame in between).
  The fake submit is called 8 ms (0 ms), 65 ms (2 ms) and 124 ms (10 ms) after the short half's first key.
- **Named floor, one sentence.** On this host the floor is the per-frame render cost of the page (about 55-65 ms
  a frame, software GL) that every key waits behind and that the app runs once per batch of keys, not Flutter web's
  keydown-to-controller path, which costs about 0.3 ms a character and loses nothing.
- **This host does not reproduce the tablet's 1-2 s crawl.** The slowest case here, a 10 ms-per-character reader, is
  done in 0.6 s, and that is the reader's own cadence: the last character is seen at 595 ms against 59 x 10 = 590 ms
  scheduled (+5 ms), and at 2 ms at 163 ms against 118 ms (+45 ms, about one frame). A reader that types a character
  every 20-30 ms takes 1.2-1.8 s on its own, which is the owner's 1-2 s. The number to read on the tablet is
  **keydown to last-character-seen** for one 60-character half, compared with 59 x the reader's own spacing: a
  difference of hundreds of ms would mean the tablet's frames, not the reader, are the floor. The harness cannot be
  run on the tablet.
- **Segment 4 (POST answer time, submit to server answer): not measured here and not documented anywhere.** `grep -rniE
  "segment"` over `docs/` and `dev/` finds nothing, and no document in them gives a submit-to-answer time. The fake submit
  answers at once (`submitDelayMs` 0), so every "submit" above is the moment the app hands the pair on, not an answer.

## Burst after: the reader's keys taken raw, one controller write per frame (ADR-0075)

Same bench, rebuilt from the commit that sets `AppScanField(burst: true)` on the scanner scan session (release
build, headless Chrome 159, software GL, the repo's containers up and idle). **After is 30 runs per interval, built
from `894b6fc`** (`results.sections.burst.after`, field `sha`). **Before stays the earlier 10-run set** (`.before`,
no `sha`): it was not re-run, because the README gives no recipe for building the base `bdf85d7` lib, so before
stays at n=10 and the two sides are not the same size.

**What is reproducible, and what is not.** The reproducible result is the mechanism: controller writes per
60-character burst fall from 60 to 1-2 / 3 / 10 at 0 / 2 / 10 ms, and DOM `input` events in the burst fall from 60 to
0. The 0 ms commit time on this host is bimodal on frame alignment: about 14-21 ms when no frame lands inside the
burst (one controller write), about 68-76 ms when one does (two writes). So the 0 ms p50 (20.8 ms) sits at the edge
of the split and is not a stable figure, whereas before was a stable 40-53 ms (p50 45 ms, n=10). Read the 0 ms
row as min / p50 / max, not as one number.

- **What changed.** Printable `KeyDown` / `KeyRepeat` events are taken into a buffer by the field's `Focus.onKeyEvent`
  and reported handled, so the engine prevents the default and the character never reaches the hidden DOM input.
  The controller is written at most once per frame (base text plus buffer) and committed once on Enter.
- **Chars no longer enter the hidden input.** DOM `input` events between the first key and the commit: 0 in all 90
  runs (30 per interval; "DOM input exact" is 0/30 for that reason, it is not a loss). Before, every one of the 60
  characters went DOM `keydown` -> DOM `input` -> controller. Still 60/60 byte-exact in the controller in 30 of 30
  runs at each interval, 0 lost, 0 duplicated, 0 reordered.
- **Controller writes per burst fall from 60 to the number of frames.** Per 60-character half: 60 -> 1 or 2 (0 ms:
  1 in 16 runs, 2 in 14), 60 -> 3 (2 ms, all 30 runs), 60 -> 10 (10 ms, all 30 runs). (Before is the 71 `textEvents`
  of a run minus the 9 writes of the short half and the 2 clears; it has no `writes` field.) This is the work removed:
  each write is a controller notification, an `EditableText` update and a rebuild request.
- **0 ms split, 30 runs.** 16 runs with 1 write: commit 14.3-20.8 ms. 14 runs with 2 writes: commit 67.8-75.8 ms.
  Overall commit min 14.3 / p50 20.8 / max 75.8 ms. The second write is the burst straddling a frame, which then
  pays that frame's render cost (about 65 ms here) before the commit.
- **Not changed: the frame.** Long frames before the commit: 1.0 -> 1.5 per run (101 -> 68 ms p50) at 0 ms, 3.0 ->
  3.0 (69 -> 63 ms) at 2 ms, 10.5 -> 10.7 (66 -> 66 ms) at 10 ms. On this host a frame costs about the same with one
  write in it as with six, so the render floor named above is still there. The gain is that the app does not add its
  own work per character on top of it.
- **Timing, ms from the first keydown, before (n=10) -> after (n=30). p50, with min-max for commit.**

  | interval | last char seen p50 | commit p50 (min-max) | scheduled span (59 x interval) |
  |---|---|---|---|
  | 0 ms | 44 -> 21 (p95 51 -> 75) | 45 (40-53) -> 21 (14-76) | 0 |
  | 2 ms | 163 -> 134 | 164 (157-174) -> 134 (128-146) | 118 |
  | 10 ms | 595 -> 599 | 633 (600-673) -> 654 (600-677) | 590 |

  At 2 ms the burst ends about 30 ms sooner (commit 164 -> 134), and the page also receives the keys sooner (mean gap
  2.8 -> 2.2 ms against 2.0 scheduled), because it is no longer busy with a write per character. At 0 ms the
  burst ends sooner in the median (45 -> 21 ms) but see the bimodal split above: the range, not the p50, is the
  result. At 10 ms the burst is bounded by the reader's own spacing (590 ms): the last character is seen at 599 ms
  p50 (597-641) after against 595 (590-619) before, no gain and no meaningful change. The commit at 10 ms still
  trails the last character, and by more than before: 654 against 599 (a 55 ms p50 gap, up to 80 ms) after, 633
  against 595 (31 ms p50, up to 80) before. The commit at 10 ms is therefore not faster; it was not made to follow the
  last character within a frame, and this run does not explain why.
- **Two bursts back to back.** Stand Mode with Multiple Labels per Frame sends the tem's two halves as two bursts, and the field commits each on its own Enter (pinned in `frontend/test/scanner_burst_test.dart`: 50 ms apart, zero gap, and one half held until the other arrives).
- **The one number to read on the tablet:** keydown to last-character-seen for one 60-character half, against
  59 x the reader's own spacing. Before the fix the tablet showed 1-2 s; if the difference to the reader's spacing
  is now under about one frame, the app is not the floor. The tablet itself is not measured here.
