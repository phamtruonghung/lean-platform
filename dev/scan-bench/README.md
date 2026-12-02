# scan-bench — where does the time go when the web build reads a tem?

A re-runnable, measure-only harness for the web tem-scan pipeline
(`frontend/web/vendor/zxing-wasm/tem_scan.js`, driven by
`frontend/lib/platform/tem_camera_web.dart` and
`frontend/lib/widgets/app_camera_scan.dart`, ADR-0070). It changes nothing outside this
folder: the real `tem_scan.js` and the vendored `zxing_reader.js` / `.wasm` are served
unmodified from `frontend/web/`.

No dependencies: plain `.mjs` on Node (26 here), the headless Chrome already on the machine,
ImageMagick `convert` and `ffmpeg` for fixtures.

## Run it

```bash
cd <repo root>
NODE=/root/.hermes/node/bin/node        # any Node >= 22 with global WebSocket and fetch

$NODE dev/scan-bench/run.mjs                           # everything (about 3-4 minutes)
$NODE dev/scan-bench/run.mjs --only decode             # one section; --only camera,e2e also works
$NODE dev/scan-bench/run.mjs --only decode --n 30 --images "fixture base" --widths 640,1280 --configs base
$NODE dev/scan-bench/run.mjs --only e2e --runs 10 --rows a,b
$NODE dev/scan-bench/run.mjs --report                  # only regenerate RESULTS.md (e.g. after editing FINDINGS.md)
```

| flag | meaning | default |
|---|---|---|
| `--only` | `decode`, `camera`, `e2e` (repeatable or comma list) | all three |
| `--n` | timed `readBarcodes` calls per decode cell (after 3 warm-ups) | 30 |
| `--runs` | e2e runs per row | 10 |
| `--images` | decode: substring filter on image ids (`fixture base`, `fixture rot5`, `fixture blur2`, `owner carton`, `owner bag`) | all |
| `--widths` | decode: canvas widths | `640,1024,1280,1920` |
| `--configs` | decode: `base`, `tryHarder:false`, `tryRotate:false`, `maxNumberOfSymbols:3`, `binarizer:LocalAverage` | all |
| `--rows` | e2e rows: `s`, `s-warm`, `f`, `b2` | all |

| env | meaning | default |
|---|---|---|
| `CHROME` | headless Chrome binary | the Playwright `chrome-headless-shell` under `/root/.cache/ms-playwright/` |
| `OWNER_PHOTOS` | directory holding `IMG_7391.JPG` (carton, 2560x1441) and `IMG_7392.JPG` (bag, 1441x2560) | `/root/Downloads` |

Every run writes `results.json` (raw numbers, keyed by section; decode cells are keyed by
image, width and config) and regenerates `RESULTS.md` from the **whole** `results.json`, so
partial runs (one section, one image, one row) merge into the previous results. Delete
`results.json` for a clean slate. `RESULTS.md` ends with the hand-written `## Findings`
section, which is read from `FINDINGS.md` and appended on every regeneration.

On start the harness fails loudly (exit 3, "DRIFT") if `tem_scan.js` no longer has the
`OPTIONS`, `MAX_WIDTH`, `getUserMedia` constraints, `locateFile` override or script/wasm paths
the bench copied, and (exit 1) if the JS port of the Dart tem rules disagrees with its
examples.

The owner photos are only ever read from `OWNER_PHOTOS` by the harness's own static server
(exact two file names). They are never copied into the repo, and only hit flags and timings
reach `results.json` / `RESULTS.md`, never decoded text. If they are absent the rows are
skipped.

## Files

| file | what |
|---|---|
| `run.mjs` | CLI: drift check, sections, merge into `results.json`, writes `RESULTS.md` |
| `lib.mjs` | static server (correct MIME incl. `application/wasm`), Chrome launcher, tiny CDP client |
| `page.mjs` | code that runs in the page: decode cells, camera probe, the e2e driver loop and the harness-side observation hooks |
| `halves.mjs` | one JS port of the Dart tem rules, used by Node (self-check) and the page |
| `report.mjs` | `RESULTS.md` renderer |
| `make-fixture.sh`, `dmtx.mjs`, `code128.mjs` | fixture generator and its two barcode encoders |
| `fixtures/` | the three committed frames (about 1.5 MB in total) |
| `FINDINGS.md` | the hand-written findings, appended to `RESULTS.md` |
| `tmp/` | scratch (generated y4m files, fixture work files), git-ignored |

## The three sections

### 1. decode — per-frame cost and hit rate

In one headless page: load the module exactly as `tem_scan.js` does (script tag for
`vendor/zxing-wasm/zxing_reader.js`, then `prepareZXingModule` with the same `locateFile`
override and `fireImmediately`). For each image and width, draw the image into a canvas
(`getContext('2d', {willReadFrequently: true})`), `getImageData`, then `readBarcodes(imageData, OPTIONS)`
with the exact `OPTIONS` of `tem_scan.js`, and then each option flipped one at a time:
`tryHarder:false`, `tryRotate:false`, `maxNumberOfSymbols:3`, `binarizer:LocalAverage`.

