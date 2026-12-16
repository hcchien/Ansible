import assert from 'node:assert/strict';
import {createForumDataAdapter} from '../src/forum_data_adapter.mjs';

const pending = [];
const calls = [];
const storage = {getItem:()=>null,setItem:()=>{}};
const adapter = createForumDataAdapter({relayBaseUrl:'https://relay.example',storage,
  fetchImpl:(url, options)=>new Promise((resolve,reject)=>{
    calls.push({url:String(url),options});
    pending.push({resolve,reject});
  }),
});
const session = did=>({authenticated:true,authRail:'v3_hosted',subjectDid:did});
const load=(did,cursor)=>adapter.loadNotifications({sessionViewModel:session(did),cursor});
const reply=(i,did)=>pending[i].resolve(new Response(JSON.stringify({account_did:did,items:[]})));
const first=load('alice');
const same=load('alice');
assert.equal(calls.length,1,'overlapping navigation shares one live notification request');
assert.ok(calls[0].options.signal instanceof AbortSignal,'a stalled request has an actual fetch timeout');
const secondAccount=load('bob');
const secondPage=load('alice','next');
assert.equal(calls.length,3,'accounts and pagination never share results');
reply(0,'alice');reply(1,'bob');reply(2,'alice');
await Promise.all([first,same,secondAccount,secondPage]);
const fresh=load('alice');
assert.equal(calls.length,4,'completed responses are not cached across requests');
pending[3].reject(new Error('offline'));
await assert.rejects(fresh,/offline/);
const retry=load('alice');
assert.equal(calls.length,5,'failures do not poison subsequent loads');
reply(4,'alice'); await retry;
console.log('ok - notification requests coalesce in flight, isolate accounts/pages, timeout and retry');
