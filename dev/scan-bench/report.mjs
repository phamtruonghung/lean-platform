// Renders RESULTS.md from the whole results.json, then appends FINDINGS.md verbatim.
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';

export function pct(arr, p) {
  const a = arr.filter((x) => x !== null && x !== undefined && !Number.isNaN(x)).sort((x, y) => x - y);
  if (!a.length) return null;
  const k = (a.length - 1) * p, lo = Math.floor(k), hi = Math.ceil(k);
  return a[lo] + (a[hi] - a[lo]) * (k - lo);
}
const f1 = (x) => (x === null || x === undefined ? '-' : x.toFixed(1));
const f0 = (x) => (x === null || x === undefined ? '-' : x.toFixed(0));
const s1 = (x) => (x === null || x === undefined ? '-' : (x / 1000).toFixed(2));
const pc = (k, n) => (n ? ((100 * k) / n).toFixed(0) + '%' : '-');
const table = (head, rows) => [`| ${head.join(' | ')} |`, `|${head.map(() => '---').join('|')}|`, ...rows.map((r) => `| ${r.join(' | ')} |`)].join('\n');

// One interval's row of the burst table, from its raw runs.
function burstStats(row) {
  const runs = row.runs, N = runs.length;
  const col = (k) => runs.map((r) => r[k]);
  const gaps = runs.flatMap((r) => r.gapsMs);
  const pair = (k) => `${f0(pct(col(k), 0.5))} / ${f0(pct(col(k), 0.95))}`;
  const lf = runs.flatMap((r) => r.longFrameMs || []);
  return {
    gap: f1(pct(gaps, 0.5)), gapP95: f1(pct(gaps, 0.95)), delivered: `${f0(pct(col('delivered'), 0.5))}/60 (min ${Math.min(...col('delivered'))})`,
    exact: `${runs.filter((r) => r.exact).length}/${N}`, domExact: `${runs.filter((r) => r.domExact).length}/${N}`,
    lost: runs.reduce((a, r) => a + r.lost, 0), reordered: runs.filter((r) => r.reordered).length, dup: runs.reduce((a, r) => a + r.dup, 0),
    first: `${f1(pct(col('firstMs'), 0.5))} / ${f1(pct(col('firstMs'), 0.95))}`, last: pair('lastMs'), commit: pair('commitMs'), submit: pair('submitMs'),
    submitHalf2: pair('submitAfterHalf2Ms'), gapMean: f1(pct(col('gapMeanMs'), 0.5)),
    k2i: pair2(runs.flatMap((r) => r.kdToInput)), i2t: pair2(runs.flatMap((r) => r.inputToText)),
    writes: f0(pct(runs.map((r) => (r.writes !== undefined ? r.writes : r.textEvents - 11)), 0.5)),
    domIn: runs.every((r) => r.domInputsInBurst === undefined) ? '-' : f0(pct(col('domInputsInBurst'), 0.5)),
    frames: lf.length ? `${(lf.length / N).toFixed(1)} per run, ${f0(pct(lf, 0.5))} ms p50` : '0',
    commitRange: `${f1(Math.min(...col('commitMs')))} / ${f1(pct(col('commitMs'), 0.5))} / ${f1(Math.max(...col('commitMs')))}`,
    commitSpan: `${f0(pct(col('commitMs'), 0.5))} (${f0(Math.min(...col('commitMs')))}–${f0(Math.max(...col('commitMs')))})`,
    writesRange: rangeOf(runs.map((r) => (r.writes !== undefined ? r.writes : null))),
    domRange: rangeOf(col('domInputsInBurst')),
    last50: pct(col('lastMs'), 0.5), commit50: pct(col('commitMs'), 0.5), submit50: pct(col('submitMs'), 0.5),
  };
}
// p50 with (min–max) when the runs differ; '-' when the field is missing.
function rangeOf(a) {
  const v = a.filter((x) => x !== null && x !== undefined);
  if (!v.length) return '-';
  const lo = Math.min(...v), hi = Math.max(...v);
  return lo === hi ? f0(lo) : `${f0(pct(v, 0.5))} (${f0(lo)}–${f0(hi)})`;
}
const pair2 = (a) => `${f1(pct(a, 0.5))} / ${f1(pct(a, 0.95))}`;

