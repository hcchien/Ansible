import assert from 'node:assert/strict';
import test from 'node:test';
import { featuredConsensus, featuredAfterHighlights } from '../src/featured_consensus.mjs';
import { selectHighlights } from '../src/deliberation_highlights.mjs';
import { renderPageBody } from '../src/forum_page_renderers.mjs';
import { buildAppViewModel, PAGE_IDS } from '../src/state_model.mjs';
import { summary, referenceLinks, directory as renderDirectory, relatedThreads } from '../src/consensus_view.mjs';

const topic = (id, created, count, status='collecting', reportStatus='ready') => ({
  id, created, status, title: id, prompt: 'A question',
  report: { status: reportStatus, cohort: 'verified_human', participant_count: count },
});
const directory = topics => ({boards: [{id:'b',topics}, {id:'not-allowed',topics:[topic('hidden', 99, 900)]}]});
test('featured selection uses only published high-trust count, excludes closed and hidden boards', () => {
  const data = directory([
    topic('closed', 100, 999, 'published'),
    topic('review', 99, 1000, 'collecting', 'under_review'),
    topic('safe-small', 5, 40), topic('safe-large', 4, 80),
    topic('later', 9, null, 'collecting', 'insufficient'),
  ]);
  assert.equal(featuredConsensus(data,new Set(['b'])).id,'safe-large');
  assert.equal(featuredConsensus(directory([topic('a',2,null),topic('b',4,null)]),new Set(['b'])).id,'b');
  assert.equal(featuredConsensus(data,new Set()), null);
});

test('featured excludes IDs already rendered in either highlight list and selects next eligible candidate', () => {
  const a='00000000-0000-4000-8000-000000000001', b='00000000-0000-4000-8000-000000000002', c='00000000-0000-4000-8000-000000000003';
  const data=directory([topic(a,3,100),topic(b,2,80),topic(c,1,60)]);
  const shown=selectHighlights({enabled:true, latest:[{id:a,title:'Latest'}], hot:[{id:a,title:'Latest'},{id:b,title:'Hot'}]}).ids;
  assert.equal(featuredConsensus(data,new Set(['b']),shown).id,c);
  assert.equal(featuredConsensus(data,new Set(['b']),new Set([...shown,c])),null);
});

test('standalone discovery works without an enrolled forum board', () => {
  const b = {id:'elix:public',standalone:true,topics:[topic('standalone',2,40)]};
  assert.equal(featuredConsensus({boards:[b]},new Set()).id,'standalone');
  assert.equal(featuredConsensus({boards:[{...b,standalone:false}]},new Set()),null);
});

test('home puts one discovery card after five feed entries, not on older pages', () => {
  const item = n => ({entity_type:'murmur',entity_id:'post-'+n,author_did:'did:elix:demo',
    sig_verified:true,visibility:'public',payload:{body:'post '+n}});
  const render = (count, cursor) => renderPageBody(buildAppViewModel({
    route:{pageId:PAGE_IDS.home,params:cursor ? {cursor} : {}},
    forum:{publicFeed:{items:Array.from({length:count},(_,i)=>item(i+1))}},
  }));
  const html = render(7);
  const marker = '<elix-consensus featured>';
  assert.equal(html.split(marker).length,2);
  assert.match(html, /murmur:post-5[\s\S]*<elix-deliberations>[\s\S]*<elix-consensus featured>[\s\S]*murmur:post-6/);
  assert.match(render(3), /murmur:post-3[\s\S]*<elix-deliberations>/);
  assert.doesNotMatch(render(7,123), /<elix-deliberations>/);
  assert.ok(html.indexOf('data-feed-id="murmur:post-5"') < html.indexOf(marker));
  assert.ok(html.indexOf(marker) < html.indexOf('data-feed-id="murmur:post-6"'));
  assert.ok(render(3).indexOf('data-feed-id="murmur:post-3"') < render(3).indexOf(marker));
  assert.doesNotMatch(render(7,123), /<elix-consensus featured>/);
});
test('active topic presents participation before reports, with no participation entry when closed', () => {
  const make = status => summary({board:'b',id:'id',status,title:'Question',prompt:'Prompt',
    statements:[],source_urls:[],report:{cohort:'verified_human',status:'insufficient',items:[],reason_codes:[]}});
  const html = make('collecting');
  assert.ok(html.includes('id="current-card"'));
  assert.ok(html.indexOf('id="current-card"') < html.indexOf('aria-label="比較參與帳號"'));
  assert.doesNotMatch(html, /data-act="start"|說說你的看法/);
  assert.doesNotMatch(make('published'), /data-act="start"/);
});

