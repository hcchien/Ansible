import test from 'node:test';
import assert from 'node:assert/strict';
import { summary, results, topicInfo, directory } from '../src/consensus_view.mjs';
import { shareSamples, listSampleStatus, viewpointsPage, compareMode } from '../src/consensus_compare.mjs';

const statements = [
  { id: 'anchor', kind: 'anchor', text: '立場題', created: 1 },
  { id: 'a', kind: 'ordinary', text: '觀點甲', created: 2 },
  { id: 'b', kind: 'ordinary', text: '觀點乙', created: 3 },
  { id: 'c', kind: 'ordinary', text: '觀點丙', created: 4 },
];
const base = (extra = {}) => ({
  board: 'elix:public', id: 'topic', status: 'collecting', title: 'T', prompt: 'P', host: 'h',
  source_urls: [], statements, min_post_tier: 1, ...extra,
});
const readyItem = (sid, cls, a, d, different = false) => ({ statement_id: sid, classification: cls, different, reason_codes: [], agree_ratio: a, disagree_ratio: d });
const ready = (cohort, count, threshold, items) => ({
  status: 'ready', cohort, participant_count: count, threshold, mode: 'consensus_v1',
  algorithm_version: '1.1', as_of: '2026-12-31T15:00:00Z', reason_codes: [], items,
});
const below = (n, t) => ({ status: 'below_threshold', ...(n === undefined ? {} : { participant_count: n }), threshold: t });
const legacyReport = { cohort: 'verified_human', status: 'insufficient', items: [], reason_codes: [], algorithm_version: '1.1' };

const render = (t, mode) => summary(t, false, { cohort: mode }) + results(t, {}, { cohort: mode }) + topicInfo(t);
const noPercents = (html) => assert.doesNotMatch(html.replace(/<[^>]*>/g, ' '), /\d\s*%/);

test('both below threshold: N/T per cohort from API, no ratios, read viewpoints', () => {
  const t = base({ report: legacyReport, reports: { verified_human: below(7, 50), all_accounts: below(18, 50) } });
  const html = render(t);
  assert.match(html, /已驗證參與者 7\/50/);
  assert.match(html, /全體意見 18\/50/);
  assert.match(html, /先讀觀點/);
  assert.match(html, /role="progressbar"|<progress class="response-progress"/);
  assert.doesNotMatch(html, /7\/30|18\/30|\/30\b/);
  noPercents(html);
  assert.doesNotMatch(html, /高信任/);
  // verified participants listed above all opinions
  assert.ok(html.indexOf('已驗證參與者 7/50') < html.indexOf('全體意見 18/50'));
});

test('zero is shown as 0, missing count is not shown as fake 0, non-30 thresholds respected', () => {
  const zero = render(base({ report: legacyReport, reports: { verified_human: below(0, 40), all_accounts: below(0, 40) } }));
  assert.match(zero, /已驗證參與者 0\/40/);
  assert.match(zero, /全體意見 0\/40/);
  const missing = render(base({ report: legacyReport, reports: {
    verified_human: below(undefined, 45), all_accounts: { status: 'insufficient', cohort: 'all_accounts', reason_codes: ['insufficient_n'] },
  } }));
  assert.doesNotMatch(missing, /0\/45|0\/30/);
  assert.match(missing, /樣本不足/);
  assert.match(missing, /樣本不足・門檻 45/);
  noPercents(missing);
});

test('only all_accounts ready: verified shows progress, all shows ratios without counts', () => {
  const t = base({ report: legacyReport, reports: {
    verified_human: below(12, 30),
    all_accounts: ready('all_accounts', 120, 30, [
      readyItem('a', 'cross_group_agree', 0.8, 0.2),
      readyItem('b', 'polarized', 0.5, 0.5),
      { statement_id: 'c', classification: null, different: null, reason_codes: ['privacy_suppressed'], agree_ratio: 0.9, disagree_ratio: 0.1 },
    ]),
  } });
  const html = render(t);
  assert.match(html, /已驗證參與者 12\/30/);
  assert.match(html, /✓ 同意 80%/);
  assert.match(html, /× 不同意 20%/);
  assert.doesNotMatch(html, /（\d+\/\d+）|\(\d+\/\d+\)/);
  assert.doesNotMatch(html, /90%|10%/);
  assert.match(html, /這項暫時不公開比例/);
  assert.match(html, /依全體意見分類/);
  assert.doesNotMatch(html, /兩組樣本結果不同/);
});

test('difference hint only when both cohorts publish and server different === true', () => {
  const mk = (dv, da) => base({ report: legacyReport, reports: {
    verified_human: ready('verified_human', 60, 30, [readyItem('a', 'other', 0.75, 0.25, dv)]),
    all_accounts: ready('all_accounts', 120, 30, [readyItem('a', 'overall_split', 0.5, 0.5, da)]),
  } });
  assert.match(render(mk(true, true)), /≠ 兩組樣本結果不同/);
  assert.match(render(mk(true, true)), /≠ 1 項觀點：兩組樣本結果不同/);
  assert.doesNotMatch(render(mk(false, false)), /兩組樣本結果不同/);
  assert.doesNotMatch(render(mk(null, null)), /兩組樣本結果不同/);
  // no denominators are available in B7 items, so none are shown
  assert.doesNotMatch(render(mk(true, true)), /有效回答：/);
});

