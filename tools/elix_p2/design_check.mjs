import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import mock from '../consensus_p0/mock.json' with { type: 'json' };
import {
  summary,
  results,
  directory,
} from '../../ansible_distribution_frontend/src/consensus_view.mjs';
const { chromium } = createRequire(import.meta.url)('playwright-core');
const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true });
const css = readFileSync(
  new URL('../../ansible_distribution_frontend/src/consensus.css', import.meta.url),
  'utf8',
);
const topic = { ...mock.topic, board: 'general', host: 'Elix 公共討論', replies: [], audit: [] };
const surfaces = {
  detail: summary(topic) + results(topic),
  directory: directory({
    boards: [{ title: '工作與生活', id: 'general', topics: [topic], min_post_tier: 0 }],
  }),
};
try {
  for (const colorScheme of ['light', 'dark']) {
    const page = await browser.newPage({ colorScheme, reducedMotion: 'reduce' });
    for (const [name, html] of Object.entries(surfaces)) {
      await page.setContent(
        '<!doctype html><html lang="zh-Hant"><style>' +
          css +
          '</style><body><main><nav><a href="/">Elix</a><a href="/deliberations">共識與歧異</a></nav>' +
          html +
          '</main></body></html>',
      );
      for (const width of [320, 390, 1024]) {
        await page.setViewportSize({ width, height: 844 });
        for (const size of ['106.25%', '212.5%']) {
          const layout = await page.evaluate((size) => {
            document.documentElement.style.fontSize = size;
            const small = [...document.querySelectorAll('button,nav a,a.button,summary')].filter(
              (el) => el.getBoundingClientRect().height < 44,
            );
            return {
              overflow: document.documentElement.scrollWidth > window.innerWidth,
              small: small.length,
            };
          }, size);
          assert.deepEqual(
            layout,
            { overflow: false, small: 0 },
            [colorScheme, name, width, size].join(' '),
          );
          if (
            process.env.ELIX_UX_CAPTURE &&
            width === 390 &&
            size === '106.25%' &&
            name === 'detail'
          )
            await page.screenshot({
              path: process.env.ELIX_UX_CAPTURE + '/' + name + '-' + colorScheme + '.png',
            });
        }
      }
      await page.keyboard.press('Tab');
      assert.ok(await page.evaluate(() => document.activeElement.matches(':focus-visible')));
      if (name === 'detail')
        assert.match(await page.locator('header').innerText(), /2026\/12\/31 16:00（台北時間）/);
    }
    await page.close();
  }
  console.log('24 layouts passed. Keyboard focus and deadlines verified.');
} finally {
  await browser.close();
}
