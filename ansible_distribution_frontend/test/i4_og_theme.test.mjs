import assert from 'node:assert/strict';
import { OG_THEME } from '../src/og_theme.mjs';
import { buildDeliberationCard, renderDynamicOgSvg } from '../src/og_image.mjs';

assert.equal(OG_THEME.width, 1200);
assert.equal(OG_THEME.height, 630);
assert.equal(OG_THEME.fontFamily, 'Noto Sans TC');
assert.deepEqual({ ...OG_THEME.colors }, {
  background: '#F4F5F2', surface: '#FFFFFF', border: '#D6DDD8',
  text: '#181D1B', muted: '#525D58', accent: '#1D5E4E',
  chip: '#EAECE7', tile: '#EAECE7', divider: '#D6DDD8',
});

function luminance(hex) {
  return [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
    .map((v) => v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4)
    .reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0);
}
const c = OG_THEME.colors;
for (const [fg, bg] of [
  ['text', 'surface'], ['text', 'tile'], ['muted', 'surface'], ['muted', 'tile'], ['accent', 'chip'],
]) {
  const a = luminance(c[fg]), b = luminance(c[bg]);
  const ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
  assert.ok(ratio >= 4.5, fg + '/' + bg + ': ' + ratio.toFixed(2));
}

const thread = renderDynamicOgSvg({ kind: 'thread', title: '討論串標題', subtitle: '討論串摘要', boardLabel: '公共討論' });
const cases = [
  [
    { status: 'below_threshold', participant_count: 8, threshold: 25 },
    { status: 'below_threshold', participant_count: 3, threshold: 20 },
    ['全體意見 8/25', '已驗證參與者 3/20'],
  ],
  [
    { status: 'ready', cohort: 'all_accounts', participant_count: 42, threshold: 25, reason_codes: [],
      items: [{ statement_id: 's1', classification: 'common', different: false, reason_codes: [], agree_ratio: 0.6, disagree_ratio: 0.4 }] },
    { status: 'ready', cohort: 'verified_human', participant_count: 31, threshold: 20, reason_codes: [], items: [] },
    ['全體意見 42/25', '已驗證參與者 31/20'],
  ],
];
for (const [all, verified, expected] of cases) {
  const svg = renderDynamicOgSvg(buildDeliberationCard({
    board: 'elix:public', status: 'collecting', title: '不應出現在分享卡的標題',
    prompt: '我們如何一起參與公共討論？', reports: { all_accounts: all, verified_human: verified },
  }));
  const texts = [...svg.matchAll(/<text[^>]*>([^<]*)<\/text>/g)].map((m) => m[1]);
  assert.ok(texts.includes('我們如何一起參與公共討論？'));
  for (const value of expected) assert.ok(texts.includes(value), value);
  assert.ok(!svg.includes('不應出現在分享卡的標題'));
  assert.doesNotMatch(texts.join(' '), /%|同意|尚未公開比例/);
  assert.ok(svg.includes('fill="' + c.tile + '"'));
  assert.ok(svg.includes('stroke="' + c.accent + '"'));
  for (const old of ['#F2F4F0', '#D0D9CD', '#1D211C', '#5D645E', '#526B16', '#E5EAE2']) {
    assert.ok(!svg.includes(old) && !thread.includes(old), 'old color ' + old);
  }
  assert.ok(svg.includes('fill="' + c.background + '"'));
  assert.ok(svg.includes('stroke="' + c.divider + '"'));
}
assert.ok(thread.includes('fill="' + c.background + '"'));
assert.ok(thread.includes('fill="' + c.chip + '"'));
console.log('ok - I4 OG theme, contrast and N/T-only deliberation cards');
