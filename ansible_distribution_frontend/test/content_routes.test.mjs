import assert from 'node:assert/strict';
import {parseRoute, routeToHash} from '../src/page_routes.mjs';
import {buildAppViewModel, PAGE_IDS} from '../src/state_model.mjs';
import {renderPageBody} from '../src/forum_page_renderers.mjs';
const route = {pageId: PAGE_IDS.content, params: {type: 'murmur', id: 'a b'}};
assert.deepEqual(parseRoute('#/content/murmur/a%20b'), route);
assert.equal(routeToHash(route), '#/content/murmur/a%20b');
const html = renderPageBody(buildAppViewModel({route, forum: {content: {entity_type: 'murmur', entity_id: 'a b', author_did: 'did:a', sig_verified: true, payload: {body: '<script>hello</script>\n完整原文'}}, contentReplies: [{author_did: 'did:b', payload: {content: '回覆全文'}}]}}));
assert.match(html, /完整原文/);
assert.match(html, /回覆全文/);
assert.match(html, /&lt;script&gt;/);
assert.doesNotMatch(html, /<script>/);
assert.match(html, /class="content-info"/);
assert.match(html, /內容自發布後未被更改（由 Elix 伺服器驗證）/);
assert.doesNotMatch(html, /pk-pill|signed · PK/);
assert.match(html, /#\/content\/murmur\/a%20b/);
const missing = renderPageBody(buildAppViewModel({route, forum: {content: null, error: {type: 'not_found', message: 'Unavailable'}}}));
assert.match(missing, /data-action="retry-current-page"/);
console.log('ok - standalone content routes preserve exact identity, full text, replies and trust explanation');

for (const type of ['thread', 'note', 'murmur', 'post', 'comment']) {
  const permalink = `#/content/${type}/item-1`;
  assert.deepEqual(parseRoute(permalink), {pageId:PAGE_IDS.content,params:{type,id:'item-1'}});
  assert.equal(routeToHash(parseRoute(permalink)),permalink);
  const item = {entity_type:type,entity_id:'item-1',thread_id:type === 'post' ? 'root-1' : null,
    author_did:'did:author',payload:{content:'Public body'}};
  const session = {authenticated:true,authRail:'v3_hosted',subjectDid:'did:viewer',capabilities:{canReply:true}};
  const vm = buildAppViewModel({route:{pageId:PAGE_IDS.content,params:{type,id:'item-1'}},session,forum:{content:item}});
  const target = type === 'post' ? 'root-1' : 'item-1';
  assert.match(renderPageBody(vm), /data-reply-body/);
  assert.doesNotMatch(renderPageBody(vm), /data-action="open-reply-draft"/);
  assert.ok(renderPageBody(vm).includes(`data-thread-id="${target}"`));
  const expanded = renderPageBody(vm, {replyDraft:{threadId:target,body:'Draft <text>'}});
  assert.match(expanded, /data-reply-body/);
  assert.match(expanded, /Draft &lt;text&gt;/);
  assert.match(expanded, /data-action="submit-reply-draft"/);
  assert.doesNotMatch(renderPageBody({...vm,session:{authenticated:false}}),/data-reply-body/);
  assert.doesNotMatch(renderPageBody({...vm,content:{...item,locked:true}}),/data-reply-body/);
}
console.log('ok - personal content reply composers preserve roots and require write capability');
