// Minimal ECC200 DataMatrix encoder (ASCII encodation, square symbols up to 26x26,
// single Reed-Solomon block) -> PBM (P1). Usage:
//   node dmtx.mjs <text> <modulePx> <out.pbm>
// Why this exists: the host's `dmtxwrite` (dmtx-utils 0.7.6 against libdmtx 0.7.5/0.7.7)
// aborts with "buffer overflow detected" on every input, so the fixture cannot rely
// on it. Output is checked by decoding it (make-fixture.sh / run.mjs decode the fixture).
import { writeFileSync } from 'node:fs';

// [symbol side, data codewords, ecc codewords]; one region, one RS block.
const SIZES = [[10, 3, 5], [12, 5, 7], [14, 8, 10], [16, 12, 12], [18, 18, 14], [20, 22, 18], [22, 30, 20], [24, 36, 24], [26, 44, 28]];

function asciiCodewords(text) {
  const out = [];
  for (let i = 0; i < text.length; i++) {
    const a = text.charCodeAt(i), b = text.charCodeAt(i + 1);
    if (a >= 48 && a <= 57 && b >= 48 && b <= 57) { out.push(130 + (a - 48) * 10 + (b - 48)); i++; }
    else if (a < 128) out.push(a + 1);
    else throw new Error('dmtx.mjs: non-ASCII input');
  }
  return out;
}

// GF(256), primitive polynomial x^8+x^5+x^3+x^2+1 (0x12D).
const EXP = new Array(512), LOG = new Array(256);
for (let i = 0, x = 1; i < 255; i++) { EXP[i] = x; LOG[x] = i; x <<= 1; if (x & 0x100) x ^= 0x12d; }
for (let i = 255; i < 512; i++) EXP[i] = EXP[i - 255];
const mul = (a, b) => (a === 0 || b === 0 ? 0 : EXP[LOG[a] + LOG[b]]);

function eccOf(data, n) {
  let gen = [1];
  for (let i = 1; i <= n; i++) { // multiply by (x + alpha^i)
    const next = new Array(gen.length + 1).fill(0);
    gen.forEach((c, j) => { next[j] ^= c; next[j + 1] ^= mul(c, EXP[i]); });
    gen = next;
  }
  const rem = new Array(n).fill(0);
  for (const d of data) {
    const factor = d ^ rem[0];
    rem.shift(); rem.push(0);
    for (let j = 0; j < n; j++) rem[j] ^= mul(gen[j + 1], factor);
  }
  return rem;
}