test('three-way switch: default compare, legacy cohort URLs select one cohort', () => {
  const t = base({ report: legacyReport, reports: {
    verified_human: ready('verified_human', 60, 30, [readyItem('a', 'other', 0.75, 0.25)]),
    all_accounts: ready('all_accounts', 120, 30, [readyItem('a', 'other', 0.5, 0.5)]),
  } });
  const cmp = render(t);
  assert.match(cmp, /aria-label="選擇要查看的結果"/);
  assert.match(cmp, /data-compare-mode="compare" aria-current="true"[^>]*>✓ 並列比較/);
  assert.match(cmp, /✓ 同意 75%/);
  assert.match(cmp, /✓ 同意 50%/);
  const all = render(t, 'all_accounts');
  assert.match(all, /data-compare-mode="all_accounts" aria-current="true"/);
  assert.match(all, /✓ 同意 50%/);
  assert.doesNotMatch(all, /✓ 同意 75%/);
  const ver = render(t, 'verified_human');
  assert.match(ver, /✓ 同意 75%/);
  assert.doesNotMatch(ver, /✓ 同意 50%/);
  assert.equal(compareMode('bogus'), 'compare');
  assert.equal(compareMode(null), 'compare');
});

test('under review or recomputing hides progress, ratios and old results', () => {
  for (const status of ['under_review', 'recomputing']) {
    const t = base({
      report: { ...legacyReport, status },
      last_safe: { cohort: 'verified_human', status: 'ready', items: [{ statement_id: 'a', classification: 'other', agree: 9, disagree: 1, pass: 0, reason_codes: [] }] },
      reports: {
        verified_human: { status, cohort: 'verified_human', reason_codes: [] },
        all_accounts: ready('all_accounts', 120, 30, [readyItem('a', 'other', 0.5, 0.5)]),
      },
    });
    const html = render(t);
    assert.match(html, status === 'under_review' ? /結果複核中/ : /重新統計中/);
    assert.doesNotMatch(html, /%|上次安全結果|\/30/);
  }
});

test('reports absent keeps the current single-cohort behavior (fallback)', () => {
  const t = base({ report: { cohort: 'verified_human', status: 'ready', algorithm_version: '1.1', reason_codes: [], items: [
    { statement_id: 'a', classification: 'other', agree: 6, disagree: 4, pass: 3, reason_codes: [], groups: [] },
  ] } });
  const html = render(t);
  assert.doesNotMatch(html, /並列比較|data-compare-mode/);
  assert.match(html, /同意 60%（6\/10）/);
  assert.match(html, /aria-current="true"[^>]*>已驗證參與者/);
});

test('list cards use reports from the list response', () => {
  const t = base({ report: legacyReport, reports: { verified_human: below(3, 30), all_accounts: below(10, 30) } });
  const html = directory({ boards: [{ id: 'elix:public', standalone: true, topics: [t] }] });
  assert.match(html, /尚未公開比例 · 已驗證參與者 3\/30 · 全體意見 10\/30/);
  assert.equal(listSampleStatus(base({ report: legacyReport })), null);
});

test('share samples: N/T before threshold, no ratios, missing count not faked', () => {
  const t = base({ status: 'collecting', reports: {
    verified_human: below(7, 50),
    all_accounts: ready('all_accounts', 120, 50, [readyItem('a', 'other', 0.8, 0.2)]),
  } });
  const lines = shareSamples(t);
  assert.deepEqual(lines.map((l) => l.text), ['全體意見 120/50', '已驗證參與者 7/50']);
  assert.doesNotMatch(lines.map((l) => l.text).join(' '), /%|同意|不同意/);
  const missing = shareSamples(base({ reports: { verified_human: below(undefined, 50), all_accounts: below(0, 50) } }));
  assert.equal(missing[0].text, '全體意見 0/50');
  assert.equal(missing[1].text, '已驗證參與者 暫時無法顯示');
  assert.equal(shareSamples(base({ report: legacyReport })), null);
  const en = shareSamples(t, 'en');
  assert.equal(en[1].text, 'Verified participants 7/50');
  const noThreshold = shareSamples(base({ reports: {
    verified_human: { status: 'below_threshold', participant_count: 4 },
    all_accounts: below(4, 50),
  } }));
  assert.equal(noThreshold[1].text, '已驗證參與者 暫時無法顯示');
  assert.doesNotMatch(JSON.stringify(noThreshold), /4\/30|\/30/);
  const review = shareSamples(base({ reports: {
    verified_human: { status: 'under_review', cohort: 'verified_human', reason_codes: [] },
    all_accounts: below(4, 50),
  } }));
  assert.ok(review.every((l) => /複核中/.test(l.text)));
});

