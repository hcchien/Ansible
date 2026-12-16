import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createFrontendServer } from '../../ansible_distribution_frontend/server.mjs';
const { chromium } = createRequire(import.meta.url)('playwright-core');
const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true });
const server = createFrontendServer({ relayBaseUrl: 'http://127.0.0.1:1' });
try {
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const base = 'http://127.0.0.1:' + server.address().port;
  const page = await browser.newPage({ viewport: { width: 320, height: 640 } });
  page.setDefaultTimeout(5500);
  const calls = [],
    errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('request', (r) => {
    if (!r.url().startsWith(base + '/') || r.url().includes('draftCanary'))
      errors.push('unexpected request');
  });
  await page.route('**/pilot', (r) =>
    r.fulfill({
      contentType: 'text/html',
      body: '<link rel="stylesheet" href="/src/styles.css"><button data-stage-public data-title="Example" data-tier="2" data-board="general">Start</button>',
    }),
  );
  let status = 'pending_verification';
  await page.route('**/api/v3/drafts/handoff**', (r) => {
    const method = r.request().method();
    calls.push([method, r.request().postDataJSON()]);
    return r.fulfill({
      json:
        method === 'POST'
          ? {
              handoff_id: 'dh_abcdefghijklmnopqrstuv',
              expires_at: new Date(Date.now() + 900000).toISOString(),
            }
          : method === 'DELETE'
            ? { deleted: true }
            : { status },
    });
  });
  await page.goto(base + '/pilot');
  await page.evaluate(async () => {
    let subjectDid = 'did:example:tester';
    const { registerDraftHandoff } = await import('/src/draft_handoff.mjs');
    registerDraftHandoff(
      {
        getState: () => ({ viewModel: { subjectDid } }),
        onAccountChange: (cb) => {
          window.swap = () => {
            subjectDid = 'did:example:other';
            cb();
          };
        },
      },
      location.origin,
    );
  });
  async function stage() {
    await page.locator('[data-stage-public]').click();
    await page.fill('dialog input', 'Subject');
    await page.fill('dialog textarea', 'draftCanary');
    const before = calls.length;
    await page.locator('dialog button').first().click();
    await page.waitForSelector('dialog svg');
    assert.equal(calls[before][1].payload.content, 'draftCanary');
    assert.equal(await page.evaluate(() => localStorage.length + sessionStorage.length), 0);
    assert.ok(await page.locator('dialog').evaluate((d) => d.scrollWidth <= d.clientWidth + 1));
  }
  await stage();
  await page.keyboard.press('Escape');
  await page.waitForSelector('dialog', { state: 'detached' });
  assert.ok(calls.some(([method]) => method === 'DELETE'));
  await stage();
  status = 'published';
  await page.waitForSelector('dialog svg', { state: 'detached' });
  assert.match(await page.locator('dialog [role=status]').innerText(), /已發布|Published/);
  await page.locator('dialog button').last().click();
  status = 'pending_verification';
  await stage();
  await page.evaluate(() => window.swap());
  assert.equal(await page.locator('dialog').count(), 0);
  assert.deepEqual(errors, []);
  console.log(
    'Chrome draft staging, cancellation, publication and account switch passed (mock Relay)',
  );
} finally {
  server.close();
  await browser.close();
}
