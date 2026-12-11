#!/usr/bin/env node
// Re-runnable benchmark of the web tem-scan pipeline. See README.md.
//   node dev/scan-bench/run.mjs [--only decode,camera,e2e] [--n 30] [--runs 10]
//        [--images id,..] [--widths 640,..] [--configs id,..] [--rows id,..]
//   node dev/scan-bench/run.mjs --only burst [--intervals 0,2,10] [--runs 10] [--label before|after]
//        (needs dev/scan-bench/build-burst.sh first; not part of the default sections)
//   node dev/scan-bench/run.mjs --report     (only regenerate RESULTS.md from results.json + FINDINGS.md)
import { readFileSync, writeFileSync, existsSync, mkdirSync, rmSync, readdirSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import os from 'node:os';
import path from 'node:path';
import { here, repo, webRoot, CHROME, OWNER_PHOTOS, OWNER_FILES, startServer, startStaticServer, launchChrome } from './lib.mjs';
import * as BURST from './burst.mjs';
import * as H from './halves.mjs';
import { renderResults } from './report.mjs';

// --- args ---------------------------------------------------------------------
const argv = process.argv.slice(2);
const opt = (name, def) => { const out = []; for (let i = 0; i < argv.length; i++) if (argv[i] === `--${name}`) out.push(argv[++i]); return out.length ? out.join(',').split(',').filter(Boolean) : def; };
const reportOnly = argv.includes('--report');
const only = reportOnly ? [] : opt('only', ['decode', 'camera', 'e2e']);
const N = Number(opt('n', ['30'])[0]);
const RUNS = Number(opt('runs', ['10'])[0]);
const WARMUPS = 3;
const E2E_TIMEOUT_MS = 20000;
const INTERVALS = opt('intervals', ['0', '2', '10']).map(Number);
const LABEL = opt('label', ['before'])[0];
if (!['before', 'after'].includes(LABEL)) { console.error('--label must be before or after'); process.exit(2); }
if (INTERVALS.some((x) => !Number.isFinite(x) || x < 0)) { console.error('bad --intervals'); process.exit(2); }
for (const s of only) if (!['decode', 'camera', 'e2e', 'burst'].includes(s)) { console.error('unknown --only ' + s); process.exit(2); }

// --- the options under test, checked against the shipped file --------------------
const OPTIONS = { formats: ['DataMatrix', 'Code128'], tryHarder: true, tryRotate: true, binarizer: 'GlobalHistogram', maxNumberOfSymbols: 8 };
const MAX_WIDTH = 1280;
// The getUserMedia constraints, parsed from tem_scan.js (not hardcoded) so the camera
// and e2e sections always test what ships. Filled in by checkDrift().
let SHIPPED_VIDEO = null;

function checkDrift() {
  const src = readFileSync(path.join(webRoot, 'vendor/zxing-wasm/tem_scan.js'), 'utf8');
  const fail = (m) => { console.error('DRIFT: tem_scan.js no longer matches the bench: ' + m + '\nUpdate dev/scan-bench/run.mjs (and re-read the findings).'); process.exit(3); };
  const m = /var OPTIONS = (\{[\s\S]*?\});/.exec(src);
  if (!m) fail('cannot find OPTIONS');
  const shipped = new Function('return ' + m[1])();
  if (JSON.stringify(shipped) !== JSON.stringify(OPTIONS)) fail(`OPTIONS is ${JSON.stringify(shipped)}`);
  const w = /var MAX_WIDTH = (\d+);/.exec(src);
  if (!w || Number(w[1]) !== MAX_WIDTH) fail('MAX_WIDTH is ' + (w && w[1]));
  const g = /getUserMedia\(\{([\s\S]*?)\}\)\s*\.then/.exec(src);
  if (!g) fail('cannot find the getUserMedia call');
  let constraints;
  try { constraints = new Function('return ({' + g[1] + '})')(); } catch (e) { fail('getUserMedia constraints do not parse: ' + e.message); }
  const v = constraints.video;
  if (constraints.audio !== false || !v || v.facingMode?.ideal !== 'environment') fail('getUserMedia constraints changed: ' + JSON.stringify(constraints));
  if (/\b(exact|min|max)\b/.test(JSON.stringify(constraints))) fail('constraints must be ideal-only (a camera that cannot must still open)');
  SHIPPED_VIDEO = v;
  for (const [k, v] of [['SCRIPT_SRC', 'vendor/zxing-wasm/zxing_reader.js'], ['WASM_SRC', 'vendor/zxing-wasm/zxing_reader.wasm']]) {
    if (!src.includes(`var ${k} = '${v}'`)) fail(k + ' changed');
  }
  if (!/prepareZXingModule\(\{\s*overrides: \{\s*locateFile: function \(path\) \{\s*return \/\\\.wasm\$\/\.test\(path\) \? WASM_SRC : path;\s*\}\s*\},\s*fireImmediately: true\s*\}\)/.test(src)) fail('module preparation changed');
  if (!/setAttribute\('playsinline'/.test(src)) fail('video setup changed');
}

// --- environment ------------------------------------------------------------------
const cpuLine = (readFileSync('/proc/cpuinfo', 'utf8').match(/model name\s*:\s*(.+)/) || [])[1] || os.cpus()[0]?.model || 'unknown';
const resultsPath = path.join(here, 'results.json');
const results = existsSync(resultsPath) ? JSON.parse(readFileSync(resultsPath, 'utf8')) : { sections: {} };
results.sections ||= {};
const save = () => {
  writeFileSync(resultsPath, JSON.stringify(results, null, 1) + '\n');
  const beforePath = path.join(here, 'results-before.json');
  writeFileSync(path.join(here, 'RESULTS.md'), renderResults(results, here, existsSync(beforePath) ? JSON.parse(readFileSync(beforePath, 'utf8')) : null));
};
const stamp = () => new Date().toISOString().replace(/\.\d+Z$/, 'Z');
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

// --- decode -------------------------------------------------------------------------
const WIDTHS_ALL = [640, 1024, 1280, 1920];
const IMAGES = [
  { id: 'fixture base', url: '/__fixtures/frame-base.png' },
  { id: 'fixture rot5', url: '/__fixtures/frame-rot5.png' },
  { id: 'fixture blur2', url: '/__fixtures/frame-blur2.png' },
  { id: 'owner carton IMG_7391 (2560x1441)', url: '/__owner/IMG_7391.JPG', owner: 'IMG_7391.JPG' },
  { id: 'owner bag IMG_7392 (1441x2560)', url: '/__owner/IMG_7392.JPG', owner: 'IMG_7392.JPG' },
];
const CONFIGS = [
  { id: 'base', options: OPTIONS },
  { id: 'tryHarder:false', options: { ...OPTIONS, tryHarder: false } },
  { id: 'tryRotate:false', options: { ...OPTIONS, tryRotate: false } },
  { id: 'maxNumberOfSymbols:3', options: { ...OPTIONS, maxNumberOfSymbols: 3 } },
  { id: 'binarizer:LocalAverage', options: { ...OPTIONS, binarizer: 'LocalAverage' } },
];

async function runDecode(srv) {
  const imgFilter = opt('images', null), widths = opt('widths', null)?.map(Number) || WIDTHS_ALL, cfgFilter = opt('configs', null);
  const chrome = await launchChrome();
  try {
    const page = await chrome.newPage(srv.origin + '/bench.html');
    await page.waitReady();
    await page.eval('B.selfCheck()');
    const d = (results.decode ||= { cells: {}, imageOrder: IMAGES.map((i) => i.id), configOrder: CONFIGS.map((c) => c.id) });
    d.n = N; d.warmups = WARMUPS; d.date = stamp();
    for (const img of IMAGES) {
      if (imgFilter && !imgFilter.some((f) => img.id.includes(f))) continue;
      if (img.owner && !existsSync(path.join(OWNER_PHOTOS, img.owner))) { log('skip (not present):', img.owner); continue; }
      for (const width of widths) for (const cfg of CONFIGS) {
        if (cfgFilter && !cfgFilter.includes(cfg.id)) continue;
        const t = Date.now();
        const r = await page.eval(`B.decodeCell(${JSON.stringify({ url: img.url, width, options: cfg.options, n: N, warmups: WARMUPS })})`);
        d.cells[`${img.id}|${width}|${cfg.id}`] = { image: img.id, width, config: cfg.id, ...r };
        log(`decode ${img.id} w=${width} ${cfg.id}: canvas ${r.canvasW}x${r.canvasH} fields ${r.fields}/${N} id ${r.identity}/${N} both ${r.both}/${N} (${Date.now() - t} ms)`);
        save();
      }
    }
    results.sections.decode = { date: d.date, n: N };
  } finally { await chrome.close(); }
}

// --- camera ----------------------------------------------------------------------------
async function runCamera(srv) {
  const chrome = await launchChrome(['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream']);
  try {
    const page = await chrome.newPage(srv.origin + '/bench.html');
    await page.waitReady();
    const f = { ideal: 'environment' };
    const reqs = [
      ['tem_scan.js as shipped (parsed from its source)', SHIPPED_VIDEO],
      ['before: facingMode only (the request before the resolution fix)', { facingMode: f }],
      ['facingMode + width ideal 1280', { facingMode: f, width: { ideal: 1280 } }],
    ];
    const rows = [];
    for (const [label, video] of reqs) {
      const r = await page.eval(`B.cameraProbe(${JSON.stringify(video)})`);
      rows.push({ label, ...r });
      log('camera', label, r.videoWidth + 'x' + r.videoHeight, r.error || '');
    }
    const sh = rows[0], un = rows[1], max = un.capabilities?.width?.max, hmax = un.capabilities?.height?.max;
    const capable = max !== undefined && max >= 1920;
    let verdict = `Run result: the device's capabilities report width up to ${max ?? 'n/a'} and height up to ${hmax ?? 'n/a'}, so it ${capable ? 'can' : 'cannot'} do >= 1920 wide. ` +
      `The facingMode-only request (before the fix) got ${un.videoWidth}x${un.videoHeight}; the shipped request got ${sh.videoWidth}x${sh.videoHeight}; ideal width 1280 got ${rows[2].videoWidth}x${rows[2].videoHeight}.`;
    verdict += (capable && un.videoWidth <= 640)
      ? ' The facingMode-only result is Chrome\'s documented default (VGA when no size is asked for) even though the device could do more.'
      : ' (This does not show the documented 640x480 default-with-more-available pattern; see the rows.)';
    results.camera = { date: stamp(), shipped: SHIPPED_VIDEO, rows, verdict };
    results.sections.camera = { date: stamp(), runs: 1 };
  } finally { await chrome.close(); }
}

// --- e2e ----------------------------------------------------------------------------------
function makeY4m(file, w, h) {
  // 3 s loop at 10 fps. The master 1920x1080 frame is padded with the background grey
  // and cropped with a small oscillating offset (+-12 px x, +-6 px y; whole periods, so
  // the loop is seamless), then scaled to w x h; if the aspect differs (640x480) the
  // 16:9 picture is letterboxed with the same grey (no cropping, so the field of view is kept).
  const letter = (h * 1920 !== w * 1080) ? `,pad=${w}:${h}:0:${Math.round((h - (w * 1080) / 1920) / 2)}:color=0x808080` : '';
  const scale = (w === 1920) ? '' : `,scale=${w}:${Math.round((w * 1080) / 1920)}:flags=area`;
  const vf = `pad=1952:1096:16:8:color=0x808080,crop=1920:1080:x='16+12*sin(2*PI*t/3)':y='8+6*cos(2*PI*t/1.5)'${scale}${letter},format=yuv420p`;
  execFileSync('ffmpeg', ['-y', '-loglevel', 'error', '-loop', '1', '-framerate', '10', '-i', path.join(here, 'fixtures/frame-base.png'),
    '-t', '3', '-vf', vf, '-r', '10', '-f', 'yuv4mpegpipe', file]);
}

async function runE2e(srv) {
  const tmp = path.join(here, 'tmp'); mkdirSync(tmp, { recursive: true });
  const rowFilter = opt('rows', null);
  // "As shipped" = the y4m at the resolution the plain fake device grants the shipped constraints
  // (camera section, row 0). File-backed capture ignores constraints, so this is how the request's
  // effect reaches the e2e rows. Row f is the same for the pre-fix facingMode-only request (row 1).
  const grant = (row, dflt) => (row?.videoWidth ? { w: row.videoWidth, h: row.videoHeight } : dflt);
  const rs = grant(results.camera?.rows?.[0], { w: 1920, h: 1080 });
  const rf = grant(results.camera?.rows?.[1], { w: 640, h: 480 });
  const ROWS = [
    { id: 's', label: `s: tem_scan.js as shipped, fake camera at the size the shipped request is granted (${rs.w}x${rs.h})`, res: [rs.w, rs.h] },
    { id: 's-warm', label: `s (warm): as s, module already loaded`, res: [rs.w, rs.h], warm: true },
    { id: 'f', label: `f: pre-fix facingMode-only request, fake camera at its granted size (${rf.w}x${rf.h})`, res: [rf.w, rf.h] },
    { id: 'b2', label: 'b2: fake camera 1280x720 file', res: [1280, 720] },
  ];
  const e = (results.e2e ||= { rows: {} });
  for (const [order, row] of ROWS.entries()) {
    if (rowFilter && !rowFilter.includes(row.id)) continue;
    const y4m = path.join(tmp, `tem-${row.res[0]}x${row.res[1]}.y4m`);
    if (!existsSync(y4m)) makeY4m(y4m, row.res[0], row.res[1]);
    const chrome = await launchChrome(['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', `--use-file-for-fake-video-capture=${y4m}`]);
    const runs = [];
    try {
      for (let i = 0; i < RUNS; i++) {
        const page = await chrome.newPage(srv.origin + '/bench.html');
        try {
          await page.waitReady();
          const r = await page.eval(`B.e2e(${JSON.stringify({ warm: !!row.warm, shim: row.shim || null, timeoutMs: E2E_TIMEOUT_MS })})`, E2E_TIMEOUT_MS + 60000);
          runs.push(r);
          log(`e2e ${row.id} run ${i + 1}/${RUNS}: ${r.outcome} ${r.completeMs?.toFixed(0)} ms, video ${r.videoWidth}x${r.videoHeight}, attempts ${r.attempts}, skipped ${r.skippedBusy}, empty ${r.empty}`);
        } finally { await page.close(); }
      }
    } finally { await chrome.close(); }
    e.rows[row.id] = { order, label: row.label, y4m: row.res.join('x'), shim: row.shim || null, warm: !!row.warm, runs };
    e.timeoutMs = E2E_TIMEOUT_MS;
    results.sections.e2e = { date: stamp(), runs: RUNS };
    save();
  }
  rmSync(path.join(tmp, 'unused'), { force: true });
}

// --- burst ---------------------------------------------------------------------------------
async function runBurst() {
  const root = path.join(here, 'tmp/burst-web');
  if (!existsSync(path.join(root, 'index.html'))) { console.error('burst build missing: run dev/scan-bench/build-burst.sh'); process.exit(4); }
  const srv = await startStaticServer(root);
  const chrome = await launchChrome();
  try {
    const rows = [];
    for (const gap of INTERVALS) {
      const page = await chrome.newPage(srv.origin + '/');
      try {
        let ready = false;
        for (let i = 0; i < 300 && !ready; i++) {
          ready = await page.eval('window.__burst ? __burst.ready() : false').catch(() => false);
          if (!ready) await new Promise((r) => setTimeout(r, 100));
        }
        if (!ready) throw new Error('burst page never became ready');
        const runs = await BURST.runInterval(page, gap, RUNS, WARMUPS, log);
        rows.push({ intervalMs: gap, runs });
      } finally { await page.close(); }
    }
    // The sha build-burst.sh stamped next to the page (the tree that was built, not the HEAD of now).
    const shaFile = path.join(root, 'build-sha.txt');
    const sha = existsSync(shaFile) ? readFileSync(shaFile, 'utf8').trim() || null : null;
    const b = (results.sections.burst ||= {});
    b[LABEL] = { date: stamp(), sha, chrome: chrome.version, cpu: cpuLine, runs: RUNS, warmups: WARMUPS, payloadLength: BURST.HALF_LEN,
      longHalfShape: BURST.LONG_HALF.replace(/[A-Z0-9]/g, 'X'), rows };
    b.date = b[LABEL].date; b.runs = RUNS;
  } finally { await chrome.close(); await srv.close(); }
}

// --- main --------------------------------------------------------------------------------
if (reportOnly) { save(); console.log('RESULTS.md regenerated'); process.exit(0); }
checkDrift();
H.selfCheck();
BURST.selfCheckBurst();
if (!existsSync(path.join(here, 'fixtures/frame-base.png'))) { console.error('fixtures missing: run dev/scan-bench/make-fixture.sh'); process.exit(4); }
const srv = await startServer();
try {
  const chrome = await launchChrome(); const chromeVersion = chrome.version; await chrome.close();
  results.env = { date: stamp(), chrome: chromeVersion, node: process.version, cpu: cpuLine, cpus: os.cpus().length, chromePath: CHROME };
  log('chrome', chromeVersion, '| sections:', only.join(','));
  if (only.includes('camera')) { await runCamera(srv); save(); }
  if (only.includes('decode')) { await runDecode(srv); save(); }
  if (only.includes('e2e')) { await runE2e(srv); save(); }
  if (only.includes('burst')) { await runBurst(); save(); }
  save();
  log('wrote RESULTS.md and results.json');
} finally { await srv.close(); }
