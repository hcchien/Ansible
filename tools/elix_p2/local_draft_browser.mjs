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
      body: '<link rel="stylesheet" href="/src/styles.css"><button data-local-draft data-title="Example" data-tier="2" data-board="general">Start</button>',
    }),
  );
  const did = 'did:example:tester';
  let serverDid = did,
    tier = 0,
    allowPublish = false,
    fail = true;
  page.on('dialog', (d) => d.accept());
  page.on('request', (r) => {
    if (r.postData() && (!allowPublish || r.url() !== base + '/api/v3/content'))
      errors.push('unexpected outbound data');
  });
  await page.route('**/api/**', (r) => {
    const req = r.request();
    if (req.url() === base + '/api/v3/auth/me' && req.method() === 'GET') {
      return r.fulfill({ json: { account: { did: serverDid, trust_tier: tier } } });
    }
    if (!allowPublish || req.url() !== base + '/api/v3/content' || req.method() !== 'POST') {
      errors.push('unexpected API call');
      return r.abort();
    }
    const data = req.postDataJSON();
    calls.push(data);
    if (fail) {
      fail = false;
      return r.fulfill({ status: 503, json: { error: 'unavailable' } });
    }
    return r.fulfill({
      status: 201,
      json: { accepted: true, author_did: did, entity_id: data.entity_id },
    });
  });
  await page.goto(base + '/pilot');
  await page.evaluate(async () => {
    let subjectDid = 'did:example:tester';
    const { registerLocalDraft } = await import('/src/local_draft.mjs');
    registerLocalDraft(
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
  const check = page.locator('dialog button').first();
  const publish = page.locator('dialog button').nth(1);
  async function draft(reply = false) {
    allowPublish = false;
    await page
      .locator('[data-local-draft]')
      .evaluate((button, reply) => (button.dataset.thread = reply ? 'thread123' : ''), reply);
    await page.locator('[data-local-draft]').click();
    if (!reply) await page.fill('dialog input', 'Subject');
    await page.fill('dialog textarea', 'draftCanary');
    await page.waitForSelector('dialog svg');
    assert.equal(await page.evaluate(() => localStorage.length + sessionStorage.length), 0);
    assert.ok(await page.locator('dialog').evaluate((d) => d.scrollWidth <= d.clientWidth + 1));
    assert.ok(
      await page.evaluate(async () => {
        const { renderQrCodeSvg } = await import('/src/qr_code.mjs');
        const div = document.createElement('div');
        div.innerHTML = renderQrCodeSvg('elix://verify-account?tier=2');
        return (
          div.querySelector('svg').innerHTML === document.querySelector('dialog svg').innerHTML
        );
      }),
    );
  }
  await draft();
  await check.click();
  await page.waitForFunction(() => !document.querySelector('dialog button').disabled);
  assert.ok(await publish.isHidden());
  tier = 2;
  await check.click();
  await publish.waitFor({ state: 'visible' });
  assert.equal(calls.length, 0);
  await page.keyboard.press('Escape');
  await page.waitForSelector('dialog', { state: 'detached' });
  for (const reply of [false, true]) {
    await draft(reply);
    await check.click();
    await publish.waitFor({ state: 'visible' });
    allowPublish = true;
    await publish.click();
    if (!reply) {
      await page.waitForFunction(() => !document.querySelector('dialog button').disabled);
      assert.equal(await page.inputValue('dialog textarea'), 'draftCanary');
      await publish.click();
    }
    await page.waitForSelector('dialog a');
    assert.equal(calls.at(-1).entity_type, reply ? 'post' : 'thread');
    assert.equal(calls.at(-1).payload.threadId, reply ? 'thread123' : undefined);
    assert.equal(calls.at(-1).expected_author_did, did);
    assert.equal(calls.at(-1).payload.content, 'draftCanary');
    await page.locator('dialog button').click();
  }
  assert.equal(calls.length, 3);
  assert.equal(calls[0].entity_id, calls[1].entity_id);
  await draft();
  await check.click();
  await publish.waitFor({ state: 'visible' });
  serverDid = 'did:example:cookie-switched';
  await publish.click();
  await page.waitForSelector('dialog', { state: 'detached' });
  assert.equal(calls.length, 3);
  serverDid = did;
  await draft();
  await page.evaluate(() => window.swap());
  assert.equal(await page.locator('dialog').count(), 0);
  assert.deepEqual(errors, []);
  console.log(
    'Chrome local-only draft, tier QR, explicit post/reply, retry, cancel and account switch passed (mock Relay)',
  );
} finally {
  server.close();
  await browser.close();
}
