import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const { chromium } = createRequire(import.meta.url)('playwright-core');
const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true });
try {
  const page = await browser.newPage({
    viewport: { width: 320, height: 640 },
    colorScheme: 'dark',
  });
  page.setDefaultTimeout(4000);
  await page.setContent(
    '<style>body{color-scheme:light dark;font:200% system-ui}</style><main></main>',
  );
  await page.addScriptTag({
    type: 'module',
    content:
      readFileSync(
        new URL('../../ansible_distribution_frontend/src/community_badge.mjs', import.meta.url),
        'utf8',
      ) +
      `
      let visible = false;
      const refresh = setupWitnessPreview(document.querySelector('main'), {
        me: async () => ({phase:'active', public:visible, version:1}),
        read: async () => ({community_verified:true}),
        visibility: async next => { visible = next; },
        revoke: async () => {throw Error('internal');}
      });
      window.clearAccount = refresh.invalidate;
      refresh();
    `,
  });
  const toggle = page.getByRole('button', { name: '公開社群見證' });
  await toggle.waitFor();
  assert.ok(
    await page.evaluate(
      () =>
        document.documentElement.scrollWidth <= innerWidth &&
        [...document.querySelectorAll('button')].every((b) => b.offsetHeight >= 44),
    ),
  );
  await toggle.press('Enter');
  await page.getByRole('button', { name: '隱藏社群見證' }).waitFor();
  assert.equal(await page.evaluate(() => document.activeElement.textContent), '隱藏社群見證');
  page.once('dialog', (dialog) => dialog.accept());
  await page.getByRole('button', { name: '撤銷資格' }).press('Enter');
  await page.getByText('暫時無法確認，請重新載入。').waitFor();
  assert.equal(await page.locator('button').count(), 0);
  await page.evaluate(() => window.clearAccount());
  assert.equal(await page.locator('main').textContent(), '');
  console.log('Witness account layout, focus, error and invalidation passed.');
} finally {
  await browser.close();
}
