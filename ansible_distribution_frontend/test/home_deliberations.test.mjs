import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { createFrontendServer } from '../server.mjs';

const id = '57450820-e21c-4047-89e8-822419b1cc5f';
const hotId='57450820-e21c-4047-89e8-822419b1cc60';
const backend = createServer((req,res) => {
  if (req.url === '/api/v3/deliberations/highlights') {
    assert.equal(req.headers.cookie,undefined);
    assert.equal(req.headers.authorization,undefined);
    res.end(JSON.stringify({enabled:true, latest:[{id,title:'校園交通',prompt:'如何改善上學路線？'}],hot:[{id,title:'校園交通'},{id:hotId,title:'公共建設'}]}));
  } else res.end(JSON.stringify({items:Array.from({length:7}, (_,i) => ({
    entity_type:'thread',board_id:'general',entity_id:'post-'+(i+1),author_did:'did:elix:demo',
    sig_verified:true,visibility:'public',payload:{body:'post '+(i+1)},
  }))}));
}).listen(0,'127.0.0.1');
await once(backend,'listening');
const upstream = 'http://127.0.0.1:' + backend.address().port;
const web = createFrontendServer({relayBaseUrl:upstream,appViewBaseUrl:upstream,logger:null}).listen(0,'127.0.0.1');
await once(web,'listening');
try {
  const html = await (await fetch('http://127.0.0.1:' + web.address().port + '/?lang=zh-Hant', {
    headers: {accept:'text/html',cookie:'pref=light'}
  })).text();
  assert.match(html, /thread:post-5[\s\S]*最新話題[\s\S]*熱門話題[\s\S]*thread:post-6/);
  assert.match(html, /最新話題[\s\S]*校園交通[\s\S]*如何改善上學路線？/);
  assert.ok(html.includes('href="/deliberations/' + id + '"'));
  assert.equal((html.match(new RegExp('href="/deliberations/'+id+'"','g')) ?? []).length,1);
  assert.match(html,/熱門話題[\s\S]*公共建設/);
} finally {
  web.close();
  backend.close();
}
