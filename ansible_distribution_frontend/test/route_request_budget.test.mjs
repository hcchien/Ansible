import assert from 'node:assert/strict';
import {createPageController} from '../src/page_routes.mjs';
import {DEFAULT_SESSION_VIEW_MODEL} from '../src/session_lifecycle.mjs';
let releaseOld;
const oldSession=new Promise(resolve=>{releaseOld=resolve;});
let restores=0;
const calls=[];
const controller=createPageController({sessionLifecycle:{restore:()=>++restores===1?oldSession:Promise.resolve({viewModel:DEFAULT_SESSION_VIEW_MODEL})},
  forumDataAdapter:{loadForumHome:async options=>{calls.push(options);return {boards:[]};}},
});
const old=controller.loadRoute({pageId:'home',params:{}});
await controller.loadRoute({pageId:'boards',params:{}});
releaseOld({viewModel:DEFAULT_SESSION_VIEW_MODEL});
await old;
assert.equal(restores,2,'every active URL still checks its session');
assert.equal(calls.length,1,'a superseded session lookup cannot start stale feed/metadata requests');
assert.equal(calls[0].includePublicFeed,false);
assert.equal(controller.getState().route.pageId,'boards');
console.log('ok - superseded navigation cannot start API fan-out after session restoration');
