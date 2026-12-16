// Compare two source/build directories using the same local fixture.
// node benchmark-home-burst.mjs BASELINE_DIR CANDIDATE_DIR
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const inputs = process.argv.slice(2);
assert.equal(inputs.length, 2, 'pass baseline and candidate frontend directories');
const listen = async server => {
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  return 'http://127.0.0.1:' + server.address().port;
};
const percentile = (values, p) => Math.round(values.toSorted((a, b) => a - b)[Math.ceil(p * values.length) - 1]);
const payload = JSON.stringify({ items: [{
  entity_type: 'thread', entity_id: 'fixture', author_did: 'did:elix:fixture', visibility: 'public',
  sig_verified: true, payload: { title: 'Fixture post', body: 'Fixture post' },
}] });
const concurrency = 24;
const slots = 4;
const serviceMs = 120;
let reads = 0;
let inFlight = 0;
const queue = [];
function pump() {
  while (queue.length && inFlight < slots) {
    const res = queue.shift();
    inFlight++;
    setTimeout(() => {
      res.end(payload);
      inFlight--;
      pump();
    }, serviceMs);
  }
}
const core = createServer((_req, res) => { reads++; queue.push(res); pump(); });
const upstream = await listen(core);
const webs = [];
try {
  for (const dir of inputs) {
    const root = resolve(dir);
    const { createFrontendServer } = await import(pathToFileURL(resolve(root, 'server.mjs')));
    const server = createFrontendServer({ rootDir: root, appViewBaseUrl: upstream, logger: null });
    webs.push({ server, url: await listen(server), samples: [] });
  }
  for (let run = -1; run < 5; run++) {
    for (const target of run % 2 === 1 ? webs.toReversed() : webs) {
      reads = 0;
      const start = performance.now();
      const samples = await Promise.all(Array.from({ length: concurrency }, async () => {
        const response = await fetch(target.url, { headers: { accept: 'text/html' } });
        assert.equal(response.status, 200);
        assert.match(await response.text(), /elix-home-data[\s\S]*Fixture post/);
        return performance.now() - start;
      }));
      if (run >= 0) target.samples.push({ p95Ms: percentile(samples, 0.95), reads });
    }
  }
  const result = webs.map(({ samples }, i) => ({
    variant: i === 0 ? 'baseline' : 'candidate',
    p95MsMedian: percentile(samples.map(s => s.p95Ms), 0.5),
    readsPerBurst: percentile(samples.map(s => s.reads), 0.5),
    samples,
  }));
  console.log(JSON.stringify({ concurrency, slots, serviceMs, result }, null, 2));
} finally {
  for (const { server } of webs) { server.closeAllConnections(); server.close(); }
  core.closeAllConnections();
  core.close();
}
