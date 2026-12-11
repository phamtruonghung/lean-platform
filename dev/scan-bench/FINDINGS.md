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
  done in 0.6 s, and that is the reader's own cadence (61 keys x 10 ms): the app adds about 0 ms to it. A reader that
  types a character every 20-30 ms takes 1.2-1.8 s on its own, which is the owner's 1-2 s. The number to read on the
  tablet is **keydown to last-character-seen** for one 60-character half, compared with 61 x the reader's own
  spacing: here that difference is about 0 (-5 ms at 10 ms, 163 against 61 x 2.8 = 171 at 2 ms); a difference of
  hundreds of ms there would mean the tablet's frames, not the reader, are the floor. (The harness cannot be run
  on the tablet; this is the number a debug build with the same listener would give.)
- **Segment 4 (POST answer time, submit to server answer): not measured here and not documented anywhere.** `grep -rniE
  "segment"` over `docs/` and `dev/` finds nothing, and no document in them gives a submit-to-answer time. The fake submit
  answers at once (`submitDelayMs` 0), so every "submit" above is the moment the app hands the pair on, not an answer.