test('read-only viewpoints page lists ordinary statements newest first without ratios', () => {
  const html = viewpointsPage(base({ reports: {} }));
  assert.match(html, /各方觀點/);
  assert.match(html, /閱讀觀點不會送出回答。/);
  assert.ok(html.indexOf('觀點丙') < html.indexOf('觀點乙') && html.indexOf('觀點乙') < html.indexOf('觀點甲'));
  assert.doesNotMatch(html, /data-act="vote"|%/);
  assert.match(html, /data-viewpoints-back/);
});

test('SSR renders the comparison for a public deliberation when reports are present', async (t) => {
  const { renderConsensus } = await import('../src/consensus_view.mjs');
  const id = '00000000-0000-4000-8000-000000000000';
  const topic = base({ id, report: legacyReport, reports: { verified_human: below(7, 50), all_accounts: below(18, 50) } });
  const calls = [];
  t.mock.method(globalThis, 'fetch', async (u) => { calls.push(String(u)); return Response.json(topic); });
  const page = await renderConsensus(new URL('https://example.org/deliberations/' + id + '?cohort=all_accounts'), 'https://relay.example');
  assert.equal(page.code, 200);
  assert.equal(calls.length, 1);
  assert.match(page.html, /已驗證參與者 7\/50/);
  assert.match(page.html, /data-compare-mode="all_accounts" aria-current="true"/);
  noPercents(page.html.slice(page.html.indexOf('<body>')));
});

test('different thresholds per cohort, and a missing threshold shows 暫時無法顯示', () => {
  const html = render(base({ report: legacyReport, reports: {
    verified_human: below(4, 20), all_accounts: below(9, 50),
  } }));
  assert.match(html, /已驗證參與者 4\/20/);
  assert.match(html, /全體意見 9\/50/);
  const missing = render(base({ report: legacyReport, reports: {
    verified_human: { status: 'below_threshold', participant_count: 4 }, all_accounts: below(9, 50),
  } }));
  assert.match(missing, /已驗證參與者 · 暫時無法顯示/);
  assert.doesNotMatch(missing, /已驗證參與者 4\//);
  assert.match(missing, /全體意見 9\/50/);
});

test('before first snapshot shows insufficient data and its own threshold; after snapshot shows as_of', () => {
  const before = base({ report: legacyReport, reports: {
    verified_human: { status: 'below_threshold', threshold: 45 },
    all_accounts: { status: 'below_threshold', threshold: 55 },
  } });
  const html = render(before);
  assert.match(html, /已驗證參與者/);
  assert.match(html, /樣本不足・門檻 45/);
  assert.match(html, /樣本不足・門檻 55/);
  assert.doesNotMatch(html, /統計時間|0\/45|0\/55|<progress class="response-progress"/);
  assert.deepEqual(listSampleStatus(before).lines, ['已驗證參與者 樣本不足・門檻 45', '全體意見 樣本不足・門檻 55']);
  assert.match(summary(before, false, { locale: 'en' }), /Not enough responses · threshold 45/);

  const after = base({ report: legacyReport, reports: {
    verified_human: { status: 'below_threshold', participant_count: 0, threshold: 45, as_of: '2026-12-31T15:00:00Z' },
    all_accounts: { status: 'below_threshold', participant_count: 8, threshold: 55, as_of: '2026-12-31T15:00:00Z' },
  } });
  const later = render(after);
  assert.match(later, /已驗證參與者 0\/45/);
  assert.match(later, /全體意見 8\/55/);
  assert.match(later, /統計時間 2026\/12\/31 23:00（台北時間） · 每 15 分鐘更新/);
  noPercents(later);
});

test('legacy insufficient cohorts degrade gracefully without fabricating progress', () => {
  const t = base({ report: legacyReport, reports: {
    verified_human: { status: 'insufficient', cohort: 'verified_human', reason_codes: ['insufficient_n'] },
    all_accounts: { status: 'insufficient', cohort: 'all_accounts', threshold: 55, reason_codes: ['insufficient_n'] },
  } });
  const html = render(t);
  assert.match(html, /已驗證參與者 · 尚未公開比例<\/p><div class="cohort-progress" data-cohort="verified_human"><small>回應進度 · 樣本不足<\/small>/);
  assert.match(html, /樣本不足・門檻 55/);
  assert.doesNotMatch(html, /<progress class="response-progress"|undefined|NaN/);
  noPercents(html);

  const hidden = base({ report: legacyReport, reports: {
    verified_human: { status: 'insufficient', cohort: 'verified_human', reason_codes: ['privacy_suppressed'] },
    all_accounts: { status: 'insufficient', cohort: 'wrong', threshold: 55, reason_codes: [] },
  } });
  assert.doesNotMatch(render(hidden), /門檻 55/);
});
