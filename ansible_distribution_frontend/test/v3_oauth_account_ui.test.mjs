import assert from 'node:assert/strict';
import { createForumUiApp } from '../src/forum_ui_app.mjs';
import { createPageController } from '../src/page_routes.mjs';
import { createSessionLifecycle } from '../src/session_lifecycle.mjs';
import { setCurrentLocale } from '../src/web_i18n.mjs';

setCurrentLocale('zh-Hant');
let tier = 0;
const calls = [];
const storage = { getItem: () => null, setItem() {}, removeItem() {} };
const lifecycle = createSessionLifecycle({ relayBaseUrl:'https://elix.cool', webOrigin:'https://elix.cool', storage,
  fetchImpl: async () => Response.json({account:{ did:'did:elix:oauth-ui',handle:'test',trust_tier:tier,verified_attributes:[] }}) });
const root = { innerHTML:'', listeners:new Map(), contains: node=>node?.parentElement===root,
  addEventListener:(name,callback)=>root.listeners.set(name,callback), removeEventListener(){} };
const windowLike={location:{hash:'#/sessions'},addEventListener(){},removeEventListener(){},clearInterval(){}};
const controller=createPageController({getCurrentHash:()=>windowLike.location.hash,sessionLifecycle:lifecycle,forumDataAdapter:{}});
const flow={ hasCallback:()=>true, complete:async ({accountDid})=>{assert.equal(accountDid,'did:elix:oauth-ui');tier=1;},
  start:async input=>{calls.push(input);throw new Error('nullifier_already_bound');} };
const integrityProvider={};
const app=createForumUiApp({root,windowLike,pageController:controller,sessionLifecycle:lifecycle,storage,oauthVerification:flow,integrityProvider});
await app.start();
assert.match(root.innerHTML,/Lv\.1 已驗證帳號/);
assert.match(root.innerHTML,/帳號驗證已完成/);
assert.doesNotMatch(root.innerHTML,/data-action="verify-oauth"/);
// Qualification expiry/revocation is reflected by a refreshed effective tier.
tier=0;
await root.listeners.get('click')({target:{parentElement:root,dataset:{action:'refresh-account'}},preventDefault(){}});
assert.match(root.innerHTML,/data-action="verify-oauth" data-provider="github"/);
const click=()=>root.listeners.get('click')({target:{parentElement:root,dataset:{action:'verify-oauth',provider:'github'}},preventDefault(){}});
await click();
assert.equal(calls[0].provider,'github');
assert.equal(calls[0].accountDid,'did:elix:oauth-ui');
assert.equal(calls[0].integrityProvider,integrityProvider);
assert.match(root.innerHTML,/已驗證電子郵件已綁定另一個 Elix 帳號/);
await click();
assert.equal(calls.length,2,'failed verification permits retry');
app.stop();
console.log('ok - OAuth account entry, callback qualification refresh, conflict presentation and retry');
