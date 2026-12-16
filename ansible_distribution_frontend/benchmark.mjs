// Run from the frontend directory after npm run build, with local Chrome installed.
import { createRequire } from 'node:module';
import { once } from 'node:events';
import { createServer } from 'node:http';

const { chromium } = createRequire(import.meta.url)('playwright-core');
process.env.NODE_ENV = 'production';
const browser = await chromium.launch({ channel: 'chrome' });
let exploreReads = 0;
const api = createServer((req, res) => {
  if (req.url.startsWith('/api/v1/explore?')) exploreReads++;
  const guest = ['/api/v3/auth/me', '/api/v1/web-sessions/me'].includes(req.url);
  const items = req.url.startsWith('/api/v1/explore?') ? [{
    visibility: 'public', sig_verified: true, entity_type: 'thread', entity_id: 't1', board_id: 'b1', author_did: 'did:elix:example',
    payload: { title: 'Benchmark content', body: 'Benchmark content', board_id: 'b1' },
  }] : [];
  res.writeHead(guest ? 401 : 200, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ boards: [], items }));
}).listen(0, '127.0.0.1');

try {
  await once(api, 'listening');
  const url = 'http://127.0.0.1:' + api.address().port;
  for (const root of ['.', './dist']) {
    const { createFrontendServer } = await import(root + '/server.mjs');
    // The local runtime selects same-origin proxy mode for this specific port pair.
    const server = createFrontendServer({
      relayBaseUrl: url, appViewBaseUrl: url, publicRelayOrigin: 'http://127.0.0.1:4001', logger: null,
    }).listen(5173, '127.0.0.1');
    await once(server, 'listening');
    const samples = { cold: [], repeat: [] };
    try {
      for (let i = 0; i < 5; i++) {
        const page = await browser.newPage();
        const client = await page.context().newCDPSession(page);
        await client.send('Network.enable');
        await client.send('Network.emulateNetworkConditions', {
          offline: false, latency: 80, downloadThroughput: 500000, uploadThroughput: 250000,
        });
        for (const series of Object.values(samples)) {
          exploreReads = 0;
          await page.goto('http://127.0.0.1:5173/', { waitUntil: 'commit' });
          await page.waitForFunction(() => document.body?.innerText.includes('Benchmark content'));
          const firstPostMs = await page.evaluate(() => Math.round(performance.now()));
          await page.waitForFunction(() => !document.querySelector('[data-home-preview]') &&
            document.querySelector('[data-feed-id]')?.innerText.includes('Benchmark content'));
          const sample = await page.evaluate(() => {
            const entries = performance.getEntriesByType('resource');
            const sessionAndFeed = entries.map(r => new URL(r.name).pathname).filter(path =>
              ['/api/v3/auth/me', '/api/v1/web-sessions/me', '/api/v1/explore'].includes(path));
            const resources = entries
              .filter(r => /\.(css|mjs|js)(\?|$)/.test(r.name) && r.transferSize);
            return {
              clientReadyMs: Math.round(performance.now()), networkScriptsAndStyles: resources.length,
              sessionAndFeed,
              transferBytes: resources.reduce((sum, r) => sum + r.transferSize, 0),
            };
          });
          if (exploreReads !== 1) throw new Error('Unexpected explore calls: ' + exploreReads);
          series.push({ firstPostMs, ...sample, exploreReads });
        }
        await page.close();
      }
      for (const [visit, results] of Object.entries(samples)) {
        console.log(root, visit, results.sort((a, b) => a.firstPostMs - b.firstPostMs)[2]);
      }
    } finally {
      server.close();
    }
  }
} finally {
  api.close();
  await browser.close();
}
