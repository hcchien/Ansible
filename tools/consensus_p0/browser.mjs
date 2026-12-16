import { createRequire } from 'node:module';
import { readFile } from 'node:fs/promises';

// No external requests. Serve our module on an intercepted secure origin.
export async function chromeProbe(t) {
  const { chromium } = createRequire(import.meta.url)('playwright-core');
  const browser = await chromium.launch({
    channel: 'chrome',
    headless: true,
    chromiumSandbox: true,
  });
  t.after(() => browser.close());
  const page = await browser.newPage();
  const source = await readFile(new URL('./web.mjs', import.meta.url), 'utf8');
  await page.route('**/*', (r) => {
    switch (r.request().url()) {
      case 'https://probe.invalid/':
        return r.fulfill({ contentType: 'text/html', body: '<!doctype html>' });
      case 'https://probe.invalid/web.mjs':
        return r.fulfill({ contentType: 'text/javascript', body: source });
      default:
        return r.abort();
    }
  });
  await page.goto('https://probe.invalid/');
  const publicKey = await page.evaluate(async () => {
    window.client = await import('/web.mjs');
    window.receiver = await window.client.keypair();
    return window.receiver.publicKey;
  });
  return {
    publicKey,
    seal: (peer, scope) =>
      page.evaluate(([peer, scope]) => window.client.seal(peer, scope, 0), [peer, scope]),
    verify: (scope, box) =>
      page.evaluate(
        async ([scope, box]) =>
          (await window.client.open(window.receiver.privateKey, scope, box)) === 0,
        [scope, box],
      ),
  };
}
