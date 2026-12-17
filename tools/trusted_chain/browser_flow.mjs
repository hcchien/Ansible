import { createRequire } from 'node:module';
import { createInterface } from 'node:readline';
import assert from 'node:assert/strict';
const { chromium } = createRequire(import.meta.url)('playwright-core');
const lines = createInterface({ input: process.stdin })[Symbol.asyncIterator]();
const data = JSON.parse((await lines.next()).value);
assert.equal(new URL(data.url).hostname, '127.0.0.1');
const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true });
try {
  const page = await browser.newPage();
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on('pageerror', () => errors.push('page'));
  page.on('dialog', (dialog) => dialog.accept());
  await page.route(data.url + '/test', (route) =>
    route.fulfill({ contentType: 'text/html', body: '<main aria-live="polite"></main>' }),
  );
  await page.route(data.url + '/community_*.mjs', (route) => {
    const name = new URL(route.request().url()).pathname.slice(1);
    assert.ok(
      ['community_badge.mjs', 'community_exchange.mjs', 'community_account.mjs'].includes(name),
    );
    return route.fulfill({
      contentType: 'text/javascript',
      path: 'ansible_distribution_frontend/src/' + name,
    });
  });
  await page.goto(data.url + '/test');
  const publicKey = await page.evaluate(async () => {
    const pair = await crypto.subtle.generateKey('Ed25519', false, ['sign', 'verify']);
    window.signMessage = async (bytes) =>
      new Uint8Array(await crypto.subtle.sign('Ed25519', pair.privateKey, bytes));
    return btoa(
      String.fromCharCode(...new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey))),
    );
  });
  console.log(JSON.stringify(publicKey));
  assert.equal((await lines.next()).value, 'ok');
  await page.evaluate(async (data) => {
    const { mountCommunityAccount } = await import('/community_account.mjs');
    const decode = (v) => Uint8Array.from(atob(v), (c) => c.charCodeAt(0));

    mountCommunityAccount(document.querySelector('main'), {
      did: data.did,
      issuer: data.issuer,
      verifyKey: decode(data.verifyKey),
      device: data.device,
      now: () => data.now,
      onAccountChange: (f) => {
        window.changeAccount = f;
        return () => {
          delete window.changeAccount;
        };
      },
      sign: window.signMessage,
      authorize: async (action) => {
        const g = data.tickets[action].shift();
        return {
          action,
          expires: g.expires,
          ticket: decode(g.id),
          request: decode(g.request),
          response: decode(g.response),
        };
      },
      post: (path, init) => fetch(path, init),
      read: async () => ({ community_verified: true }),
    });
  }, data);
  const press = (name) => page.getByRole('button', { name, exact: true }).press('Enter');
  await page.getByText(/簽章已驗證/).waitFor();
  assert.ok((await page.locator('dl').innerText()).includes(data.issuer));
  assert.doesNotMatch(await page.locator('main').innerText(), /did:example:(A|B|holder)|proof|status/);
  await press('公開社群見證');
  await page.locator('strong').filter({ hasText: '社群見證' }).waitFor();
  await press('隱藏社群見證');
  await page.getByRole('button', { name: '公開社群見證' }).waitFor();
  assert.equal(await page.locator('strong').textContent(), '');
  await press('撤銷資格');
  await page.getByText(/資格已失效，冷卻至/).waitFor();
  assert.equal(await page.locator('dl').count(), 0);
  assert.equal(await page.locator('button').count(), 0);
  await page.evaluate(() => window.changeAccount());
  assert.equal(await page.locator('main').textContent(), '');
  assert.equal(await page.evaluate(() => localStorage.length + sessionStorage.length), 0);
  assert.deepEqual(errors, []);
} finally {
  await browser.close();
}
