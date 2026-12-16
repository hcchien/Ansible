import test from 'node:test';
import assert from 'node:assert/strict';
import {createForumDataAdapter} from '../src/forum_data_adapter.mjs';
import {createPageController, parseRoute} from '../src/page_routes.mjs';
import {renderPageBody} from '../src/forum_page_renderers.mjs';
import {fetchTimelineFeed} from '../src/appview_client.mjs';
import {setCurrentLocale} from '../src/web_i18n.mjs';
setCurrentLocale('en');
const session = {authenticated:true, authRail:'v3_hosted', subjectDid:'did:elix:alice', capabilities:{}};
const boards = [{board_id:1,hosted_board_id:'general',title:'General'}, {board_id:2,hosted_board_id:'science',title:'Science'}];
const tick = () => new Promise(resolve => setTimeout(resolve, 0));
const deferred = () => {let resolve; return {promise:new Promise(r=>resolve=r),resolve};};
function setup(fetchImpl) {
  const adapter=createForumDataAdapter({relayBaseUrl:'https://fixture.test',storage:null,fetchImpl,
    forumHostClient:{fetchForumHostInfo:async()=>({}), fetchHostedBoards:async()=>({boards})},
    appViewClient:{fetchBoardFeed:async()=>({items:[]}), fetchEngagement:async()=>({items:[]})}});
  adapter.loadNotifications=async()=>({items:[]});
  const controller=createPageController({forumDataAdapter:adapter, sessionLifecycle:{restore:async()=>({viewModel:session})}});
  return {adapter,controller};
}

test('directory renders before subscriptions; categorizes canonical IDs and renders toggles on board detail', async()=>{
  const pending=deferred();
  const {controller}=setup(async(url,opts)=>{assert.match(url,/board-subscriptions$/);assert.equal(opts.credentials,'same-origin');return pending.promise;});
  const initial=await controller.loadRoute(parseRoute('#/boards'));
  assert.equal(initial.viewModel.boards.length,2);
  assert.match(renderPageBody(initial.viewModel),/Loading subscriptions/);
  pending.resolve(new Response(JSON.stringify({board_ids:['general']}))); await tick(); await tick();
  const vm=controller.getState().viewModel;
  const html=renderPageBody(vm);
  assert.match(html,/Subscribed boards/);assert.match(html,/Other boards/);
  assert.match(html,/data-board-id="general"\s+data-subscribed="true"/);
  assert.match(html,/data-board-id="science"\s+data-subscribed="false"/);
  assert.match(renderPageBody({...vm,page:{id:'board'},board:vm.boards[0]}),/data-action="toggle-board-subscription"/);
});

test('load errors never claim unsubscribed; writes are explicit authenticated idempotent set operations', async()=>{
  const calls=[]; const {adapter,controller}=setup(async(url,opts)=>{
    calls.push({url,opts});
    if(opts.method==='GET') return new Response('{}',{status:503});
    const b=JSON.parse(opts.body);return new Response(JSON.stringify(b));
  });
  await controller.loadRoute(parseRoute('#/boards'));await tick();await tick();
  assert.equal(controller.getState().viewModel.subscriptions.status,'error');
  const html=renderPageBody(controller.getState().viewModel);
  assert.match(html,/Subscriptions unavailable/);assert.doesNotMatch(html,/data-action="toggle-board-subscription"/);
  for (const subscribed of [true,false]) {
    await adapter.setBoardSubscription({boardId:'general',subscribed,sessionViewModel:session});
    assert.equal(calls.at(-1).opts.credentials,'same-origin');
    assert.deepEqual(JSON.parse(calls.at(-1).opts.body),{board_id:'general',subscribed});
  }
  await assert.rejects(adapter.setBoardSubscription({boardId:'general',subscribed:true,sessionViewModel:{authenticated:false}}));
});

test('private home uses authenticated V3 endpoint; public hints stay anonymous',async()=>{
  for(const authenticatedHome of [false,true]) {
    await fetchTimelineFeed({appViewBaseUrl:'https://fixture.test',readerDid:session.subjectDid,authenticatedHome,includeEngagement:false,
      fetchImpl:async(url,opts)=>{
        assert.equal(new URL(url).pathname,authenticatedHome?'/api/v3/home':'/api/v1/home');
        assert.equal(opts.credentials,authenticatedHome?'same-origin':'omit');
        assert.equal(new URL(url).searchParams.get('include_engagement'),'false');
        return new Response(JSON.stringify({items:[]}));
      }});
  }
});

test('late subscription response from a previous route cannot replace current account state',async()=>{
  const pending=deferred();let who=session;
  const {adapter}=setup(async()=>pending.promise);
  const controller=createPageController({forumDataAdapter:adapter,sessionLifecycle:{restore:async()=>({viewModel:who})}});
  await controller.loadRoute(parseRoute('#/boards'));
  who={authenticated:false};await controller.loadRoute(parseRoute('#/boards'));
  pending.resolve(new Response(JSON.stringify({board_ids:['general']})));await tick();await tick();
  assert.equal(controller.getState().viewModel.subscriptions.status,'signed_out');
  assert.deepEqual(controller.getState().viewModel.subscriptions.boardIds,[]);
});

test('clicking subscription controls updates both directory and detail after server confirmation',async()=>{
  const {createForumUiApp}=await import('../src/forum_ui_app.mjs');
  const selected=new Set();
  const {adapter}=setup(async(url,opts)=>{
    if(opts.method==='GET') return new Response(JSON.stringify({board_ids:[...selected]}));
    const body=JSON.parse(opts.body);
    if(body.subscribed) selected.add(body.board_id);else selected.delete(body.board_id);
    return new Response(JSON.stringify(body));
  });
  const lifecycle={restore:async()=>({viewModel:session})};
  const win={dispatchesHashchange:false,location:{hash:'#/boards'},addEventListener(){},removeEventListener(){},setInterval(){return 1;},clearInterval(){}};
  const root={innerHTML:'',listeners:new Map(),contains(node){return node.parentElement===this;},
    addEventListener(type,fn){this.listeners.set(type,fn);},removeEventListener(type){this.listeners.delete(type);}};
  const controller=createPageController({forumDataAdapter:adapter,sessionLifecycle:lifecycle,getCurrentHash:()=>win.location.hash});
  const app=createForumUiApp({root,pageController:controller,sessionLifecycle:lifecycle,forumDataAdapter:adapter,windowLike:win});
  try {
    await app.start();await tick();await tick();
    await root.listeners.get('click')({preventDefault(){},target:{parentElement:root,dataset:{action:'toggle-board-subscription',boardId:'general',subscribed:'false'}}});
    await tick();await tick();
    assert.deepEqual([...selected],['general']);
    assert.match(root.innerHTML,/data-board-id="general"\s+data-subscribed="true"/);
    await app.navigate('#/boards/1');await tick();await tick();
    assert.match(root.innerHTML,/data-board-id="general"\s+data-subscribed="true"/);
    await root.listeners.get('click')({preventDefault(){},target:{parentElement:root,dataset:{action:'toggle-board-subscription',boardId:'general',subscribed:'true'}}});
    await tick();await tick();
    assert.equal(selected.size,0);
    assert.match(root.innerHTML,/data-board-id="general"\s+data-subscribed="false"/);
  } finally {app.stop();}
});
