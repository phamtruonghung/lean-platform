Written by hand from the tables above (run of the date in the header). Row labels are the
table's own. Every number is from this machine's headless Chrome, not a tablet.

**What the data shows.** In this harness nothing is slow. With the camera delivering the file's
resolution, both halves of the synthetic tem arrive in 0.34 s (section 3, row "a: tem_scan.js
as-is, fake camera 1920x1080 file": p50 0.34 s, p95 0.35 s, 1 attempt, 0 ticks skipped, 0 empty).
Of that, the camera takes about 0.12 s to its first frame ("camera p50"), the module is ready
within 0.02 s of `open()` ("module p50", localhost, wasm code cache warm), the first
`readBarcodes` starts at about 0.28 s ("1st read p50") because the first 250 ms tick of the
driver comes after `open()` resolves, and the decode itself is about 0.06 s ("scan p50",
"readBarcodes mean ms" 57). So on a fast machine with a perfect camera the dominant term is
the 250 ms attempt interval plus camera start, not decoding. Decode cost grows with width
(section 1, "fixture base", config `base`: `readBarcodes` p50 8 ms at 640, 14 at 1024, 19
at 1280, 33 at 1920) and `_busy` never skipped a tick in any e2e row (skipped p50 0): a
`readBarcodes` of 20-70 ms is far below 250 ms. On a tablet several times slower the 250 ms
budget could start to matter, but this run cannot show that.

**The term that does move the result is the camera's real resolution.** Section 2 row
"tem_scan.js as shipped: facingMode only": Chrome's fake device, which reports capabilities up
to 3840x2160, delivers 640x480 when no size is asked for; the same request with ideal
1920x1080 or ideal width 1280 added gives 1920x1080 and 1280x720. That is Chrome's documented
default, and it is what `tem_scan.js` asks for (it passes only `facingMode`). Note that the
e2e rows with a y4m file do not reproduce it: in row "a" the file's 1920x1080 reached the
video with the same unconstrained request, because file-backed fake capture hands over the
file's resolution, so rows a, a (warm), b2 and c1/c2 are not evidence about what a tablet
gets by default. Row "b: as-is, fake camera forced to the unconstrained default 640x480" is the
one that models the default: 0.79 s p50 and 3 attempts instead of 1 attempt, canvas 640 px,
on the synthetic tem. Whether the plant tablet's browser behaves like Chrome's default is
not something this run can say.

**Resolution against the hit rate** (section 1, config `base`, owner photos, drawn at the
named width). Carton IMG_7391: at 640 the fields half is read in 100 % of calls but the
identity half in 0 % ("both" 0 %); at 1024 and above both halves in 100 %. Bag IMG_7392: at 640
and 1024 fields only (identity 0 %, "both" 0 %); at 1280 and at its natural 1441 both halves
in 100 %, the identity coming only from the printed `S<serial>` ("identity DM / S-serial seen"
0 / 30). On the synthetic frames, "fixture blur2" at 640 reads the identity serial but not the
fields (fields 0 %), and everything else reads both. So a 640-wide frame is the one that fails
on the real photos; whether a real 640x480 camera frame has the same tem pixel size as the
owner photos downscaled to 640 is unknown (the tem's share of the frame in the photos was not
measured), so treat this as a strong hint, not a proof.

**Is the header's "drawn at 1024 px" or `MAX_WIDTH = 1280` what happens?** `MAX_WIDTH`. The
canvas is `min(1280, videoWidth)`: 1280 for any video of 1280 px or more (section 3 rows a, b2,
c1, c2, "canvas w" 1280) and 640 when the camera is 640 wide (row b, "canvas w" 640). 1024
never happens. The header's claim that 1024 is "the width at which the carton tem yields
both symbols in one pass" is true for the carton (section 1, owner carton, width 1024, `base`:
fields 100 %, identity 100 %) but not for the bag (owner bag, width 1024: identity 0 %), and
1280 is what the bag needs, which is consistent with the code's 1280.

**Flags** (section 1, each against `base` in the same image and width row). `tryHarder:false`
reads the fields half in 0 % of calls on every fixture frame and on the bag at every width
(e.g. "fixture base", 1280, `tryHarder:false`: fields 0 %, both 0 %), and on the owner carton it
loses the identity at 1024 and 1280 (identity 0 %); only the carton at 1920 still reads both. It
cannot be dropped. `binarizer:LocalAverage` reads none of the bag's fields at any width (owner bag,
640 to 1920: fields 0 %, "both" 0 %, where `base` reads both at 1280 and 1920), agreeing with the
header's reason for `GlobalHistogram`; it is not worse everywhere (fixture blur2 at 640 reads both
with it and not with `base`; fixture rot5 at 640 loses the identity with it), and it is slower on
the larger frames (owner carton 1920: 70 ms against 34). `tryRotate:false` and
`maxNumberOfSymbols:3` give the same fields / identity / both counts as `base` in all 20
image x width cells of this run, and cut `readBarcodes` time: fixture base 1920 33 ms to 21 ms
(no rotate) and to 16 ms (3 symbols); owner bag 1280 54 ms to 26 and to 22; but the symbol cap saves
nothing on the bag at 1920 (66 vs 69 ms). Those are savings of tens of milliseconds, which
section 3 shows is not where the 0.34 to 0.79 s goes, and rotation / symbol-count effects on a
live camera (tem held upside down, more symbols in view) are not exercised by still frames.

**What is ambiguous or unmeasured.** The slowness the owner describes did not reproduce:
every e2e run completed (10/10 in every row) within 0.8 s. What this run cannot see: a real
tablet camera's autofocus, exposure, motion blur and hand movement (each makes a frame fail
and costs 250 ms more); a tablet CPU several times slower than this one; the app's own
main-thread load from Flutter; network time for the 1 MB wasm on the plant LAN; and how many
pixels wide the tem really is in a hand-held frame. The only evidence that points at a
cause is the combination of section 2's 640x480 default (when only `facingMode` is requested)
with section 1's owner-photo rows at 640 (identity 0 % on the carton, identity and "both" 0 %
on the bag at 640 and 1024): if the tablet's camera really delivers 640x480, a scan would
keep failing until the person holds the tem unusually close. That needs a check on the actual
device (`track.getSettings()` in the dialog) before acting on it.
