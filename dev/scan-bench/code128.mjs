// Code 128 (subset B) encoder -> PBM (P1, ASCII). Usage:
//   node code128.mjs <text> <modulePx> <heightPx> <out.pbm>
// Start B, mod-103 checksum, stop, 10-module quiet zones either side.
// Characters outside ASCII 32..126 throw.
import { writeFileSync } from 'node:fs';

// Bar/space widths, starting with a bar, 6 elements (stop has 7).
const PATTERNS = [
  '212222', '222122', '222221', '121223', '121322', '131222', '122213', '122312', '132212', '221213',
  '221312', '231212', '112232', '122132', '122231', '113222', '123122', '123221', '223211', '221132',
  '221231', '213212', '223112', '312131', '311222', '321122', '321221', '312212', '322112', '322211',
  '212123', '212321', '232121', '111323', '131123', '131321', '112313', '132113', '132311', '211313',
  '231113', '231311', '112133', '112331', '132131', '113123', '113321', '133121', '313121', '211331',
  '231131', '213113', '213311', '213131', '311123', '311321', '331121', '312113', '312311', '332111',
  '314111', '221411', '431111', '111224', '111422', '121124', '121421', '141122', '141221', '112214',
  '112412', '122114', '122411', '142112', '142211', '241211', '221114', '413111', '241112', '134111',
  '111242', '121142', '121241', '114212', '124112', '124211', '411212', '421112', '421211', '212141',
  '214121', '412121', '111143', '111341', '131141', '114113', '114311', '411113', '411311', '113141',
  '114131', '311141', '411131',
];
// Structural check: six elements summing to 11 modules, all distinct. (The values used
// by the bench are additionally verified by decoding them: run.mjs asserts the fixture
// reads back.)
if (new Set(PATTERNS).size !== 103 || PATTERNS.some((p) => p.length !== 6 || [...p].reduce((a, c) => a + Number(c), 0) !== 11)) throw new Error('code128.mjs: pattern table is malformed');
const START_B = '211214';
const STOP = '2331112';

export function encode(text) {
  const values = [...text].map((ch) => {
    const v = ch.charCodeAt(0) - 32;
    if (v < 0 || v > 94) throw new Error(`code128.mjs: unsupported character ${JSON.stringify(ch)}`);
    return v;
  });
  let sum = 104;
  values.forEach((v, i) => { sum += v * (i + 1); });
  const check = sum % 103;
  const widths = START_B + values.map((v) => PATTERNS[v]).join('') + PATTERNS[check] + STOP;
  const modules = [];
  let bar = true;
  for (const w of widths) { for (let i = 0; i < Number(w); i++) modules.push(bar ? 1 : 0); bar = !bar; }
  return [...Array(10).fill(0), ...modules, ...Array(10).fill(0)];
}

export function toPbm(text, modulePx, heightPx) {
  const row = encode(text).flatMap((m) => Array(modulePx).fill(m)).join(' ');
  return `P1\n${row.split(' ').length} ${heightPx}\n` + Array(heightPx).fill(row).join('\n') + '\n';
}

if (process.argv[1] && import.meta.url === new URL(process.argv[1], 'file://').href) {
  const [text, modulePx, heightPx, out] = process.argv.slice(2);
  writeFileSync(out, toPbm(text, Number(modulePx), Number(heightPx)));
}
