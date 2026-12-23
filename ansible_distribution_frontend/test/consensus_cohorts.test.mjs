import test from 'node:test';
import assert from 'node:assert/strict';
import { summary } from '../src/consensus_view.mjs';

test('consensus shows only all and high-trust opinions with unchanged route identifiers', () => {
  const make = (cohort) => summary({
    board: 'general',
    id: 'topic',
    status: 'collecting',
    source_urls: [],
    statements: [],
    report: { cohort, status: 'insufficient', items: [], reason_codes: [] },
  });
  const high = make('verified_human');
  assert.match(high, /aria-current="true"[^>]*>高信任性意見/);
  assert.match(high, /高信任性意見樣本不足/);
  assert.match(high, /均具有效 Lv\.2[\s\S]*有效社群見證/);
  assert.match(high, /不加權/);
  const all = make('all_accounts');
  assert.match(all, /aria-current="true"[^>]*\?cohort=all_accounts">全體意見/);
  assert.doesNotMatch(all, /高信任性意見樣本不足/);
});

test('under review describes the displayed snapshot using its original eligibility rules', () => {
  const html = summary({
    board: 'general', id: 'topic', status: 'collecting', source_urls: [], statements: [],
    report: { cohort: 'verified_human', status: 'under_review', algorithm_version: '1.1' },
    last_safe: { algorithm_version: '1.0', items: [], reason_codes: [] },
  });
  assert.match(html, /方法 v1\.0/);
  assert.match(html, /僅納入作答與統計時均具有效 Lv\.2/);
  assert.doesNotMatch(html, /有效社群見證/);
});

test('the participation action comes before results, with private counts withheld', () => {
  const t = {board:'elix:public', id:'topic', status:'collecting', source_urls:[], statements:[],
    report:{cohort:'verified_human',status:'insufficient',items:[],reason_codes:[]}};
  const html = summary(t);
  assert.match(html,/回答幾題[\s\S]*目前的回應/);
  assert.match(html,/達到公開門檻/);
  assert.doesNotMatch(html,/目前沒有符合條件的共識/);
  assert.doesNotMatch(summary({...t,status:'frozen'}),/data-act="start"/);
});
