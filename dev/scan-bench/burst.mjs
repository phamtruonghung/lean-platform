// The burst section: type a 60-character tem half into the REAL ScannerTemSessionDialog the way
// a USB/BT HID-wedge reader does, and time every stage. The page is the bench-only Flutter web
// entry frontend/tool/scan_bench/burst_main.dart (built by build-burst.sh); it records, with the
// page's own clock, the DOM keydowns, the DOM input events, every change of the field's
// TextEditingController, and the fake submit. See README.md, "4. burst".
import { readPair, normalize } from './halves.mjs';

export const HALF_LEN = 60;

// --- the payload ------------------------------------------------------------------------
// The long half is a fields half (`*product*lot*qty*...*`): LabelScan.parse reads the first three
// fields and ignores the rest, so it can be padded legitimately to exactly 60 characters. The other
// half is the printed `S<serial>` identity, as short as the real one (S + 8 digits).
const LONG_HEAD = '*PLAS8NN010*0949-62995*100*PC*09*';
const FILLER = 'K1A2B3C4D5E6F7G8H9J0LMNPQR*'; // 27 chars, no repeated character until the last `*`
export const LONG_HALF = LONG_HEAD + FILLER;

export function freshPair() {
  const serial = 'S' + String(10000000 + Math.floor(Math.random() * 89999999));
  return { long: LONG_HALF, short: serial };
}

export function selfCheckBurst() {
  const fail = (m) => { throw new Error('burst.mjs self-check failed: ' + m); };
  if (LONG_HALF.length !== HALF_LEN) fail('long half is ' + LONG_HALF.length + ' chars');
  if (normalize(LONG_HALF) !== LONG_HALF) fail('normalize changes the long half');
  const p = readPair([LONG_HALF, freshPair().short]);
  if (!p.isComplete || p.fields.productCode !== 'PLAS8NN010' || p.fields.quantity !== '100') fail('pair does not parse');
}

// --- key events ---------------------------------------------------------------------------
const PUNCT = { '-': ['Minus', 189, false, '-'], '.': ['Period', 190, false, '.'], '/': ['Slash', 191, false, '/'], '*': ['Digit8', 56, true, '8'],
  '_': ['Minus', 189, true, '-'], ':': ['Semicolon', 186, true, ';'], ' ': ['Space', 32, false, ' '], '=': ['Equal', 187, false, '='] };