test('reference links follow the topic URL list, escape metadata, and label missing viewpoints', () => {
  const t = {
    source_urls:['https://example.org/story','https://example.com/other','javascript:alert(1)'],
    source_references:[
      {url:'https://example.org/story',title:'<Article>',publisher:'News',viewpoint:'Focus on <costs>'},
      {url:'https://not-listed.example/story',viewpoint:'not allowed'},
    ],
  };
  const html = referenceLinks(t);
  assert.match(html, /<details open class="reference-links"/);
  assert.match(html,/href="https:\/\/example.org\/story"/);
  assert.match(html,/&lt;Article&gt;/);
  assert.match(html,/報導焦點.*Focus on &lt;costs&gt;/);
  assert.match(html,/尚未提供報導焦點/);
  assert.doesNotMatch(html,/javascript:|not-listed|not allowed/);
  assert.equal(referenceLinks({source_urls:[]}), '');
  const full = summary({...t,board:'b',id:'id',title:'Topic',prompt:'Question',status:'collecting',
    statements:[],report:{cohort:'verified_human',status:'insufficient',items:[],reason_codes:[]}});
  assert.ok(full.indexOf('Question') < full.indexOf('aria-label="參考報導"'));
  assert.ok(full.indexOf('aria-label="參考報導"') > full.indexOf('id="current-card"'));
});

test('thread discovery groups existing relations and creates only in the source board', () => {
  const a = {...topic('first',3,30),related_threads:[{board_id:'b',thread_id:'thread'}]};
  const other = {...topic('second',4,40),related_threads:[]};
  const data = {boards:[{id:'elix:public',standalone:true,topics:[topic('independent',5,99)]},{id:'b',title:'Source',topics:[]},
    {id:'target',title:'Target',topics:[a,other]}]};
  const html = renderDirectory(data,'b','thread');
  assert.doesNotMatch(html,/independent|elix:public/);
  assert.match(html,/此討論的話題/);
  assert.match(html,/已關聯的話題/);
  assert.equal((html.match(/create=1/g) ?? []).length,1);
  assert.match(html,/boards\/b\/deliberations\?create=1&amp;source=thread/);
  assert.match(html,/boards\/target\/deliberations\/first/);
  assert.match(html,/data-method="DELETE"/);
  assert.match(html,/data-method="POST"/);
  assert.doesNotMatch(renderDirectory(data,'b'),/boards\/target\/deliberations\/first/);
  assert.match(relatedThreads(a),/boards\/b\/threads\/thread/);
  assert.doesNotMatch(relatedThreads({...a,related_threads:[]}),/關聯討論/);
});

test('an early featured response waits for the actual visible highlights, not raw candidates', async () => {
  const data=directory([topic('first',2,70),topic('next',1,60)]);
  let finish, selected=false, visible=[];
  const highlights={ready:new Promise(resolve=>{finish=resolve}),querySelectorAll:()=>visible};
  const promise=featuredAfterHighlights(Promise.resolve(data),new Set(['b']),highlights).then(value=>{
    selected=true;
    return value;
  });
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(selected,false);
  visible=[{dataset:{topicId:'first'}}];
  finish();
  assert.equal((await promise).id,'next');
  const seeded={ready:Promise.resolve(),querySelectorAll:()=>visible};
  assert.equal((await featuredAfterHighlights(Promise.resolve(data),new Set(['b']),seeded)).id,'next');
});

test('featured selection prefers B7 reports without using unpublished counts', () => {
  const make = (id, created, verified, extra = {}) => ({
    id, created, status: 'collecting', title: id, prompt: 'Question',
    reports: { verified_human: verified, all_accounts: { status: 'below_threshold', participant_count: 3, threshold: 50 } },
    ...extra,
  });
  const ready = (n, th = 50) => ({ status: 'ready', cohort: 'verified_human', participant_count: n, threshold: th, items: [] });
  const pick = (topics) => featuredConsensus(directory(topics), new Set(['b']));
  const a = pick([
    make('new-only', 1, ready(90), {}),
    make('old-larger', 2, ready(60), { report: { status: 'ready', cohort: 'verified_human', participant_count: 500 } }),
    topic('legacy', 3, 70),
  ]);
  assert.equal(a.id, 'new-only');
  assert.equal(a.count, 90);

  for (const verified of [
    { status: 'below_threshold', threshold: 50 },
    { status: 'below_threshold', participant_count: 49, threshold: 50 },
    ready(49, 50),
    { ...ready(90), threshold: undefined },
    { ...ready(90), cohort: 'all_accounts' },
    { status: 'insufficient', cohort: 'verified_human', reason_codes: [] },
    { status: 'under_review', cohort: 'verified_human', participant_count: 900 },
  ]) {
    const candidate = make('hidden-new', 1, verified, {
      report: { status: 'ready', cohort: 'verified_human', participant_count: 900 },
    });
    const other = topic('visible', 2, 40);
    assert.equal(pick([candidate, other]).id, 'visible');
  }
  const paused = make('paused', 1, ready(900));
  paused.reports.all_accounts = { status: 'recomputing', cohort: 'all_accounts' };
  assert.equal(pick([paused, topic('visible', 2, 40)]).id, 'visible');
});
