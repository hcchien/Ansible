// Compare request volume and route-to-HTML work against the same local fixture.
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { gzipSync } from 'node:zlib';
import { performance } from 'node:perf_hooks';

const [baseline, candidate = '.'] = process.argv.slice(2);
if (!baseline) throw new Error('Usage: node benchmark-feed-first-page.mjs BASELINE_DIR [CANDIDATE_DIR]');
const base = 'https://fixture.test';
const viewer = {authenticated:true, subjectDid:'did:elix:viewer', authRail:'v3_hosted', capabilities:{}};
const rows = Array.from({length:100}, (_, i) => {
  const n = 100 - i;
  const body = Array.from({length:14}, (_, j) => `Discussion item ${n} / paragraph ${j}: teams compare two ways to validate a claim and ask for evidence.`).join(' ');
  return {entity_type:'thread', entity_id:'thread-' + n, log_id:n, publication_id:'pub-' + n,
    sig_verified:true, signature:'fixture-signature-' + n, trust_tier:n % 3, board_id:'general',
    author_did:'did:elix:author', created_at:'2026-12-16T00:00:00Z',
    payload:{title:'Thread ' + n, body}, engagement_loaded:false};
});
const pages = new Map();
for (const limit of [10,50]) {
  const body = JSON.stringify({items:rows.slice(0,limit), has_more:true, next_cursor:101-limit});
  pages.set(limit,{body, raw:Buffer.byteLength(body), gzip:gzipSync(body).length});
}

async function setup(dir) {
  const load = file => import(pathToFileURL(resolve(dir,'src',file)).href);
  const [{createForumDataAdapter}, {createPageController,parseRoute}, {renderPageBody}] = await Promise.all([
    load('forum_data_adapter.mjs'),load('page_routes.mjs'),load('forum_page_renderers.mjs')]);
  let limit;
  const adapter = createForumDataAdapter({relayBaseUrl:base,appViewBaseUrl:base,
    forumHostClient:{fetchForumHostInfo:async()=>({}),fetchHostedBoards:async()=>({
      boards:[{board_id:1,hosted_board_id:'general',title:'General'}]})},
    fetchImpl:async url=>{
      const parsed = new URL(url);
      if (['/api/v3/home','/api/v1/board-feed'].includes(parsed.pathname)) {
        limit = Number(parsed.searchParams.get('limit'));
        return new Response(pages.get(limit).body,{headers:{'content-type':'application/json'}});
      }
      return Response.json({});
    }});
  return async hash=>{
    const controller = createPageController({forumDataAdapter:adapter,
      sessionLifecycle:{restore:async()=>({viewModel:viewer})}});
    const start = performance.now();
    const {viewModel} = await controller.loadRoute(parseRoute(hash));
    const html = renderPageBody(viewModel);
    const ms = performance.now()-start;
    if (!html.includes('Thread 100')) throw new Error('Missing lead post');
    await new Promise(resolve=>setImmediate(resolve));
    const {raw,gzip} = pages.get(limit);
    return {ms, rows:limit, raw, gzip};
  };
}

const variants = {baseline:await setup(baseline),candidate:await setup(candidate)};
const report = {};
for (const [label,hash] of Object.entries({signedInFeed:'#/', board:'#/boards/general'})) {
  const samples = {baseline:[],candidate:[]};
  for (let i=0; i<125; i++) {
    for (const variant of i%2 ? ['baseline','candidate'] : ['candidate','baseline']) {
      const sample = await variants[variant](hash);
      if (i>=25) samples[variant].push(sample);
    }
  }
  report[label] = Object.fromEntries(Object.entries(samples).map(([variant,list])=>{
    const times=list.map(x=>x.ms).sort((a,b)=>a-b);
    const {rows,raw,gzip}=list[0];
    return [variant,{rows,raw,gzip,fixtureRouteToHtmlP95ms:Number(times[94].toFixed(3))}];
  }));
}
console.log(JSON.stringify(report,null,2));
