// Static server + headless Chrome launcher + a tiny CDP client. No dependencies.
import http from 'node:http';
import { spawn } from 'node:child_process';
import { readFileSync, existsSync, mkdtempSync, rmSync, statSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const here = path.dirname(fileURLToPath(import.meta.url));
export const repo = path.resolve(here, '../..');
export const webRoot = path.join(repo, 'frontend/web');
// The Playwright headless shell that is installed (newest build), unless CHROME says otherwise.
const PLAYWRIGHT = '/root/.cache/ms-playwright';
const installedChrome = () => {
  const dirs = existsSync(PLAYWRIGHT) ? readdirSync(PLAYWRIGHT).filter((d) => d.startsWith('chromium_headless_shell-')).sort().reverse() : [];
  const bins = dirs.map((d) => path.join(PLAYWRIGHT, d, 'chrome-headless-shell-linux64/chrome-headless-shell')).filter(existsSync);
  return bins[0] || path.join(PLAYWRIGHT, 'chromium_headless_shell-1248/chrome-headless-shell-linux64/chrome-headless-shell');
};
export const CHROME = process.env.CHROME || installedChrome();
export const OWNER_PHOTOS = process.env.OWNER_PHOTOS || '/root/Downloads';
export const OWNER_FILES = ['IMG_7391.JPG', 'IMG_7392.JPG'];

const MIME = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.wasm': 'application/wasm', '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.JPG': 'image/jpeg',
  '.json': 'application/json', '.css': 'text/css', '.svg': 'image/svg+xml', '.ico': 'image/x-icon' };

const BENCH_HTML = `<!doctype html><meta charset="utf-8"><title>scan-bench</title>
<body><script type="module">
import * as B from '/__bench/page.mjs'; window.B = B; window.__benchReady = true;
</script></body>`;

function send(res, code, type, body) {
  res.writeHead(code, { 'Content-Type': type, 'Cache-Control': 'no-store' });
  res.end(body);
}
function serveFile(res, file) {
  if (!existsSync(file) || !statSync(file).isFile()) return send(res, 404, 'text/plain', 'not found');
  send(res, 200, MIME[path.extname(file)] || 'application/octet-stream', readFileSync(file));
}

// Serves: frontend/web at /, the bench page at /bench.html (from memory), harness modules at
// /__bench/, fixtures at /__fixtures/, and the two owner photos (by exact name, from
// OWNER_PHOTOS, never copied) at /__owner/.
export function startServer() {
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    const p = decodeURIComponent(url.pathname);
    if (p === '/bench.html') return send(res, 200, MIME['.html'], BENCH_HTML);
    if (p.startsWith('/__bench/')) {
      const name = p.slice('/__bench/'.length);
      if (!['page.mjs', 'halves.mjs'].includes(name)) return send(res, 404, 'text/plain', 'not found');
      return serveFile(res, path.join(here, name));
    }
    if (p.startsWith('/__fixtures/')) {
      const name = path.basename(p);
      return serveFile(res, path.join(here, 'fixtures', name));
    }
    if (p.startsWith('/__owner/')) {
      const name = path.basename(p);
      if (!OWNER_FILES.includes(name)) return send(res, 404, 'text/plain', 'not found');
      return serveFile(res, path.join(OWNER_PHOTOS, name));
    }
    const file = path.normalize(path.join(webRoot, p === '/' ? 'index.html' : p));
    if (!file.startsWith(webRoot + path.sep)) return send(res, 403, 'text/plain', 'forbidden');
    serveFile(res, file);
  });
  return new Promise((resolve) => server.listen(0, '127.0.0.1', () => {
    resolve({ server, port: server.address().port, origin: `http://127.0.0.1:${server.address().port}`,
      close: () => new Promise((r) => server.close(r)) });
  }));
}

// A plain static server for one directory (the burst section's Flutter web build).
export function startStaticServer(root) {
  const server = http.createServer((req, res) => {
    const p = decodeURIComponent(new URL(req.url, 'http://x').pathname);
    const file = path.normalize(path.join(root, p === '/' ? 'index.html' : p));
    if (!file.startsWith(root + path.sep)) return send(res, 403, 'text/plain', 'forbidden');
    serveFile(res, file);
  });
  return new Promise((resolve) => server.listen(0, '127.0.0.1', () => {
    resolve({ server, port: server.address().port, origin: `http://127.0.0.1:${server.address().port}`,
      close: () => new Promise((r) => server.close(r)) });
  }));
}

