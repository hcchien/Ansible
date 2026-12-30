import assert from 'node:assert/strict';

import {
  buildDynamicOgImageUrl,
  injectSsrPreview,
  parseOgImagePath,
  renderDynamicOgSvg,
} from '../src/og_image.mjs';

{
  assert.deepEqual(parseOgImagePath('/og/boards/tw-current-affairs.svg'), {
    kind: 'board',
    boardId: 'tw-current-affairs',
  });
  assert.deepEqual(parseOgImagePath('/og/boards/tech-engineering/threads/thr_1.svg'), {
    kind: 'thread',
    boardId: 'tech-engineering',
    threadId: 'thr_1',
  });
  assert.equal(parseOgImagePath('/boards/tech-engineering'), null);
}

{
  assert.equal(
    buildDynamicOgImageUrl({ kind: 'board', boardId: 'tw-current-affairs' }, 'https://forum.elix.cool'),
    'https://forum.elix.cool/og/boards/tw-current-affairs.svg',
  );
  assert.equal(
    buildDynamicOgImageUrl(
      { kind: 'thread', boardId: 'tech', threadId: 'thr_42' },
      'https://forum.elix.cool',
    ),
    'https://forum.elix.cool/og/boards/tech/threads/thr_42.svg',
  );
}

{
  const svg = renderDynamicOgSvg({
    title: '台灣時事 <script>alert(1)</script>',
    subtitle: '一證一號，理性對談',
    boardLabel: '台灣時事',
    tierBadge: 'Lv.2 強驗證真人專區',
  });
  assert.match(svg, /^<\?xml version="1\.0"/);
  assert.match(svg, /width="1200" height="630"/);
  assert.match(svg, /台灣時事/);
  assert.doesNotMatch(svg, /<script>/);
  assert.match(svg, /&lt;script&gt;/);
}

{
  const html = '<html><head><title>Elix</title></head><body><div id="app"></div></body></html>';
  const enriched = injectSsrPreview(html, {
    title: '科技工程 · Elix',
    description: 'Lv.1 真人討論版',
    boardId: 'tech-engineering',
  });
  assert.match(enriched, /data-ssr-preview="true"/);
  assert.match(enriched, /<h1>科技工程 · Elix<\/h1>/);
  assert.match(enriched, /\/api\/v1\/boards\/tech-engineering\/audit-log/);
}

assert.ok(renderDynamicOgSvg({ title: 'Elix' }).includes('Elix · 閱讀與交流觀點的社群討論區'));
{
  const defaultSvg = renderDynamicOgSvg({ title: 'Elix' });
  assert.ok(defaultSvg.includes('>社群討論區</text>'));
  assert.ok(!defaultSvg.includes('真人驗證討論區'));

  const customSvg = renderDynamicOgSvg({ title: 'Elix', tierBadge: '討論串' });
  assert.ok(customSvg.includes('>討論串</text>'));
  assert.ok(!customSvg.includes('>社群討論區</text>'));
}

console.log('ok - V3 Phase 3 dynamic SVG OG cards and SSR preview injection');
