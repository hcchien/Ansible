// Run from the frontend directory after npm run build, with local Chrome installed.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { once } from 'node:events';
import { createServer } from 'node:http';

const { chromium } = createRequire(import.meta.url)('playwright-core');
process.env.NODE_ENV = 'production';
const browser = await chromium.launch({ channel: 'chrome' });
let exploreReads = 0;
let delay = 0;
let lastExplore;
const api = createServer((req, res) => {
  if (req.url.startsWith('/api/v1/explore?')) {
    exploreReads++;
    lastExplore = new URL(req.url, 'http://localhost').searchParams;
  }
  const guest = ['/api/v3/auth/me', '/api/v1/web-sessions/me'].includes(req.url);
  const items = req.url.startsWith('/api/v1/explore?') ? [{
    visibility: 'public', sig_verified: true, entity_type: 'thread', entity_id: 't1', board_id: 'b1', author_did: 'did:elix:example',
    payload: { title: 'Benchmark content', body: 'Benchmark content', board_id: 'b1' },
  }] : [];
  res.writeHead(guest ? 401 : 200, { 'content-type': 'application/json' });
  const send = () => res.end(JSON.stringify({
    boards: [], items, ...(items.length && !lastExplore.has('cursor') ? {has_more: true, next_cursor: 41} : {}),
  }));
  if (items.length && delay) setTimeout(send, delay);
  else send();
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
      if (root === './dist') {
        const page = await browser.newPage();
        page.setDefaultTimeout(8000);
        delay = 600;
        exploreReads = 0;
        await page.goto('http://127.0.0.1:5173/');
        await page.locator('[data-feed-id]').first().waitFor();
        assert.equal(exploreReads, 1);
        assert.equal(lastExplore.get('limit'), '10');
        delay = 0;
        await Promise.all([
          page.waitForResponse(r => r.url().includes('/api/v1/explore?') && r.url().includes('cursor=41')),
          page.locator('.feed-pagination a[href*="cursor=41"]').first().click(),
        ]);
        assert.equal(exploreReads, 2);
        assert.equal(lastExplore.get('limit'), '50');
        delay = 2300;
        exploreReads = 0;
        await page.goto('http://127.0.0.1:5173/');
        const retry = page.locator('.home-timeline [data-action="retry-current-page"]');
        await retry.waitFor();
        assert.equal(exploreReads, 1);
        delay = 0;
        await retry.click();
        await page.locator('[data-feed-id]').first().waitFor();
        assert.equal(exploreReads, 2);
        await page.close();
        console.log('ok - late SSR, cursor pagination, timeout and explicit retry');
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