// [keyDown, keyUp] CDP params for one character; '\r' is Enter.
export function keyEvents(ch) {
  if (ch === '\r') {
    const base = { key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13, nativeVirtualKeyCode: 13, modifiers: 0 };
    return [{ type: 'keyDown', ...base, text: '\r', unmodifiedText: '\r' }, { type: 'keyUp', ...base }];
  }
  let code, vk, shift, unmod = ch;
  if (/[A-Z]/.test(ch)) { code = 'Key' + ch; vk = ch.charCodeAt(0); shift = true; unmod = ch.toLowerCase(); }
  else if (/[a-z]/.test(ch)) { code = 'Key' + ch.toUpperCase(); vk = ch.toUpperCase().charCodeAt(0); shift = false; }
  else if (/[0-9]/.test(ch)) { code = 'Digit' + ch; vk = ch.charCodeAt(0); shift = false; }
  else if (PUNCT[ch]) [code, vk, shift, unmod] = PUNCT[ch];
  else throw new Error('no key mapping for ' + JSON.stringify(ch));
  const base = { key: ch, code, windowsVirtualKeyCode: vk, nativeVirtualKeyCode: vk, modifiers: shift ? 8 : 0 };
  return [{ type: 'keyDown', ...base, text: ch, unmodifiedText: unmod }, { type: 'keyUp', ...base }];
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function sleepUntil(target) {
  for (;;) {
    const d = target - performance.now();
    if (d <= 0) return;
    if (d > 1.5) await sleep(d - 1); else while (performance.now() < target); // last 1.5 ms spun: timers are 1 ms coarse
  }
}

// Types `text` + Enter. gapMs = 0: every command is written without waiting for any answer (CDP runs a
// session's commands in order), then all answers are awaited. gapMs > 0: each key is written at its
// scheduled time (absolute schedule, so a late key does not push the next ones), answers awaited at
// the end. Awaiting each command would cost ~20 ms a key and make 0 ms impossible.
export async function typeKeys(page, text, gapMs) {
  const pending = [];
  const t0 = performance.now();
  const chars = [...text, '\r'];
  for (let i = 0; i < chars.length; i++) {
    if (gapMs > 0 && i > 0) await sleepUntil(t0 + i * gapMs);
    for (const ev of keyEvents(chars[i])) pending.push(page.send('Input.dispatchKeyEvent', ev));
  }
  await Promise.all(pending);
}

async function waitFor(page, expr, timeoutMs) {
  const end = performance.now() + timeoutMs;
  while (performance.now() < end) {
    if (await page.eval(expr)) return true;
    await sleep(25);
  }
  return false;
}

// --- measuring ------------------------------------------------------------------------------
const SNAPSHOT = 'JSON.parse(JSON.stringify({textEvents: __burst.textEvents, domKeydowns: __burst.domKeydowns, domInputs: __burst.domInputs, submits: __burst.submits, loaf: window.__benchLoaf || []}))';
const r1 = (x) => Math.round(x * 10) / 10;
const counts = (s) => { const m = new Map(); for (const c of s) m.set(c, (m.get(c) || 0) + 1); return m; };

// One run's numbers from the page's arrays. All times in ms from the first domKeydown of the long half.
export function analyse(snap, pair, gapMs) {
  const { textEvents: te, domKeydowns: kd, domInputs: di, submits: sb } = snap;
  const payload = pair.long, n = payload.length;
  const t0 = kd.length ? kd[0].t : null;
  const rel = (t) => (t === undefined || t === null || t0 === null ? null : r1(t - t0));
  const run = { gapsMs: [], delivered: 0, exact: false, domExact: false, lost: 0, dup: 0, reordered: false, finalText: '', textEvents: te.length,
    firstMs: null, lastMs: null, commitMs: null, submitMs: null, submitAfterHalf2Ms: null, gapMeanMs: null, submitCodes: null, kdToInput: [], inputToText: [], kdToText: [] };
  const longKeys = kd.slice(0, n + 1);
  for (let i = 1; i < longKeys.length; i++) run.gapsMs.push(r1(longKeys[i].t - longKeys[i - 1].t));
  if (longKeys.length > 1) run.gapMeanMs = r1((longKeys[longKeys.length - 1].t - longKeys[0].t) / (longKeys.length - 1));
  const first = te.find((e) => e.text !== '');
  run.firstMs = rel(first?.t);
  const full = te.find((e) => e.text === payload);
  run.lastMs = rel(full?.t);
  const commitIdx = te.findIndex((e) => e.text === '');
  run.commitMs = rel(commitIdx >= 0 ? te[commitIdx].t : undefined);
  const final = commitIdx > 0 ? te[commitIdx - 1].text : (te.length ? te[te.length - 1].text : '');
  run.finalText = final;
  run.delivered = final.length;
  run.exact = final === payload;
  const cp = counts(payload), cf = counts(final);
  for (const [c, k] of cp) run.lost += Math.max(0, k - (cf.get(c) || 0));
  for (const [c, k] of cf) run.dup += Math.max(0, k - (cp.get(c) || 0));
  run.reordered = run.lost === 0 && run.dup === 0 && !run.exact;
  // The DOM's own value just before the commit cleared the field.
  const commitT = commitIdx >= 0 ? te[commitIdx].t : Infinity;
  const domBefore = di.filter((e) => e.t <= commitT);
  run.domExact = domBefore.length > 0 && domBefore[domBefore.length - 1].value === payload;
  // Render work per burst: controller writes of the long half (non-empty values before its commit) and the
  // DOM input events of the hidden field in the same span (0 = the characters never entered it).
  run.writes = te.filter((e) => e.text !== '' && e.t <= commitT).length;
  run.domInputsInBurst = domBefore.length;
  // Per-char stages, matched by prefix: prefix k = the first k chars of the payload.
  for (let k = 1; k <= n; k++) {
    const prefix = payload.slice(0, k);
    const kdT = kd[k - 1]?.t;
    const inE = di.find((e) => e.value === prefix);
    const teE = te.find((e) => e.text === prefix);
    if (kdT !== undefined && inE) run.kdToInput.push(r1(inE.t - kdT));
    if (inE && teE) run.inputToText.push(r1(teE.t - inE.t));
    if (kdT !== undefined && teE) run.kdToText.push(r1(teE.t - kdT));
  }
  // Long (>= 50 ms) frames that started between the first key and the commit of the long half.
  const lf = (snap.loaf || []).filter((f) => t0 !== null && f.s >= t0 - 1 && f.s <= (commitT === Infinity ? Infinity : commitT));
  run.longFrames = lf.length;
  run.longFrameMs = lf.map((f) => Math.round(f.d));
  run.longFrameRenderStartMs = lf.map((f) => Math.round(f.r)); // where the frame's rendering step began, from its start
  if (sb.length) {
    run.submitMs = rel(sb[0].t);
    run.submitCodes = sb[0].codes.length;
    // From the first keydown of the second half (n chars + Enter come first): the short half's own burst plus its commit.
    if (kd[n + 1]) run.submitAfterHalf2Ms = r1(sb[0].t - kd[n + 1].t);
  }
  return run;
}

// A passive observer (page side, installed by the harness, not by the app): the page's long animation
// frames (>= 50 ms), to tell "the app is slow per key" from "the page was busy rendering a frame".
export const PROBE = `(() => { window.__benchLoaf = [];
  try { new PerformanceObserver((l) => { for (const e of l.getEntries()) window.__benchLoaf.push({ s: e.startTime, d: e.duration, bd: e.blockingDuration, r: e.renderStart - e.startTime }); })
    .observe({ type: 'long-animation-frame', buffered: false }); return true; } catch (e) { return String(e); } })()`;

// --- driver -----------------------------------------------------------------------------------
async function freshSession(page) {
  await page.eval('__burst.burstReset()');
  await sleep(700);
  if (!(await waitFor(page, '__burst.ready()', 10000))) throw new Error('burst dialog not ready after reset');
  await page.eval('__burst.clear(); window.__benchLoaf.length = 0');
}

// One pair at one interval. Half 1 (the 60-char one) is typed; once the field has committed it
// (the controller's '' clear) and 200 ms have passed (the operator moving the reader), half 2.
export async function oneRun(page, gapMs, { commitWaitMs = 6000 } = {}) {
  const pair = freshPair();
  await freshSession(page);
  await typeKeys(page, pair.long, gapMs);
  const committed = await waitFor(page, "__burst.textEvents.some(e => e.text === '')", commitWaitMs);
  await sleep(200);
  await typeKeys(page, pair.short, gapMs);
  await waitFor(page, '__burst.submits.length > 0', committed ? commitWaitMs : 1500);
  await sleep(100);
  const snap = await page.eval(SNAPSHOT);
  return analyse(snap, pair, gapMs);
}

export async function runInterval(page, gapMs, runs, warmups, log) {
  const probe = await page.eval(PROBE);
  if (probe !== true) log('burst: long-animation-frame observer unavailable: ' + probe);
  for (let i = 0; i < warmups; i++) await oneRun(page, gapMs);
  const out = [];
  for (let i = 0; i < runs; i++) {
    const r = await oneRun(page, gapMs);
    out.push(r);
    log(`burst ${gapMs} ms run ${i + 1}/${runs}: ${r.delivered}/${HALF_LEN} exact=${r.exact} lost=${r.lost} dup=${r.dup} reord=${r.reordered}` +
      ` first=${r.firstMs} last=${r.lastMs} commit=${r.commitMs} submit=${r.submitMs} gap p50=${[...r.gapsMs].sort((a, b) => a - b)[r.gapsMs.length >> 1]}`);
  }
  return out;
}
