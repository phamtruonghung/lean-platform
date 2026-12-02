// Runs inside the headless page (served at /__bench/page.mjs, exposed as window.B).
// Nothing here edits tem_scan.js; it either reproduces its module load (decode) or
// loads the real file and observes it from outside (e2e).
import * as H from '/__bench/halves.mjs';

const now = () => performance.now();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const WASM_SRC = 'vendor/zxing-wasm/zxing_reader.wasm';
const SCRIPT_SRC = 'vendor/zxing-wasm/zxing_reader.js';

// --- decode section ----------------------------------------------------------

let zx = null;
// Same as tem_scan.js loadModule(): script tag, then prepareZXingModule with the
// locateFile override and fireImmediately.
export async function loadZx() {
  if (zx) return zx;
  const t0 = now();
  await new Promise((resolve, reject) => {
    const s = document.createElement('script');
    s.src = SCRIPT_SRC;
    s.async = true;
    s.onload = () => (window.ZXingWASM ? resolve() : reject(new Error('no ZXingWASM')));
    s.onerror = () => reject(new Error('zxing_reader.js did not load'));
    document.head.appendChild(s);
  });
  await window.ZXingWASM.prepareZXingModule({
    overrides: { locateFile: (p) => (/\.wasm$/.test(p) ? WASM_SRC : p) },
    fireImmediately: true,
  });
  zx = window.ZXingWASM;
  return now() - t0;
}

const images = new Map();
async function image(url) {
  if (!images.has(url)) {
    const img = new Image();
    img.src = url;
    await img.decode();
    images.set(url, img);
  }
  return images.get(url);
}

export function selfCheck() { H.selfCheck(); return true; }

// One cell of the decode matrix: n timed calls after `warmups` untimed ones.
// Canvas width = min(width, naturalWidth) (tem_scan.js: min(MAX_WIDTH, videoWidth)),
// height keeps the aspect ratio. Only hit flags leave the page, never payload text.
export async function decodeCell({ url, width, options, n, warmups }) {
  await loadZx();
  const img = await image(url);
  const w = Math.min(width, img.naturalWidth);
  const h = Math.round((img.naturalHeight * w) / img.naturalWidth);
  const canvas = document.createElement('canvas');
  canvas.width = w; canvas.height = h;
  const ctx = canvas.getContext('2d', { willReadFrequently: true });
  const prep = [], read = [];
  let fields = 0, identity = 0, both = 0, idDm = 0, idSerial = 0, symbols = 0;
  for (let i = 0; i < warmups + n; i++) {
    const a = now();
    ctx.drawImage(img, 0, 0, w, h);
    const frame = ctx.getImageData(0, 0, w, h);
    const b = now();
    const results = await window.ZXingWASM.readBarcodes(frame, options);
    const c = now();
    if (i < warmups) continue;
    prep.push(b - a); read.push(c - b);
    const texts = [];
    for (const r of results) if (r && r.text && !texts.includes(r.text)) texts.push(r.text);
    symbols += results.length;
    const f = H.frameHalves(texts);
    if (f.fields) fields++;
    if (f.identity) identity++;
    if (f.both) both++;
    if (f.idDm) idDm++;
    if (f.idSerial) idSerial++;
  }
  return { canvasW: w, canvasH: h, naturalW: img.naturalWidth, naturalH: img.naturalHeight,
           prep, read, n, fields, identity, both, idDm, idSerial, symbolsMean: symbols / n };
}

// --- camera section ------------------------------------------------------------

export async function cameraProbe(video) {
  const out = {};
  let stream = null;
  try {
    const t0 = now();
    stream = await navigator.mediaDevices.getUserMedia({ audio: false, video });
    out.getUserMediaMs = now() - t0;
    const v = document.createElement('video');
    v.muted = true; v.setAttribute('playsinline', ''); v.autoplay = true;
    document.body.appendChild(v);
    const meta = new Promise((r) => v.addEventListener('loadedmetadata', r, { once: true }));
    v.srcObject = stream;
    await Promise.race([meta, sleep(5000)]);
    out.videoWidth = v.videoWidth; out.videoHeight = v.videoHeight;
    const track = stream.getVideoTracks()[0];
    out.settings = track.getSettings();
    out.capabilities = track.getCapabilities ? track.getCapabilities() : null;
    out.trackLabel = track.label;
    v.remove();
  } catch (e) {
    out.error = String(e && e.name ? e.name + ': ' + e.message : e);
  } finally {
    if (stream) stream.getTracks().forEach((t) => t.stop());
  }
  return out;
}

// --- e2e section ---------------------------------------------------------------

function loadScript(src) {
  return new Promise((resolve, reject) => {
    const s = document.createElement('script');
    s.src = src; s.onload = resolve; s.onerror = () => reject(new Error(src + ' did not load'));
    document.head.appendChild(s);
  });
}

