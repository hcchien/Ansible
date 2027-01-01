import test from 'node:test';
import assert from 'node:assert/strict';
import { summary, nextCards, entryCards, topicConsent } from '../src/consensus_view.mjs';

test('consensus shows only all and verified-participant opinions with unchanged route identifiers', () => {
  const make = (cohort) => summary({
    board: 'general',
    id: 'topic',
    status: 'collecting',
    source_urls: [],
    statements: [],
    report: { cohort, status: 'insufficient', items: [], reason_codes: [] },
  });
  const high = make('verified_human');
  assert.match(high, /aria-current="true"[^>]*>已驗證參與者/);
  assert.match(high, /已驗證參與者樣本不足/);
  assert.match(high, /這組包含具有效 Lv\.2 證件驗證的帳號[\s\S]*有效社群見證/);
  assert.match(high, /不加權/);
  const all = make('all_accounts');
  assert.match(all, /aria-current="true"[^>]*\?cohort=all_accounts">全體意見/);
  assert.doesNotMatch(all, /已驗證參與者樣本不足/);
});

test('under review describes the displayed snapshot using its original eligibility rules', () => {
  const html = summary({
    board: 'general', id: 'topic', status: 'collecting', source_urls: [], statements: [],
    report: { cohort: 'verified_human', status: 'under_review', algorithm_version: '1.1' },
    last_safe: { algorithm_version: '1.0', items: [], reason_codes: [] },
  });
  assert.match(html, /方法 v1\.0/);
  assert.match(html, /這份報告的已驗證參與者只包含作答和統計時都具有效 Lv\.2/);
  assert.doesNotMatch(html, /有效社群見證/);
});

test('the participation action comes before results, with private counts withheld', () => {
  const t = {board:'elix:public', id:'topic', status:'collecting', source_urls:[], statements:[],
    report:{cohort:'verified_human',status:'insufficient',items:[],reason_codes:[]}};
  const html = summary(t);
  assert.match(html,/正在載入待答觀點[\s\S]*目前的回應/);
  assert.match(html,/達到公開門檻/);
  assert.doesNotMatch(html,/目前沒有符合條件的共識/);
  assert.doesNotMatch(summary({...t,status:'frozen'}),/data-act="start"/);
});

test('standalone pages reuse Elix navigation without capturing local anchors', async (t) => {
  const {renderConsensus} = await import('../src/consensus_view.mjs');
  const id = '00000000-0000-4000-8000-000000000000';
  const topic = {
    board: 'elix:public', id, status: 'collecting', title: '公民參與', prompt: '如何參與？',
    source_urls: ['https://news.example/article'], statements: [],
    report: {cohort: 'verified_human', status: 'insufficient', items: [], reason_codes: []},
  };
  t.mock.method(globalThis, 'fetch', async url => Response.json(
    url.pathname.endsWith(id) ? topic : {boards: [{id:topic.board, standalone:true, topics:[topic]}]}
  ));
  for (const path of ['', '/review', '/' + id]) {
    const {html, code} = await renderConsensus(new URL('https://example.org/deliberations' + path), 'https://relay.example');
    assert.equal(code, 200);
    assert.match(html, /class="forum-shell"/);
    assert.match(html, /class="rail-nav"/);
    assert.match(html, /class="mobile-tabbar/);
    assert.match(html, /href="\/#\/boards"/);
    assert.doesNotMatch(html, /href="#\//);
    if (path.endsWith(id)) {
      assert.match(html, /data-mode="participate"/);
      assert.match(html, /href="#participate".*href="#results".*href="#discussion"/);
      assert.match(html, /id="topic-info"[\s\S]+新聞來源[\s\S]+news.example/);
      assert.doesNotMatch(html, /undefined 個帳號/);
    }
  }
});

test('choice icons keep vote indexes, and the bar excludes skipped responses', async () => {
  const {voteChoices, results} = await import('../src/consensus_view.mjs');
  const buttons = voteChoices();
  const mapping = [...buttons.matchAll(/data-id="(\d)"[^>]*>\s*<svg aria-hidden="true".*?<\/svg>([^<]+)<\/button>/g)]
    .map(([, id, label]) => [id, label.trim()]);
  assert.deepEqual(mapping, [['0','同意'], ['1','不同意'], ['2','跳過']]);
  const topic = {statements:[{id:'s', kind:'ordinary', text:'想法'}], report:{items:[]}};
  assert.doesNotMatch(results(topic), /opinion-bar|opinion-key/);
  topic.report.items.push({statement_id:'s', classification:'other', agree:6, disagree:4, pass:3, reason_codes:[]});
  const html = results(topic);
  assert.match(html,/value="6" max="10"/);
  assert.match(html,/同意 60%.*不同意 40%.*跳過 3（不計入比例）/);
});

test('anchor can occupy any of the first three positions without reordering ordinary cards', () => {
  const statements = ['a','b','c','d','e'].map(id => ({ id, kind:'ordinary' }));
  statements.push({id:'anchor',kind:'anchor'});
  const viewer = {queue:['c','b','a'], answered:[]};
  for (const slot of [0,1,2]) {
    const ids = nextCards(statements,{...viewer, anchor_slot:slot}, [],true);
    assert.equal(ids.indexOf('anchor'),slot);
    assert.deepEqual(ids.filter(id => id !== 'anchor'), viewer.queue);
  }
  assert.deepEqual(nextCards(statements,{...viewer,answered:['anchor']},[],true), viewer.queue);
  assert.deepEqual(nextCards(statements,{...viewer,queue:[]},[],true), ['anchor']);
  assert.deepEqual(nextCards(statements,{queue:['c','d','e'],answered:['a','b']},['c'],false),['d','e']);
  assert.deepEqual(nextCards(statements,{queue:['d','e'],answered:['d']},['e'],false),[]);
});

test('entry selects one guest preview, resumes unseen cards and respects closure', () => {
  const t = {status:'collecting', statements:[
    {id:'stance',kind:'anchor'}, {id:'a',kind:'ordinary'}, {id:'b',kind:'ordinary'},
  ]};
  const viewer = {answered:['a','stance'],queue:['a','b']};
  assert.deepEqual(entryCards(t, null, true), ['a']);
  assert.deepEqual(entryCards(t, null, false), []);
  assert.deepEqual(entryCards(t, viewer, false), ['b']);
  assert.deepEqual(entryCards(t, viewer, false, ['b']), []);
  assert.deepEqual(entryCards(t, {...viewer,answered:['stance','a','b']}, false), []);
  assert.deepEqual(entryCards({...t,status:'published'}, null, true), []);
  assert.deepEqual(entryCards({...t,status:'frozen'}, viewer, false), []);
});

test('topic consent is scoped separately from a vote and witness opt-in is independent', () => {
  const t = {witness_available: true};
  assert.doesNotMatch(topicConsent(t, false, false), /checked|data-act="vote"/);
  assert.match(topicConsent(t, true, false), /id="answer-consent" checked/);
  assert.doesNotMatch(topicConsent(t, true, false), /id="witness-consent" checked/);
  assert.match(topicConsent(t, true, true), /id="witness-consent" checked/);
  assert.doesNotMatch(topicConsent({}, true, true), /witness-consent/);
});

test('W3 rename keeps cohort identifiers and the 全體意見 label', () => {
  const make = (cohort) => summary({
    board: 'general', id: 'topic', status: 'collecting', source_urls: [], statements: [],
    report: { cohort, status: 'insufficient', items: [], reason_codes: [] },
  });
  const high = make('verified_human');
  assert.doesNotMatch(high, /高信任性/);
  assert.match(high, /href="[^"]*#results">已驗證參與者/);
  assert.match(make('all_accounts'), />全體意見</);
});
