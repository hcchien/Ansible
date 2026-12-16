import assert from 'node:assert/strict';
import test from 'node:test';
import {createForumDataAdapter} from '../src/forum_data_adapter.mjs';
import {createPageController, parseRoute, routeToHash} from '../src/page_routes.mjs';
import {renderPageBody} from '../src/forum_page_renderers.mjs';
import {fetchEngagement, fetchTimelineFeed, fetchThreadFeed, fetchBoardFeed, fetchAuthorTimeline} from '../src/appview_client.mjs';

const deferred = () => { let resolve, reject; const promise = new Promise((a,b) => {resolve=a;reject=b;}); return {promise,resolve,reject}; };
const tick = () => new Promise(resolve => setImmediate(resolve));
const session = {authenticated:true,authRail:'v3_hosted',subjectDid:'did:viewer',capabilities:{canReact:true,canReply:true}};
const post = {entity_type:'note',entity_id:'one',publication_id:'pub',author_did:'did:author',payload:{content:'Visible immediately'},engagement_loaded:false};
const stat = {...post,reaction_count:3,comment_count:7,engagement_loaded:true,my_reaction:{id:'mine',revision:'r1',authorDid:'did:viewer',reactionType:'happy'}};
function setup({feed = async () => ({items:[post]}), engagement = async () => ({items:[stat]}), host = async () => ({}), boards = async () => ({boards:[]}), thread = async () => ({items:[]}), fetchImpl = async url => {assert.match(url,/\/api\/v3\/content\//); return new Response(JSON.stringify({content:post}));}} = {}) {
  const adapter = createForumDataAdapter({relayBaseUrl:'https://fixture.test',storage:null,fetchImpl,
    forumHostClient:{fetchForumHostInfo:host,fetchHostedBoards:boards},
    appViewClient:{fetchTimelineFeed:feed,fetchEngagement:engagement,fetchThreadFeed:thread}});
  // Notifications are unrelated to the timing tests; covered by route tests.
  adapter.loadNotifications = async () => ({items:[],unreadCount:2});
  const controller = createPageController({forumDataAdapter:adapter,sessionLifecycle:{restore:async()=>({viewModel:session})}});
  return {adapter,controller};
}

test('content renders before metadata and one batched stats request; independent results merge', async () => {
  const metadata = deferred(), stats = deferred(); let calls=0;
  const {controller} = setup({host:()=>metadata.promise, engagement:args=>{calls++;assert.deepEqual(args.targets,[{entity_type:'note',entity_id:'one'}]);assert.equal(args.viewerDid,'did:viewer');return stats.promise;}});
  const initial = await controller.loadRoute(parseRoute('#/'));
  assert.equal(initial.viewModel.publicFeed.items[0].payload.content,'Visible immediately');
  assert.equal(initial.viewModel.boards.length,0);
  const html = renderPageBody(initial.viewModel);
  assert.match(html,/<span class="c">–<\/span>/);
  assert.doesNotMatch(html,/data-action="react"/);
  await tick(); assert.equal(calls,1);
  stats.resolve({items:[stat]}); await tick();
  assert.equal(controller.getState().viewModel.publicFeed.items[0].reaction_count,3);
  assert.equal(controller.getState().viewModel.notifications.unreadCount,0);
  metadata.resolve({display_name:'Metadata arrived'}); await tick();
  assert.equal(controller.getState().viewModel.host.displayName,'Metadata arrived');
  assert.equal(controller.getState().viewModel.publicFeed.items[0].comment_count,7);
  assert.match(renderPageBody(controller.getState().viewModel),/data-existing-id="mine"/);
});

test('failed stats retain content and unknown counts with a retry action', async () => {
  const {controller}=setup({engagement:async()=>{throw new Error('offline');}});
  await controller.loadRoute(parseRoute('#/')); await tick();
  const state=controller.getState();
  assert.equal(state.viewModel.publicFeed.items.length,1);
  assert.equal(state.viewModel.publicFeed.items[0].reaction_count,undefined);
  assert.equal(state.viewModel.engagementUnavailable,true);
  assert.match(renderPageBody(state.viewModel),/data-action="retry-current-page"/);
});

test('late stats and late initial pages cannot replace a newer route/session', async () => {
  const stats=deferred(); const {controller}=setup({engagement:()=>stats.promise});
  await controller.loadRoute(parseRoute('#/'));
  await controller.loadRoute(parseRoute('#/login'));
  stats.resolve({items:[stat]}); await tick();
  assert.equal(controller.getState().route.pageId,'login');
  assert.equal(controller.getState().session.authenticated,false);
  const feed=deferred(); const slow=setup({feed:()=>feed.promise}).controller;
  const pending=slow.loadRoute(parseRoute('#/')); await tick();
  await slow.loadRoute(parseRoute('#/about'));
  feed.resolve({items:[post]}); await pending; await tick();
  assert.equal(slow.getState().route.pageId,'faq');
});

test('a pending aggregate cannot overwrite a reaction mutation', async () => {
  const stats=deferred(); const {controller,adapter}=setup({engagement:()=>stats.promise,
    fetchImpl:async()=>new Response(JSON.stringify({accepted:true,publication_id:'new',entity_id:'new-reaction'}))});
  await controller.loadRoute(parseRoute('#/')); await tick();
  await adapter.submitReaction({targetType:'note',targetId:'one',reactionType:'angry',sessionViewModel:session});
  stats.resolve({items:[stat]}); await tick();
  assert.equal(controller.getState().forum.publicFeed.items[0].my_reaction,undefined);
});

test('detail renders root before replies and fetches exactly one cursor page', async () => {
  const replies=deferred(); let calls=0;
  const {controller}=setup({thread:args=>{
    calls++;assert.equal(args.cursor,'55');assert.equal(args.limit,50);
    assert.equal(args.includeEngagement,false);assert.equal(args.contentOnly,true);
    return replies.promise;
  }});
  const route=parseRoute('#/content/note/one?cursor=55');
  assert.equal(routeToHash(route),'#/content/note/one?cursor=55');
  const state=await controller.loadRoute(route);
  assert.equal(state.viewModel.content.entity_id,'one');
  assert.equal(state.viewModel.repliesLoading,true);
  replies.resolve({items:[{...post,entity_type:'post',entity_id:'reply'}],has_more:true,next_cursor:40});
  await tick();
  assert.equal(calls,1);
  assert.equal(controller.getState().viewModel.contentReplies.length,1);
  assert.match(renderPageBody(controller.getState().viewModel),/cursor=40/);
});

test('light API flags, bounded batch and public viewer hint use the read transport', async () => {
  let call;
  const fetchImpl=async(url,options)=>{call={url:new URL(url),options};return new Response('{"items":[]}');};
  await fetchTimelineFeed({appViewBaseUrl:'https://fixture.test',fetchImpl,includeEngagement:false,readerDid:'did:viewer'});
  assert.equal(call.url.searchParams.get('include_engagement'),'false');
  for (const fetchPage of [fetchThreadFeed, fetchBoardFeed]) {
    await fetchPage({appViewBaseUrl:'https://fixture.test',fetchImpl,includeEngagement:false,contentOnly:true,rootsOnly:true,boardId:'b',threadId:'one'});
    assert.equal(call.url.searchParams.get('include_engagement'),'false');
    assert.equal(call.url.searchParams.get('content_only'),'true');
    if (fetchPage === fetchBoardFeed) assert.equal(call.url.searchParams.get('roots_only'),'true');
  }
  await fetchAuthorTimeline({appViewBaseUrl:'https://fixture.test',fetchImpl,includeEngagement:false,did:'did:author'});
  assert.equal(JSON.parse(call.options.body).include_engagement,false);
  await fetchEngagement({appViewBaseUrl:'https://fixture.test',fetchImpl,targets:[{entity_type:'note',entity_id:'one'}],viewerDid:'did:viewer'});
  assert.equal(call.url.pathname,'/api/v1/engagement');
  assert.equal(call.options.credentials,'omit');
  assert.equal(JSON.parse(call.options.body).viewer,'did:viewer');
  await assert.rejects(fetchEngagement({targets:Array(101).fill({})}),/engagement_batch_too_large/);
});

test('board cards render before directory metadata without inventing zero counts', async () => {
  const metadata=deferred();
  const boardPost={...post,entity_type:'thread',locked:true,lock_reason_code:'spam',board_id:'general',payload:{title:'Board first',content:'Board body'}};
  const adapter=createForumDataAdapter({relayBaseUrl:'https://fixture.test',storage:null,
    forumHostClient:{fetchForumHostInfo:()=>metadata.promise,fetchHostedBoards:async()=>({boards:[{board_id:'general',title:'General'}]})},
    appViewClient:{fetchBoardFeed:async args=>{assert.equal(args.contentOnly,true);assert.equal(args.rootsOnly,true);return {items:[boardPost]};},fetchEngagement:async()=>({items:[]})}});
  const controller=createPageController({forumDataAdapter:adapter,sessionLifecycle:{restore:async()=>({viewModel:session})}});
  const initial=await controller.loadRoute(parseRoute('#/boards/general'));
  const html=renderPageBody(initial.viewModel);
  assert.match(html,/Board body/);
  assert.match(html,/is-locked/);
  assert.equal((html.match(/<span class="c">–<\/span>/g) ?? []).length,2);
  assert.doesNotMatch(html,/data-action="react"/);
  metadata.resolve({}); await tick();
  assert.equal(controller.getState().viewModel.board.title,'General');
});

test('thread detail reads current V3 root and paints replies before their statistics', async () => {
  const replies=deferred(), replyStats=deferred();
  const root={...post,entity_type:'thread',board_id:'general',thread_id:'one',locked:true,lock_reason_code:'spam'};
  let statsCalls=0;
  const {controller}=setup({
    fetchImpl:async url=>{assert.match(url,/\/api\/v3\/content\/thread\/one$/);return new Response(JSON.stringify({content:root}));},
    thread:()=>replies.promise,
    engagement:async()=>{statsCalls++;return statsCalls===1 ? {items:[]} : replyStats.promise;},
  });
  const initial=await controller.loadRoute(parseRoute('#/boards/general/threads/one'));
  assert.equal(initial.viewModel.thread.id,'one');
  assert.equal(initial.viewModel.thread.locked,true);
  replies.resolve({items:[{...post,entity_type:'post',entity_id:'reply',payload:{threadId:'one',content:'Reply is visible'}}],has_more:false});
  await tick();
  assert.equal(controller.getState().viewModel.thread.posts[0].content,'Reply is visible');
  assert.equal(controller.getState().viewModel.repliesLoading,false);
  replyStats.resolve({items:[{entity_type:'post',entity_id:'reply',reaction_count:4,comment_count:0,my_reaction:null,engagement_loaded:true}]});
  await tick();
  assert.equal(controller.getState().viewModel.thread.posts[0].reactionCount,4);
});


test('comment permalink opens the exact comment rather than falling back to home', async () => {
  const id='f62c47d9-daa8-4951-9e74-68cf2dba65c2';
  const root='f84b2d67-dffb-44af-92ed-2fc71939f551';
  const comment={...post,entity_type:'comment',entity_id:id,thread_id:root,payload:{content:'Linked comment'}};
  let homeReads=0;
  const {controller}=setup({
    feed:async()=>{homeReads++;return {items:[]};},
    fetchImpl:async url=>{
      assert.equal(new URL(url).pathname,`/api/v3/content/comment/${id}`);
      return new Response(JSON.stringify({content:comment}));
    },
    thread:async args=>{assert.equal(args.threadId,root);return {items:[comment]};},
    engagement:async()=>({items:[]}),
  });
  const state=await controller.loadRoute(parseRoute(`#/content/comment/${id}`));
  assert.equal(state.route.pageId,'content');
  assert.equal(state.viewModel.content.entity_id,id);
  assert.match(renderPageBody(state.viewModel),/Linked comment/);
  await tick();
  assert.equal(homeReads,0);
  assert.equal(controller.getState().viewModel.contentReplies.length,0);
});