// Harness-side observation of tem_scan.js, without editing it: wrap document.head.appendChild
// so the zxing_reader.js <script>'s onload (set by tem_scan.js before appending) first swaps
// window.ZXingWASM for a Proxy whose prepareZXingModule / readBarcodes are timed pass-throughs.
function installHooks(rec) {
  const origAppend = document.head.appendChild.bind(document.head);
  document.head.appendChild = function (node) {
    if (node && node.tagName === 'SCRIPT' && /zxing_reader\.js/.test(node.src)) {
      const orig = node.onload;
      node.onload = function (ev) {
        rec.scriptLoaded = now();
        if (window.ZXingWASM && !window.ZXingWASM.__bench) {
          const real = window.ZXingWASM;
          window.ZXingWASM = new Proxy(real, {
            get(t, k) {
              if (k === '__bench') return true;
              if (k === 'prepareZXingModule') {
                return (...a) => {
                  rec.prepStart = now();
                  return t.prepareZXingModule(...a).then((r) => { rec.prepDone = now(); return r; });
                };
              }
              if (k === 'readBarcodes') {
                return (...a) => {
                  const start = now();
                  return t.readBarcodes(...a).then((r) => { rec.reads.push({ start, dur: now() - start }); return r; });
                };
              }
              return t[k];
            },
          });
        }
        return orig && orig.call(this, ev);
      };
    }
    return origAppend(node);
  };
}

function shimGetUserMedia(ideal) {
  const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
  navigator.mediaDevices.getUserMedia = (c) => {
    const video = Object.assign({}, c.video, { width: { ideal: ideal.width } });
    if (ideal.height) video.height = { ideal: ideal.height };
    return real(Object.assign({}, c, { video }));
  };
}

// One scan, as the Dart driver does it: open(), Timer.periodic(250 ms) -> _attempt()
// (skipped while _busy), decode(), non-empty payloads -> _collect, stop when complete.
export async function e2e({ warm, shim, timeoutMs }) {
  const rec = { reads: [] };
  installHooks(rec);
  if (shim) shimGetUserMedia(shim);
  await loadScript('vendor/zxing-wasm/tem_scan.js');
  const host = document.createElement('div');
  host.style.cssText = 'width:640px;height:360px';
  document.body.appendChild(host);
  const T = window.leanTemScan;
  if (warm) {
    await T.open(host);
    while (rec.prepDone === undefined) await sleep(10);
    await sleep(300);
    T.close();
    rec.reads.length = 0;
    delete rec.scriptLoaded; delete rec.prepStart; delete rec.prepDone;
  }
  const collector = H.newCollector();
  const stats = { attempts: 0, skippedBusy: 0, empty: 0, nonEmpty: 0 };
  let busy = false, done = null, firstReady = null, firstVideoW = null;
  const finished = new Promise((r) => { done = r; });
  const t0 = now();
  const opened = await T.open(host);
  const tOpened = now() - t0;
  if (!opened.ok) { return { error: 'open failed: ' + opened.code }; }
  const poll = setInterval(() => {
    const v = host.querySelector('video');
    if (v && firstReady === null && v.readyState >= 2 && v.videoWidth) { firstReady = now() - t0; firstVideoW = v.videoWidth; }
  }, 2);
  let tComplete = null;
  const tick = async () => {
    if (busy || tComplete !== null) { if (busy) stats.skippedBusy++; return; }
    busy = true; stats.attempts++;
    try {
      const payloads = await T.decode();
      if (payloads.length === 0) stats.empty++;
      else {
        stats.nonEmpty++;
        if (collector.add(payloads)) { tComplete = now() - t0; done('complete'); }
      }
    } finally { busy = false; }
  };
  const timer = setInterval(tick, 250);
  const outcome = await Promise.race([finished, sleep(timeoutMs).then(() => 'timeout')]);
  clearInterval(timer); clearInterval(poll);
  const video = host.querySelector('video');
  const out = {
    outcome, warm: !!warm, openResolvedMs: tOpened,
    completeMs: tComplete,
    cameraReadyMs: firstReady,
    scriptLoadedMs: rec.scriptLoaded === undefined ? null : rec.scriptLoaded - t0,
    prepStartMs: rec.prepStart === undefined ? null : rec.prepStart - t0,
    moduleReadyMs: rec.prepDone === undefined ? null : rec.prepDone - t0,
    firstReadStartMs: rec.reads.length ? rec.reads[0].start - t0 : null,
    readCount: rec.reads.length,
    readMsMean: rec.reads.length ? rec.reads.reduce((a, r) => a + r.dur, 0) / rec.reads.length : null,
    ...stats,
    videoWidth: video ? video.videoWidth : firstVideoW,
    videoHeight: video ? video.videoHeight : null,
    canvasWidth: video && video.videoWidth ? Math.min(1280, video.videoWidth) : null,
    keptCodes: collector.codes.length,
  };
  T.close();
  return out;
}
