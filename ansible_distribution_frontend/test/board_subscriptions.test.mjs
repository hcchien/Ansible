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

test('private profile subscription uses only the hosted account and never publishes a follow', async () => {
  const did = 'did:elix:legacy';
  const {adapter} = setup(async (url, options) => {
    assert.equal(new URL(url).pathname, '/api/v3/private-authors');
    assert.equal(options.credentials, 'same-origin');
    assert.equal(options.method, 'POST');
    const data = JSON.parse(options.body);
    assert.equal(data.expected_author_did, session.subjectDid);
    assert.equal(data.author_did, did);
    return Response.json({author_did:did,subscribed:data.subscribed ?? false});
  });
  for (const subscribed of [undefined,true,false]) {
    assert.equal(await adapter.privateAuthor({did,sessionViewModel:session,subscribed}), subscribed ?? false);
  }
  await assert.rejects(adapter.privateAuthor({did:session.subjectDid,sessionViewModel:session}));
  const vm = {session,route:parseRoute('#/profiles/did%3Aelix%3Alegacy'),profile:{did,handle:'author'},privateAuthor:true};
  assert.match(renderPageBody(vm), /Stop private follow/);
  assert.doesNotMatch(renderPageBody({...vm,session:{authenticated:false}}), /toggle-private-author/);
});

test('profile action changes the authenticated feed and supports undo', async()=>{
  const {createForumUiApp} = await import('../src/forum_ui_app.mjs');
  const did='did:elix:legacy';
  const item={entity_type:'murmur',entity_id:'one',author_did:did,author_handle:'legacy.elix.cool',
    payload:{body:'Private feed example',content:'Private feed example'}};
  const hash='#/profiles/'+encodeURIComponent(did);
  let active=false;
  const adapter=createForumDataAdapter({
    relayBaseUrl:'https://fixture.test',appViewBaseUrl:'https://fixture.test',storage:null,
    forumHostClient:{fetchForumHostInfo:async()=>({}),fetchHostedBoards:async()=>({boards})},
    fetchImpl:async(url,opts)=>{
      const path=new URL(url).pathname;
      if(path==='/api/v3/private-authors'){
        const body=JSON.parse(opts.body);
        active=body.subscribed ?? active;
        return Response.json({author_did:did,subscribed:active});
      }
      if(path==='/api/v3/home'){
        assert.equal(opts.credentials,'same-origin');
        return Response.json({items:active?[item]:[]});
      }
      if(path.startsWith('/api/v1/profiles/'))return Response.json({did,handle:item.author_handle});
      return Response.json({items:path==='/api/v1/timeline'?[item]:[],board_ids:[]});
    },
  });
  adapter.loadNotifications=async()=>({items:[]});
  const lifecycle={restore:async()=>({viewModel:session})};
  const win={dispatchesHashchange:false,location:{hash},addEventListener(){},removeEventListener(){},setInterval(){return 1;},clearInterval(){}};
  const root={innerHTML:'',listeners:new Map(),contains(node){return node.parentElement===this;},
    addEventListener(type,fn){this.listeners.set(type,fn);},removeEventListener(type){this.listeners.delete(type);}};
  const controller=createPageController({forumDataAdapter:adapter,sessionLifecycle:lifecycle,getCurrentHash:()=>win.location.hash});
  const app=createForumUiApp({root,pageController:controller,sessionLifecycle:lifecycle,forumDataAdapter:adapter,windowLike:win});
  try {
    await app.start();
    for(const next of [true,false]){
      await app.navigate(hash);await tick();await tick();
      assert.equal(root.innerHTML.includes('toggle-private-author'),true);
      await root.listeners.get('click')({preventDefault(){},target:{parentElement:root,dataset:{action:'toggle-private-author',did,owner:session.subjectDid}}});
      await tick();await tick();
      assert.equal(active,next);
      await app.navigate('#/');await tick();await tick();
      assert.equal(root.innerHTML.includes('Private feed example'),next);
    }
  } finally { app.stop(); }
});

test('sessions reads only own receipt and offers a static claim link without credentials', async()=>{
  const calls=[];
  const {controller,adapter}=setup(async(url,opts)=>{
    calls.push([url,opts.credentials,opts.method]);
    return Response.json({target_did:session.subjectDid,claims:[{source_did:'did:elix:oldprivate'}]});
  });
  await controller.loadRoute(parseRoute('#/sessions')); await tick(); await tick();
  const html=renderPageBody(controller.getState().viewModel);
  assert.equal(calls.length,1);
  assert.match(calls[0][0],/legacy-claim$/);
  assert.equal(calls[0][1],'same-origin');
  assert.equal(calls[0][2]??'GET','GET');
  assert.match(html,/href="elix:\/\/claim-v2"/);
  assert.match(html,/Account linked/);
  assert.doesNotMatch(html,/oldprivate/);
  await assert.rejects(adapter.loadLegacyClaims('did:elix:bob'),/account_changed/);
});