// ISO 16022 Annex F module placement.
function place(nrow, ncol, cw) {
  const arr = new Array(nrow * ncol).fill(-1);
  const module = (row, col, chr, bit) => {
    if (row < 0) { row += nrow; col += 4 - ((nrow + 4) % 8); }
    if (col < 0) { col += ncol; row += 4 - ((ncol + 4) % 8); }
    arr[row * ncol + col] = (cw[chr] & (1 << (8 - bit))) ? 1 : 0;
  };
  const utah = (row, col, chr) => {
    module(row - 2, col - 2, chr, 1); module(row - 2, col - 1, chr, 2); module(row - 1, col - 2, chr, 3);
    module(row - 1, col - 1, chr, 4); module(row - 1, col, chr, 5); module(row, col - 2, chr, 6);
    module(row, col - 1, chr, 7); module(row, col, chr, 8);
  };
  const corner1 = (c) => { module(nrow - 1, 0, c, 1); module(nrow - 1, 1, c, 2); module(nrow - 1, 2, c, 3); module(0, ncol - 2, c, 4); module(0, ncol - 1, c, 5); module(1, ncol - 1, c, 6); module(2, ncol - 1, c, 7); module(3, ncol - 1, c, 8); };
  const corner2 = (c) => { module(nrow - 3, 0, c, 1); module(nrow - 2, 0, c, 2); module(nrow - 1, 0, c, 3); module(0, ncol - 4, c, 4); module(0, ncol - 3, c, 5); module(0, ncol - 2, c, 6); module(0, ncol - 1, c, 7); module(1, ncol - 1, c, 8); };
  const corner3 = (c) => { module(nrow - 3, 0, c, 1); module(nrow - 2, 0, c, 2); module(nrow - 1, 0, c, 3); module(0, ncol - 2, c, 4); module(0, ncol - 1, c, 5); module(1, ncol - 1, c, 6); module(2, ncol - 1, c, 7); module(3, ncol - 1, c, 8); };
  const corner4 = (c) => { module(nrow - 1, 0, c, 1); module(nrow - 1, ncol - 1, c, 2); module(0, ncol - 3, c, 3); module(0, ncol - 2, c, 4); module(0, ncol - 1, c, 5); module(1, ncol - 3, c, 6); module(1, ncol - 2, c, 7); module(1, ncol - 1, c, 8); };
  let chr = 0, row = 4, col = 0;
  do {
    if (row === nrow && col === 0) corner1(chr++);
    if (row === nrow - 2 && col === 0 && ncol % 4) corner2(chr++);
    if (row === nrow - 2 && col === 0 && ncol % 8 === 4) corner3(chr++);
    if (row === nrow + 4 && col === 2 && !(ncol % 8)) corner4(chr++);
    do {
      if (row < nrow && col >= 0 && arr[row * ncol + col] === -1) utah(row, col, chr++);
      row -= 2; col += 2;
    } while (row >= 0 && col < ncol);
    row += 1; col += 3;
    do {
      if (row >= 0 && col < ncol && arr[row * ncol + col] === -1) utah(row, col, chr++);
      row += 2; col -= 2;
    } while (row < nrow && col >= 0);
    row += 3; col += 1;
  } while (row < nrow || col < ncol);
  if (arr[nrow * ncol - 1] === -1) { arr[nrow * ncol - 1] = 1; arr[nrow * ncol - ncol - 2] = 1; }
  return arr;
}

// Returns {side, rows}: rows[r][c] = 1 for a dark module.
export function encode(text) {
  const data = asciiCodewords(text);
  const size = SIZES.find(([, cap]) => cap >= data.length);
  if (!size) throw new Error('dmtx.mjs: payload too long for the sizes implemented');
  const [side, cap, eccN] = size;
  const used = data.length;
  for (let pos = used + 1; pos <= cap; pos++) { // pad: 129, then randomised (ISO 16022 5.2.3)
    if (pos === used + 1) data.push(129);
    else { let v = 129 + ((149 * pos) % 253) + 1; if (v > 254) v -= 254; data.push(v); }
  }
  const cw = [...data, ...eccOf(data, eccN)];
  const n = side - 2;
  const arr = place(n, n, cw);
  const rows = Array.from({ length: side }, () => new Array(side).fill(0));
  for (let r = 0; r < side; r++) for (let c = 0; c < side; c++) {
    if (c === 0 || r === side - 1) rows[r][c] = 1;
    else if (r === 0) rows[r][c] = c % 2 === 0 ? 1 : 0;
    else if (c === side - 1) rows[r][c] = r % 2 === 1 ? 1 : 0;
    else rows[r][c] = arr[(r - 1) * n + (c - 1)] === 1 ? 1 : 0;
  }
  return { side, rows };
}

export function toPbm(text, modulePx) {
  const { side, rows } = encode(text);
  const lines = [];
  for (const r of rows) {
    const line = r.flatMap((m) => Array(modulePx).fill(m)).join(' ');
    for (let i = 0; i < modulePx; i++) lines.push(line);
  }
  return `P1\n${side * modulePx} ${side * modulePx}\n${lines.join('\n')}\n`;
}

if (process.argv[1] && import.meta.url === new URL(process.argv[1], 'file://').href) {
  const [text, modulePx, out] = process.argv.slice(2);
  writeFileSync(out, toPbm(text, Number(modulePx)));
}
