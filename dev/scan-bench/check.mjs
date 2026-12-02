#!/usr/bin/env node
// Pins the camera-resolution fix in tem_scan.js. `node dev/scan-bench/check.mjs`; exit 1 on failure.
//
//  1. Plain Chrome fake device (no capture file; it honours constraints, file-backed capture does
//     not): leanTemScan.open() must end up with a video at least 1280 wide, and the canvas
//     tem_scan.js draws into must be 1280 wide. The canvas width is observed, not computed: the
//     harness spies on CanvasRenderingContext2D.prototype.getImageData, which decode() calls with
//     the canvas's width.
//  2. A camera that can only give 640x480 (a 640x480 y4m: the file's size is what it delivers,
//     whatever is asked for): open() must still resolve {ok: true} (the request is ideal-only), the
//     video is 640 wide and the canvas 640.
import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { startServer, launchChrome } from './lib.mjs';

const FAKE = ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'];
const PROBE = `(async () => {
  const widths = [];
  const real = CanvasRenderingContext2D.prototype.getImageData;
  CanvasRenderingContext2D.prototype.getImageData = function (x, y, w, h) { widths.push(w); return real.call(this, x, y, w, h); };
  await new Promise((res, rej) => {
    const s = document.createElement('script');
    s.src = 'vendor/zxing-wasm/tem_scan.js'; s.onload = res; s.onerror = () => rej(new Error('tem_scan.js did not load'));
    document.head.appendChild(s);
  });
  const host = document.createElement('div');
  document.body.appendChild(host);
  const opened = await window.leanTemScan.open(host);
  const video = host.querySelector('video');
  const t0 = performance.now();
  while (video && !(video.readyState >= 2 && video.videoWidth) && performance.now() - t0 < 15000) await new Promise((r) => setTimeout(r, 20));
  await window.leanTemScan.decode();
  const out = { opened, videoWidth: video ? video.videoWidth : 0, videoHeight: video ? video.videoHeight : 0, canvasWidth: widths.length ? widths[widths.length - 1] : null };
  window.leanTemScan.close();
  return out;
})()`;

let failed = 0;
const check = (ok, text) => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${text}`); if (!ok) failed++; };

async function probe(srv, args) {
  const chrome = await launchChrome(args);
  try {
    const page = await chrome.newPage(srv.origin + '/bench.html');
    await page.waitReady();
    return await page.eval(PROBE, 60000);
  } finally { await chrome.close(); }
}

const srv = await startServer();
const tmp = mkdtempSync(path.join(tmpdir(), 'scan-check-'));
try {
  const a = await probe(srv, FAKE);
  console.log(`      plain fake device: open ${JSON.stringify(a.opened)}, video ${a.videoWidth}x${a.videoHeight}, canvas ${a.canvasWidth}`);
  check(a.opened.ok === true, 'open() resolves {ok: true} on the plain fake device');
  check(a.videoWidth >= 1280, `video is at least 1280 wide (got ${a.videoWidth})`);
  check(a.canvasWidth === 1280, `tem_scan.js draws into a 1280-wide canvas (observed ${a.canvasWidth})`);

  const y4m = path.join(tmp, 'vga.y4m');
  execFileSync('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'lavfi', '-i', 'color=c=gray:s=640x480:r=10', '-t', '1', '-pix_fmt', 'yuv420p', '-f', 'yuv4mpegpipe', y4m]);
  const b = await probe(srv, [...FAKE, `--use-file-for-fake-video-capture=${y4m}`]);
  console.log(`      640x480-only camera: open ${JSON.stringify(b.opened)}, video ${b.videoWidth}x${b.videoHeight}, canvas ${b.canvasWidth}`);
  check(b.opened.ok === true, 'open() still resolves {ok: true} when the camera cannot do 1920x1080');
  check(b.videoWidth === 640, `video is 640 wide (got ${b.videoWidth})`);
  check(b.canvasWidth === 640, `canvas is 640 wide (observed ${b.canvasWidth})`);
} catch (e) {
  console.log('FAIL  check crashed: ' + (e && e.stack || e));
  failed++;
} finally {
  rmSync(tmp, { recursive: true, force: true });
  await srv.close();
}
console.log(failed ? `${failed} check(s) failed` : 'all checks passed');
process.exit(failed ? 1 : 0);