* **Width semantics.** "width" is the requested canvas width; the canvas width is
  `min(width, naturalWidth)` and the height keeps the aspect ratio with `Math.round`, which
  is `tem_scan.js`'s own rule with `MAX_WIDTH` replaced by the requested width. Nothing is
  upscaled. So the 1920 row of the 1441-px-wide bag photo is its natural 1441x2560, and for
  the portrait bag photo the 640 / 1024 / 1280 canvases are tall (1137 / 1819 / 2274 px).
* **`maxNumberOfSymbols:3`**: the minimum that can still carry both halves with a redundant
  serial: fields DataMatrix + identity DataMatrix + the printed `S<serial>` Code 128. (2
  would be enough for the two DataMatrix halves but leaves no room for the serial fallback,
  and the decoys `Q1800` / `7194-3475-3A` compete for the slots.)
* **Hit rate** uses the halves rule (below): a call "has fields" if some payload is a fields
  half, "has identity" if some payload is an identity (DataMatrix, or `S<serial>`), "both"
  if the accumulated pair is complete. `identity DM / S-serial seen` counts separately the
  calls in which the identity DataMatrix, and the printed serial, were read.
* Timing: `performance.now()` around `drawImage + getImageData`, and around `await
  readBarcodes(...)`. p50 / p95 are linear-interpolated percentiles over N calls.

### 2. camera — what Chrome's fake device gives

Headless Chrome with `--use-fake-device-for-media-stream --use-fake-ui-for-media-stream` (no
capture file). `getUserMedia` is called with `tem_scan.js`'s shipped constraints (parsed from its source, not
hardcoded), then with the pre-fix `facingMode`-only request, then with `facingMode` plus `width:{ideal:1280}`. Recorded:
`video.videoWidth/Height` after `loadedmetadata`, `track.getSettings()`, `track.getCapabilities()`.

This is Chrome's fake device. It shows how Chrome treats the constraints (what it picks
when no size is requested), not what a plant tablet's camera does.

### 3. e2e — open() to both halves

The real `tem_scan.js` is loaded with a `<script>` tag, `leanTemScan.open(host)` is called,
and the Dart driver loop is reproduced as `tem_camera_web.dart` writes it: after `open()`
resolves, `setInterval(250 ms)`; each tick is skipped if an attempt is in flight (`_busy`);
an attempt awaits `leanTemScan.decode()`; non-empty results go through a JS port of
`_collect` (normalise, dedupe, keep only payloads that are a half, complete when both halves
are present). Stop on completion, or after 20 s (counted as a failure). A fresh page per run
(module load paid each run), one browser per row.

The breakdown is measured without editing `tem_scan.js`: the harness wraps
`document.head.appendChild` so that, when `tem_scan.js` appends the `zxing_reader.js`
script, its `onload` first swaps `window.ZXingWASM` for a `Proxy` whose
`prepareZXingModule` and `readBarcodes` are timing pass-throughs; the camera is observed by
polling the `<video>`'s `readyState` every 2 ms. All times are from the `open()` call.

Rows:

| row | what |
|---|---|
| s | `tem_scan.js` as shipped, fake camera playing a y4m at the size the plain fake device grants the shipped request in section 2 (1920x1080 after the fix) |
| s (warm) | as s, module already loaded by an earlier `open()` in the same page |
| f | the pre-fix `facingMode`-only request, y4m at the size section 2 says it was granted (640x480), 16:9 picture letterboxed in grey, no crop |
| b2 | y4m at 1280x720 |

File-backed capture ignores constraints, so the request's effect reaches e2e only through the y4m
size chosen from section 2. `results-before.json` is the slice-1 run (commit 6d09cb2, request
`facingMode` only; its row ids were `a`, `a-warm`, `b`, `b2`, `c1`, `c2`, and `b` is its as-shipped row);
`RESULTS.md` carries a Before/after summary and a `## Before (6d09cb2)` section from it.

Chrome's fake capture from a file may deliver the file's resolution whatever the
constraints say; the table therefore reports the `videoWidth x videoHeight` each row really
had, and the findings read the rows, not the intentions.

The y4m files are generated into `tmp/` at run time with `ffmpeg` from `fixtures/frame-base.png`:
10 fps, 3 s (looped by Chrome), yuv420p; the frame is padded with the background grey and
cropped with an oscillating offset (x +-12 px, y +-6 px, whole periods, so the loop is
seamless), then scaled (`flags=area`) to the row's size. They are not committed.

## Fixture design (`make-fixture.sh`)

Regenerate with `dev/scan-bench/make-fixture.sh` (needs `convert` and node; `NODE=` overrides
the node path). Deterministic (`-seed 42`).