function renderBurst(b, depth) {
  const H = '#'.repeat(depth) + ' ';
  const out = [];
  const labels = ['before', 'after'].filter((l) => b[l]);
  const stats = {};
  for (const l of labels) stats[l] = Object.fromEntries(b[l].rows.map((r) => [r.intervalMs, burstStats(r)]));
  for (const l of labels) {
    const d = b[l];
    out.push(`${H}4. burst (${l}) — a 60-character reader burst through the real scan field`, '',
      `${d.date}, built from ${d.sha ? '`' + d.sha + '`' : 'an unknown commit'}, ${d.chrome}, ${d.cpu}. ${d.runs} timed runs per interval after ${d.warmups} warm-ups, one fresh scan session per run. ` +
      'Payload: a 60-character fields half (`' + d.longHalfShape + '`, shape only) then the printed `S<serial>` (9 characters), typed with CDP `Input.dispatchKeyEvent` ' +
      '(keyDown with text, then keyUp; Shift on upper case and `*`; Enter = `\\r`), 200 ms after the field committed the first half. ' +
      '"interval" is the schedule on the Node side (0 = every command written without waiting); "mean gap" is what the page really saw: (last `keydown` - first) / 60 over the 60-character half; "gap p50 / p95" are the spacing of consecutive `keydown`s (the page receives keys in batches, one per frame, so the median can be far below the mean). ' +
      'Times are ms from the first `keydown` of the burst. "seen by the app" = the `TextEditingController` of the `EditableText` under `ScannerTemSessionDialog.fieldKey` changed. ' +
      '`first` = first char seen, `last` = first controller value equal to the whole payload, `commit` = the controller\'s `clear()` that follows (Enter of the 60-character half), `submit` = the fake submit called with the pair (after the second half\'s Enter). ' +
      'p50 / p95. `n/60` = length of the controller text just before the commit.', '',
      table(['interval ms', 'mean gap ms', 'gap p50 / p95 ms', 'n/60', 'byte-exact', 'DOM input exact', 'lost', 'reordered runs', 'dup', 'first p50 / p95', 'last p50 / p95', 'commit p50 / p95', 'commit min / p50 / max', 'submit p50 / p95', '2nd half start to submit p50 / p95'],
        b[l].rows.map((r) => { const s = stats[l][r.intervalMs]; return [r.intervalMs, s.gapMean, `${s.gap} / ${s.gapP95}`, s.delivered, s.exact, s.domExact, s.lost, s.reordered, s.dup, s.first, s.last, s.commit, s.commitRange, s.submit, s.submitHalf2]; })), '',
      `Attribution per char (p50 / p95, ms; pooled over runs): \`keydown\` to DOM \`input\`, and DOM \`input\` to the controller changing.`, '',
      table(['interval ms', 'keydown to input', 'input to controller', 'long frames (>= 50 ms) before the commit', 'controller writes per burst p50 (min–max)', 'DOM input events in burst p50 (min–max)'],
        b[l].rows.map((r) => { const s = stats[l][r.intervalMs]; return [r.intervalMs, s.k2i, s.i2t, s.frames, s.writesRange === '-' ? s.writes : s.writesRange, s.domRange]; })), '');
  }
  if (labels.length === 2) {
    const cell = (k, i, g) => `${f0(stats.before[i]?.[k])} → ${f0(stats.after[i]?.[k])}`;
    out.push(`${H}4. burst — before → after (p50 ms)`, '',
      table(['interval ms', 'byte-exact', 'last char seen', 'commit p50 (min–max)', 'submit', 'controller writes per burst'],
        b.before.rows.filter((r) => stats.after[r.intervalMs]).map((r) => { const i = r.intervalMs;
          return [i, `${stats.before[i].exact} → ${stats.after[i].exact}`, cell('last50', i), `${f0(stats.before[i]?.commit50)} (${stats.before[i].commitSpan.split(' (')[1]} → ${stats.after[i].commitSpan}`, cell('submit50', i), `${stats.before[i].writes} → ${stats.after[i].writesRange === '-' ? stats.after[i].writes : stats.after[i].writesRange}`]; })), '');
  }
  return out;
}

