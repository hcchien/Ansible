// Server-only PNG pipeline. Do not import this module from browser bundles.
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { Worker } from 'node:worker_threads';

let assetVersion;
function getAssetVersion() {
  if (!assetVersion) {
    const hash = createHash('sha256').update('resvg-wasm-2.6.2');
    for (const name of ['NotoSansTC-Regular.otf', 'NotoSansTC-Bold.otf']) {
      hash.update(readFileSync(new URL('../og-assets/' + name, import.meta.url)));
    }
    assetVersion = hash.digest('hex');
  }
  return assetVersion;
}

export function ogImageVersion(svg) {
  return createHash('sha256').update(getAssetVersion()).update('\0').update(svg).digest('hex').slice(0, 24);
}

export class OgRenderBusyError extends Error {
  constructor() {
    super('OG image renderer is busy');
    this.status = 503;
  }
}

function createWorkerRenderer() {
  let worker = null;
  let nextId = 0;
  let active = null;

  function fail(w, error) {
    if (worker !== w) return;
    worker = null;
    if (active) {
      const job = active;
      active = null;
      clearTimeout(job.timer);
      job.reject(error);
    }
    w.terminate().catch(() => {});
  }

  return (svg) => new Promise((resolve, reject) => {
    if (!worker) {
      const w = new Worker(new URL('./og_png_worker.mjs', import.meta.url));
      worker = w;
      w.on('message', (message) => {
        if (worker !== w || !active || active.id !== message.id) return;
        const job = active;
        active = null;
        clearTimeout(job.timer);
        w.unref();
        if (message.error) {
          // Restart after a rendering failure so a damaged WASM instance is not reused.
          fail(w, new Error(message.error));
          job.reject(new Error(message.error));
        } else {
          job.resolve(Buffer.from(message.png));
        }
      });
      w.on('error', (error) => fail(w, error));
      w.on('exit', (code) => fail(w, new Error('OG renderer exited with code ' + code)));
    }
    const w = worker;
    const id = ++nextId;
    const timer = setTimeout(() => fail(w, new Error('OG image rendering timed out')), 15000);
    active = { id, resolve, reject, timer };
    w.ref();
    w.postMessage({ id, svg });
  });
}

export function createOgPngCache({
  render = createWorkerRenderer(),
  maxEntries = 200,
  maxBytes = 32 * 1024 * 1024,
  maxPending = 32,
  burst = 40,
  refillPerSecond = 10,
  now = Date.now,
  versionOf = ogImageVersion,
} = {}) {
  const cache = new Map();
  const pending = new Map();
  let bytes = 0;
  let tail = Promise.resolve();
  let tokens = burst;
  let updated = now();

  function get(svg) {
    const key = versionOf(svg);
    if (cache.has(key)) {
      const png = cache.get(key);
      cache.delete(key);
      cache.set(key, png);
      return Promise.resolve(png);
    }
    if (pending.has(key)) return pending.get(key);

    const time = now();
    tokens = Math.min(burst, tokens + Math.max(0, time - updated) * refillPerSecond / 1000);
    updated = time;
    if (pending.size >= maxPending || tokens < 1) return Promise.reject(new OgRenderBusyError());
    tokens -= 1;

    const job = tail.then(() => render(svg)).then((png) => {
      png = Buffer.from(png);
      if (maxEntries > 0 && png.length <= maxBytes) {
        while (cache.size && (cache.size >= maxEntries || bytes + png.length > maxBytes)) {
          const oldest = cache.keys().next().value;
          bytes -= cache.get(oldest).length;
          cache.delete(oldest);
        }
        cache.set(key, png);
        bytes += png.length;
      }
      return png;
    }).finally(() => pending.delete(key));
    pending.set(key, job);
    tail = job.catch(() => {});
    return job;
  }

  return {
    get,
    stats: () => ({ entries: cache.size, bytes, pending: pending.size }),
  };
}

const shared = createOgPngCache();
export const renderOgPng = (svg) => shared.get(svg);