A synthetic carton tem, 100 x 70 mm, drawn at 11.52 px/mm so that on the 1920x1080 master
frame it fills 60 % of the width (1152 px). Sizes in mm, from the tem's top-left:

| element | position | size |
|---|---|---|
| fields DataMatrix `*PLAS8NN005TU120*095L-32824*1800*PC*09*` (24x24 modules) | 8, 14 | 15 mm (about 7.2 px/module) |
| identity DataMatrix `*CX-40 X 30 X26*15987259*` (18x18 modules) | 28, 17.5 | 8 mm (about 5.1 px/module) |
| Code 128 `S15987259` beside it | 38, 14 | 10 mm tall, 3 px/module |
| decoy Code 128 `Q1800`, `7194-3475-3A` | 8, 39 and 38, 39 | 10 mm tall, 3 px/module |
| text clutter | title, printed serial, lot lines, quantity line, net weight, QC line | ImageMagick default font |

The tem is composited centred on a `#808080` 1920x1080 background, then (per variant)
blurred, noised, converted to grey and quantised to 6 bits so the PNGs stay small.

| variant | exact parameters |
|---|---|
| `frame-base.png` | `-blur 0x0.8 -seed 42 -attenuate 0.1 +noise Gaussian -colorspace Gray -depth 6` |
| `frame-rot5.png` | tem first rotated 5 degrees (`-background '#808080' -rotate 5`), then as base |
| `frame-blur2.png` | as base with `-blur 0x1.6` (the stronger blur) |

No perspective variant: a believable one needs a camera model, not one `convert` flag.

The Data Matrix symbols are produced by `dmtx.mjs` (ECC200, ASCII encodation, square sizes
up to 26x26) and the Code 128 bars by `code128.mjs` (subset B, mod-103 checksum, 10-module
quiet zones). Why not `dmtxwrite`: on this host it aborts with "buffer overflow detected"
for every input. `dmtx.mjs` was checked against the independent `dmtxread` for every symbol
size it supports, and the generated fixtures decode in the bench (the base frame yields
both DataMatrix payloads and the serial).

## check.mjs — the pin

`node dev/scan-bench/check.mjs` (under a second, exit 1 on failure, PASS/FAIL lines). Plain Chrome
fake device, no capture file (it honours constraints): the real `tem_scan.js` must open with a video
at least 1280 wide and draw into a 1280-wide canvas (observed by spying on
`CanvasRenderingContext2D.prototype.getImageData`, not computed). Then a 640x480-only camera (a
640x480 y4m, generated with `ffmpeg` into the temp dir) must still open (`{ok: true}`: the request is
ideal-only) with a 640 video and canvas. It needs the same Chrome as the bench (`CHROME=`), node and
`ffmpeg`. It fails against the pre-fix `tem_scan.js`.

## The halves rule (`halves.mjs`)

A JS port of what the Dart side decides, with the Dart file and line each function mirrors
in a comment: `AppScanField.normalize`, `LabelScan.parse` (named keys, `_parseTem`,
positional), `LabelIdentity.read` (including the printed `S<4+ digits>` serial), `_fieldsOf`,
`LabelPair.read`, and the `_collect` accumulation. `selfCheck()` runs at every start and in
every page and aborts on mismatch; it covers the payload examples in
`frontend/test/camera_pair_test.dart` and `label_pair_test.dart`. It is a port, so if the
Dart changes, this file must be updated by hand: it is not generated from it.

## Limitations

* The fake camera is not the plant tablet's camera. It delivers perfectly steady, perfectly
  focused frames; no autofocus hunting, motion blur, glare, exposure change or hand shake.
  The y4m only jitters by a few pixels.
* Headless-shell on a Xeon desktop with a software path is not a tablet CPU. Absolute
  `readBarcodes` milliseconds will be several times higher on a tablet; the ratios between
  widths and flags carry over better than the absolute values. Software rendering means
  `drawImage` is not GPU-assisted either.
* Everything is served from localhost with `Cache-Control: no-store`: network time for
  the 1 MB wasm is about zero, which it is not on the plant LAN (it is, however, cached by
  the browser after the first scan). Wasm compilation is still paid; one browser per e2e row
  means the compile cache is warm after the first run of the row.
* The e2e driver is a JS re-implementation of the Dart loop. Flutter's own main-thread load
  (rendering the dialog) is absent, so it competes less with the decode than in the app.
  `tem_scan.js` itself is not preceded by its script-load step (`_loadScript`), which
  costs one more request in the app.
* The synthetic tem is flat, evenly lit and has clean print; the hit rate on it is an
  upper bound. The owner photographs are the harder reference but they are two stills, not a
  scan.
* `binarizer:GlobalHistogram` vs `LocalAverage`: each result is for these images only; the
  `tem_scan.js` header says the choice was made on the owner's photographs.