export function renderTables(results, depth) {
  const H = '#'.repeat(depth) + ' ', H2 = '#'.repeat(depth + 1) + ' ';
  const out = [];
  const d = results.decode;
  if (d && Object.keys(d.cells).length) {
    out.push(H + '1. decode — per-frame cost and hit rate', '',
      `Each cell: ${d.n} timed calls after ${d.warmups} warm-ups, in one headless page, module loaded like \`tem_scan.js\`. ` +
      '"width" is the requested canvas width; the canvas is `min(width, naturalWidth)` (no upscaling, as `tem_scan.js` uses `min(1280, videoWidth)`), so the "canvas" column is what was really decoded. ' +
      '`draw` = drawImage + getImageData p50; `read` = `readBarcodes` p50/p95 (ms). Hit columns: fraction of calls whose payloads gave the fields half, the identity half (identity DataMatrix or printed `S<serial>`), and both. ' +
      '`identity DM / S-serial seen` = number of calls in which the identity DataMatrix was read / in which the printed `S<serial>` Code 128 was read (independent counts; a call can have both). Config `base` = tem_scan.js OPTIONS as shipped.', '');
    const byImage = {};
    for (const c of Object.values(d.cells)) (byImage[c.image] ||= []).push(c);
    const imgOrder = d.imageOrder || Object.keys(byImage);
    const cfgOrder = d.configOrder || [];
    for (const img of imgOrder) {
      const cells = byImage[img]; if (!cells) continue;
      cells.sort((a, b) => a.width - b.width || cfgOrder.indexOf(a.config) - cfgOrder.indexOf(b.config));
      out.push(`${H2}${img}`, '', table(
        ['width', 'canvas', 'config', 'draw p50', 'read p50', 'read p95', 'fields', 'identity', 'both', 'identity DM / S-serial seen', 'symbols/frame', 'N'],
        cells.map((c) => [c.width, `${c.canvasW}x${c.canvasH}`, c.config, f1(pct(c.prep, 0.5)), f1(pct(c.read, 0.5)), f1(pct(c.read, 0.95)),
          pc(c.fields, c.n), pc(c.identity, c.n), pc(c.both, c.n), `${c.idDm} / ${c.idSerial}`, c.symbolsMean.toFixed(1), c.n])), '');
    }
  }

  const c = results.camera;
  if (c) {
    out.push(H + '2. camera — what Chrome\'s fake device returns for each request', '',
      'This is Chrome\'s fake device (`--use-fake-device-for-media-stream`, no capture file). It shows Chrome\'s default-constraint behaviour, **not a real tablet camera**.', '',
      table(['request', 'video.videoWidth x Height', 'track.getSettings() w x h @ fps', 'capabilities width (min-max)', 'capabilities height (min-max)', 'error'],
        c.rows.map((r) => [r.label, r.videoWidth ? `${r.videoWidth}x${r.videoHeight}` : '-',
          r.settings ? `${r.settings.width}x${r.settings.height} @ ${r.settings.frameRate ?? '-'}` : '-',
          r.capabilities?.width ? `${r.capabilities.width.min}-${r.capabilities.width.max}` : '-',
          r.capabilities?.height ? `${r.capabilities.height.min}-${r.capabilities.height.max}` : '-', r.error || ''])), '',
      c.verdict || '', '');
  }

  const e = results.e2e;
  if (e && Object.keys(e.rows).length) {
    out.push(H + '3. e2e — open() to both halves, driver loop as in tem_camera_web.dart', '',
      'Fake camera playing a y4m made from `frame-base.png` (see README). Fresh page per run (module load paid each run) unless the row says warm. The browser is shared per row, so the wasm code cache and HTTP cache (localhost, `no-store`) are as in a second visit. ' +
      'Times are seconds from the `open()` call. p50/p95 are over runs that completed; timeouts (20 s) are counted in `done`. ' +
      '`module` = `prepareZXingModule` resolved; `camera` = first `video.readyState>=2`; `1st read` = first `readBarcodes` call started; `scan` = complete minus 1st read. ' +
      '`attempts` = ticks that ran `decode()`; `skipped` = 250 ms ticks dropped by `_busy`; `empty` = attempts returning no payload (includes attempts before the video had a frame); `reads` = `readBarcodes` calls actually made.', '');
    const rows = Object.values(e.rows).sort((a, b) => a.order - b.order);
    out.push(table(
      ['row', 'done', 'video', 'canvas w', 'to both p50', 'to both p95', 'module p50', 'camera p50', '1st read p50', 'scan p50', 'attempts p50', 'skipped p50', 'empty p50', 'reads p50', 'readBarcodes mean ms'],
      rows.map((r) => {
        const ok = r.runs.filter((x) => x.outcome === 'complete');
        const g = (k, p = 0.5) => pct(ok.map((x) => x[k]), p);
        const allG = (k) => pct(r.runs.map((x) => x[k]), 0.5);
        const scan = ok.map((x) => (x.firstReadStartMs !== null ? x.completeMs - x.firstReadStartMs : null));
        const widths = [...new Set(r.runs.map((x) => `${x.videoWidth}x${x.videoHeight}`))].join(',');
        const cw = [...new Set(r.runs.map((x) => x.canvasWidth))].join(',');
        return [r.label, `${ok.length}/${r.runs.length}`, widths, cw, s1(g('completeMs')), s1(g('completeMs', 0.95)), s1(pct(r.runs.map((x) => x.moduleReadyMs), 0.5)),
          s1(pct(r.runs.map((x) => x.cameraReadyMs), 0.5)), s1(pct(r.runs.map((x) => x.firstReadStartMs), 0.5)), s1(pct(scan, 0.5)),
          f0(allG('attempts')), f0(allG('skippedBusy')), f0(allG('empty')), f0(allG('readCount')), f1(pct(r.runs.map((x) => x.readMsMean), 0.5))];
      })), '');
  }

  const burst = results.sections?.burst;
  if (burst && (burst.before || burst.after)) out.push(...renderBurst(burst, depth));

  return out;
}

