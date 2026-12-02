#!/usr/bin/env bash
# Regenerates the synthetic tem frames under dev/scan-bench/fixtures/.
# Needs: ImageMagick `convert` and node (dmtx.mjs and code128.mjs are the encoders; the
# host dmtxwrite aborts with a buffer overflow, see dmtx.mjs). See README.md for the design.
#
# Scale: the tem is 100 x 70 mm; the master frame is 1920x1080 and the tem fills 60 %
# of its width, so 1 mm = 11.52 px. Every size below is mm * 11.52.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
node="${NODE:-/root/.hermes/node/bin/node}"
out="$here/fixtures"
work="$here/tmp/fixture"
rm -rf "$work"; mkdir -p "$work" "$out"

PXMM=11.52
mm() { awk -v v="$1" -v s="$PXMM" 'BEGIN{printf "%d", v*s+0.5}'; }

FIELDS='*PLAS8NN005TU120*095L-32824*1800*PC*09*'
IDENT='*CX-40 X 30 X26*15987259*'

# --- symbols ---------------------------------------------------------------
# DataMatrix, rendered at 8 px/module then resized to the physical size. A white
# quiet zone comes from the tem's own white background.
"$node" "$here/dmtx.mjs" "$FIELDS" 8 "$work/dm_fields.pbm"
"$node" "$here/dmtx.mjs" "$IDENT"  8 "$work/dm_ident.pbm"
convert "$work/dm_fields.pbm" -colorspace Gray "$work/dm_fields.png"
convert "$work/dm_ident.pbm"  -colorspace Gray "$work/dm_ident.png"
convert "$work/dm_fields.png" -filter Box -resize "$(mm 15)x$(mm 15)!" "$work/dm_fields_s.png"   # ~15 mm
convert "$work/dm_ident.png" -filter Box -resize "$(mm 8)x$(mm 8)!"   "$work/dm_ident_s.png"    # ~8 mm
# Code 128: 3 px per module (0.26 mm), 10 mm tall.
H128=$(mm 10)
for t in S15987259 Q1800 7194-3475-3A; do
  "$node" "$here/code128.mjs" "$t" 3 "$H128" "$work/c128_$t.pbm"
  convert "$work/c128_$t.pbm" -colorspace Gray "$work/c128_$t.png"   # PBM 1 = black
done

# --- the tem (1152 x 806 px) -------------------------------------------------
tem="$work/tem.png"
convert -size "$(mm 100)x$(mm 70)" xc:white -colorspace Gray -fill none -stroke '#202020' -strokewidth 3 \
  -draw "rectangle 6,6 $(( $(mm 100) - 7 )),$(( $(mm 70) - 7 ))" +stroke \
  -fill black -pointsize 46 -annotate +$(mm 8)+$(mm 9) 'TEM THANH PHAM  /  FINISHED GOODS' \
  "$tem"
place() { convert "$tem" "$1" -geometry "+$(mm "$2")+$(mm "$3")" -composite "$tem"; }
place "$work/dm_fields_s.png" 8   14     # fields DataMatrix, 15 mm
place "$work/dm_ident_s.png"  28  17.5   # identity DataMatrix, 8 mm (the small one)
place "$work/c128_S15987259.png" 38 14   # printed serial beside it
place "$work/c128_Q1800.png"        8  39
place "$work/c128_7194-3475-3A.png" 38 39
text() { convert "$tem" -fill black -pointsize "$4" -annotate "+$(mm "$2")+$(mm "$3")" "$1" "$tem"; }
text 'S15987259'            50  30.5 30
text 'Q1800'                 8  52   30
text '7194-3475-3A'         38  52   30
text 'PLAS8NN005TU120   095L-32824'   8  58.5 34
text 'QTY 1800 PC      KHO 09'         8  63.5 34
text 'CX-40 X 30 X26   MADE IN VIETNAM' 8 68 28
text 'NET WT 18.0 KG'       70  58.5 28
text 'QC PASSED 02/12'      70  63.5 28

# --- camera frames ---------------------------------------------------------
# frame <name> <rotate-deg> <blur-sigma>
frame() {
  local name="$1" rot="$2" sigma="$3" src="$tem"
  if [ "$rot" != "0" ]; then
    convert "$tem" -background '#808080' -rotate "$rot" "$work/rot.png"; src="$work/rot.png"
  fi
  convert -size 1920x1080 xc:'#808080' "$src" -gravity center -composite \
    -blur "0x$sigma" -seed 42 -attenuate 0.1 +noise Gaussian \
    -colorspace Gray -depth 6 -define png:compression-level=9 "$out/$name.png"
}
frame frame-base      0 0.8
frame frame-rot5      5 0.8
frame frame-blur2     0 1.6
echo "fixtures written to $out"; ls -l "$out"
