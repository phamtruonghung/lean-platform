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