class Cdp {
  constructor(ws) {
    this.ws = ws; this.id = 0; this.pending = new Map();
    ws.addEventListener('message', (ev) => {
      const m = JSON.parse(ev.data);
      if (m.id && this.pending.has(m.id)) {
        const { resolve, reject } = this.pending.get(m.id); this.pending.delete(m.id);
        if (m.error) reject(new Error(`${m.error.message} ${m.error.data || ''}`)); else resolve(m.result);
      }
    });
  }
  send(method, params = {}, sessionId) {
    const id = ++this.id;
    this.ws.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
    return new Promise((resolve, reject) => this.pending.set(id, { resolve, reject }));
  }
}

// Launches Chrome with extra flags; returns {version, newPage(url), close()}.
export async function launchChrome(extraArgs = []) {
  const dir = mkdtempSync(path.join(tmpdir(), 'scan-bench-chrome-'));
  const args = ['--headless', '--no-sandbox', '--disable-gpu', '--remote-debugging-port=0', `--user-data-dir=${dir}`,
    '--no-first-run', '--no-default-browser-check', '--disable-dev-shm-usage',
    '--disable-background-timer-throttling', '--disable-renderer-backgrounding', '--disable-backgrounding-occluded-windows',
    '--autoplay-policy=no-user-gesture-required', ...extraArgs, 'about:blank'];
  const proc = spawn(CHROME, args, { stdio: ['ignore', 'ignore', 'pipe'] });
  let stderr = '';
  proc.stderr.on('data', (d) => { stderr += d; });
  const portFile = path.join(dir, 'DevToolsActivePort');
  let port = null;
  for (let i = 0; i < 200 && port === null; i++) {
    if (proc.exitCode !== null) throw new Error('chrome exited early: ' + stderr);
    if (existsSync(portFile)) { const l = readFileSync(portFile, 'utf8').split('\n'); if (l[0]) port = Number(l[0]); }
    if (port === null) await new Promise((r) => setTimeout(r, 50));
  }
  if (port === null) throw new Error('no DevToolsActivePort; stderr: ' + stderr);
  const version = await (await fetch(`http://127.0.0.1:${port}/json/version`)).json();
  const ws = new WebSocket(version.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { ws.addEventListener('open', resolve); ws.addEventListener('error', reject); });
  const cdp = new Cdp(ws);
  const api = {
    version: version.Browser,
    async newPage(url) {
      const { targetId } = await cdp.send('Target.createTarget', { url });
      const { sessionId } = await cdp.send('Target.attachToTarget', { targetId, flatten: true });
      const page = {
        targetId,
        send: (method, params = {}) => cdp.send(method, params, sessionId),
        async eval(expression, timeoutMs = 240000) {
          const call = cdp.send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true }, sessionId);
          let timer;
          const to = new Promise((_, rej) => { timer = setTimeout(() => rej(new Error('evaluate timeout: ' + expression.slice(0, 80))), timeoutMs); });
          const r = await Promise.race([call, to]).finally(() => clearTimeout(timer));
          if (r.exceptionDetails) throw new Error('page error: ' + (r.exceptionDetails.exception?.description || r.exceptionDetails.text));
          return r.result.value;
        },
        async waitReady() {
          for (let i = 0; i < 400; i++) {
            if (await page.eval('window.__benchReady === true')) return;
            await new Promise((r) => setTimeout(r, 25));
          }
          throw new Error('bench page did not become ready');
        },
        async close() { await cdp.send('Target.closeTarget', { targetId }).catch(() => {}); },
      };
      return page;
    },
    async close() {
      try { ws.close(); } catch {}
      proc.kill('SIGKILL');
      await new Promise((r) => proc.once('exit', r));
      rmSync(dir, { recursive: true, force: true });
    },
  };
  return api;
}