// "As shipped" rows: the camera section's first row, and the e2e row whose y4m has the size
// that request is granted ('s' in current runs, 'b' = the 640x480 row in the 6d09cb2 run).
function asShipped(r) {
  const cam = r.camera?.rows?.[0];
  const e2eRow = r.e2e?.rows?.s || r.e2e?.rows?.b;
  const canvasW = cam?.videoWidth ? Math.min(1280, cam.videoWidth) : null;
  const ok = (e2eRow?.runs || []).filter((x) => x.outcome === 'complete');
  const hit = (key) => {
    const c = Object.values(r.decode?.cells || {}).find((x) => x.image.startsWith(key) && x.config === 'base' && x.width === canvasW);
    return c ? `${pc(c.fields, c.n)} / ${pc(c.identity, c.n)} / ${pc(c.both, c.n)}` : '-';
  };
  return {
    video: cam?.videoWidth ? `${cam.videoWidth}x${cam.videoHeight}` : '-',
    canvas: canvasW ?? '-',
    p50: s1(pct(ok.map((x) => x.completeMs), 0.5)), p95: s1(pct(ok.map((x) => x.completeMs), 0.95)),
    done: e2eRow ? `${ok.length}/${e2eRow.runs.length}` : '-',
    attempts: f0(pct((e2eRow?.runs || []).map((x) => x.attempts), 0.5)),
    readMs: f1(pct((e2eRow?.runs || []).map((x) => x.readMsMean), 0.5)),
    carton: hit('owner carton'), bag: hit('owner bag'),
  };
}

export function renderResults(results, here, before) {
  const env = results.env || {};
  const out = ['# Tem scan bench results', '',
    '_Generated by `node dev/scan-bench/run.mjs`; do not edit by hand (the Findings section comes from `FINDINGS.md`)._', '',
    table(['Field', 'Value'], [
      ['Last updated', env.date || '-'], ['Chrome', env.chrome || '-'], ['Node', env.node || '-'],
      ['CPU', `${env.cpu || '-'} (${env.cpus || '?'} logical)`],
      ['Per-section runs', Object.entries(results.sections || {}).map(([k, v]) => `${k}: ${v.date} N=${v.n ?? v.runs ?? '-'}`).join('; ')],
    ]), ''];
  if (before) {
    const b = asShipped(before), a = asShipped(results);
    out.push('## Before/after summary', '',
      'Before = the 6d09cb2 run (`results-before.json`, request: `facingMode` only). After = this run (request: `facingMode` + ideal 1920x1080). ' +
      '"As shipped" e2e = a fake camera at the size the plain fake device grants the shipped request (file-backed capture ignores constraints, so this is how the request\'s effect reaches e2e). ' +
      'Owner hit rates are `base` config at the resulting canvas width, as fields / identity / both. Fake device: Chrome\'s, not a tablet.', '',
      table(['', 'Before (6d09cb2)', 'After'], [
        ['camera as shipped: video w x h', b.video, a.video],
        ['canvas width tem_scan.js uses (min(1280, videoWidth))', b.canvas, a.canvas],
        ['e2e as shipped: seconds to both halves p50 / p95', `${b.p50} / ${b.p95}`, `${a.p50} / ${a.p95}`],
        ['e2e as shipped: runs completed', b.done, a.done],
        ['e2e as shipped: attempts p50', b.attempts, a.attempts],
        ['e2e as shipped: readBarcodes mean ms', b.readMs, a.readMs],
        ['owner carton hit (fields / identity / both)', b.carton, a.carton],
        ['owner bag hit (fields / identity / both)', b.bag, a.bag],
      ]), '');
  }
  out.push(...renderTables(results, 2));
  out.push('## Findings', '');
  const fp = path.join(here, 'FINDINGS.md');
  out.push(existsSync(fp) ? readFileSync(fp, 'utf8').trim() : '_Not written yet (`dev/scan-bench/FINDINGS.md`)._', '');
  if (before) {
    out.push('## Before (6d09cb2)', '',
      'The slice-1 results, regenerated from `results-before.json` (the run with `tem_scan.js` asking for `facingMode` only). Row ids there: `a` = 1920x1080 file, `b` = the 640x480 the unconstrained request was granted.', '',
      ...renderTables(before, 3));
  }
  return out.join('\n');
}
