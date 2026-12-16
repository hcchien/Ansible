import { createRequire } from 'node:module';
import { createFrontendServer } from '../../ansible_distribution_frontend/server.mjs';
import { once } from 'node:events';
import assert from 'node:assert/strict';
import { createInterface } from 'node:readline';
import { schemas } from '../consensus_p0/contract.mjs';
const require = createRequire(import.meta.url);
const ajv = new (require('ajv'))({ strict: true });
require('ajv-formats')(ajv);
const validate = Object.fromEntries(Object.entries(schemas).map(([k, v]) => [k, ajv.compile(v)]));
const { chromium } = createRequire(import.meta.url)('playwright-core');
const input = createInterface({ input: process.stdin })[Symbol.asyncIterator]();
const cfg = JSON.parse((await input.next()).value);
const server = createFrontendServer({ relayBaseUrl: cfg.relay });
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const url = 'http://127.0.0.1:' + server.address().port;
console.log(url);
await input.next();
const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true });
try {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.name));
  const path = url + cfg.path;
  const data = await (await fetch(url + '/api/v3' + cfg.path)).json();
  assert.ok(validate.Topic(data), JSON.stringify(validate.Topic.errors));
  const me = await (
    await fetch(url + '/api/v3' + cfg.path + '/viewer', {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        origin: url,
        cookie: 'elix_session=' + cfg.token,
      },
      body: '{}',
    })
  ).json();
  assert.ok(validate.Viewer(me), JSON.stringify(validate.Viewer.errors));
  const res = await page.goto(path);
  assert.equal(res.status(), 200);
  assert.match(res.headers()['cache-control'], /no-store/);
  const raw = await res.text();
  assert.ok(raw.includes('Working together') && !raw.includes('participant_key'));
  await page
    .context()
    .addCookies([{ url, name: 'elix_session', value: cfg.token, httpOnly: true }]);
  const click = async (name) => page.getByRole('button', { name, exact: true }).first().click();
  await click('回答幾題');
  const consent = page.getByRole('button', { name: '了解並同意，開始回答' });
  await consent.waitFor();
  assert.ok(await consent.evaluate((b) => document.activeElement === b));
  assert.match(await page.locator('main').ariaSnapshot(), /立場題/);
  await page.keyboard.press('Enter');
  assert.equal(await page.locator('#reader').isVisible(), false);
  await click('略過立場題');
  for (const [index, name] of ['同意', '不同意', '跳過'].entries()) {
    await page.getByText('盲答 · 本輪剩 ' + (3 - index) + ' 題').waitFor();
    const button = page.getByRole('button', { name, exact: true }).first();
    assert.ok((await button.getAttribute('aria-describedby')) === 'blind-question');
    for (let j = 0; j < index; j++) await page.keyboard.press('Tab');
    assert.ok(await button.evaluate((b) => document.activeElement === b));
    await page.keyboard.press('Enter');
  }
  await page.getByText('本輪已完成。').waitFor();
  await page.locator('#proposal').fill('a');
  await click('公開陳述');
  await page.getByText('前往原句').waitFor();
  assert.equal(await page.locator('#proposal').inputValue(), 'a');
  await page.locator('#proposal').fill('A new idea');
  await click('公開陳述');
  await page.locator('#work article').getByText('A new idea', { exact: true }).first().waitFor();
  await page.getByRole('link', { name: '全部帳號（含強驗證）' }).click();
  await page.getByText(/3 項已回答/).waitFor();
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  page.on('dialog', (dialog) => dialog.accept('review'));
  await click('鎖定討論');
  await page.getByText('討論已鎖定', { exact: false }).first().waitFor();
  await click('解除鎖定');
  await page.locator('#reply').waitFor();
  const collection = path.slice(0, path.lastIndexOf('/'));
  await page.goto(collection + '?create=1');
  for (const key of ['title', 'prompt', 'context', 'anchor_text', 'one', 'two', 'three'])
    await page.locator('[name="' + key + '"]').fill(key);
  await page.locator('[name=end]').fill(new Date(Date.now() + 86400000).toISOString().slice(0, 16));
  await click('預覽');
  await page.route('**/api/v3/boards/*/deliberations', (r) =>
    r.fulfill({ status: 403, json: { code: 'board_restricted' } }),
  );
  await click('確認公開');
  await page.getByText('權限不足或已被禁言').waitFor();
  assert.equal(await page.locator('[name=title]').inputValue(), 'title');
  assert.deepEqual(errors, []);
  console.log('ok');
} finally {
  await browser.close();
  server.close();
  process.stdin.destroy();
}
