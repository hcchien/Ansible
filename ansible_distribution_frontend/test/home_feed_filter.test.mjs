
import test from 'node:test';
import assert from 'node:assert/strict';
import {createForumDataAdapter} from '../src/forum_data_adapter.mjs';
import {createPageController} from '../src/page_routes.mjs';
import {createForumUiApp} from '../src/forum_ui_app.mjs';
import {renderPageBody} from '../src/forum_page_renderers.mjs';
import {setCurrentLocale, t as translate} from '../src/web_i18n.mjs';

const account = name => ({authenticated:true, authRail:'v3_hosted', subjectDid:'did:elix:' + name, capabilities:{}});
const alice = account('alice'), bob = account('bob'), guest = {authenticated:false, capabilities:{}};
const tick = async () => { for (let i=0;i<4;i++) await new Promise(r=>setTimeout(r,0)); };
const rows = Array.from({length:80}, (_,i) => ({
  entity_type:'note', entity_id:'n'+(80-i), log_id:80-i, author_did:'did:elix:author',
  created_at:'2026-12-16T00:00:00Z', trust_tier:i%3, payload:{body:'Item '+(80-i)}, engagement_loaded:false,
}));

async function setup(t, {initial='#/', session=alice, hold=false, stored={}}={}) {
  let who=session;
  let shouldHold=hold;
  const accountListeners=new Set();
  const lifecycle={
    getState(){return {status:who.authenticated?'authenticated':'signed_out',viewModel:who};},
    onAccountChange(fn){accountListeners.add(fn);return ()=>accountListeners.delete(fn);},
    async restore(){for(const fn of accountListeners)fn();return lifecycle.getState();},
    async revokeCurrentSession(){setSession(guest);},
  };
  function setSession(next){who=next;for(const fn of accountListeners)fn();}

  const entries=[{hash:initial,state:null}];
  let index=0;
  const events=new Map();
  const reads=[], held=[];
  const location={
    get hash(){return entries[index].hash;},
    set hash(value){
      if(value===entries[index].hash)return;
      entries.splice(index+1);
      entries.push({hash:value,state:null});
      index=entries.length-1;
      queueMicrotask(()=>{void events.get('hashchange')?.();});
    },
  };
  const history={
    get state(){return entries[index].state;},
    replaceState(state,_title,url){
      entries[index].state=state;
      if(url!=null)entries[index].hash=url;
    },
  };
  const data=new Map(Object.entries(stored));
  const storage={getItem:k=>data.get(k)??null,setItem:(k,v)=>data.set(k,String(v)),removeItem:k=>data.delete(k)};
  const adapter=createForumDataAdapter({
    relayBaseUrl:'https://fixture.test',appViewBaseUrl:'https://fixture.test',storage,
    forumHostClient:{fetchForumHostInfo:async()=>({}),fetchHostedBoards:async()=>({boards:[]})},
    fetchImpl:async(input,opts={})=>{
      const url=new URL(input);
      if(['/api/v3/home','/api/v1/home','/api/v1/explore'].includes(url.pathname)){
        const p=url.searchParams;
        reads.push({path:url.pathname,p,signal:opts.signal,who:who.subjectDid??null});
        const min=Number(p.get('min_trust_tier')??0);
        const visible=rows.filter(row=>row.trust_tier>=min && (!p.has('cursor')||row.log_id<Number(p.get('cursor'))));
        const items=visible.slice(0,Number(p.get('limit'))).map(row=>({...row,payload:{body:(who.subjectDid??'guest')+' '+row.payload.body}}));
        const body={items,next_cursor:items.at(-1)?.log_id??null,has_more:visible.length>items.length};
        // Deliberately ignore abort here to prove that stale responses are ignored too.
        if(shouldHold){shouldHold=false;await new Promise(resolve=>held.push(resolve));}
        return Response.json(body);
      }
      return Response.json({items:[],board_ids:[]});
    },
  });
  adapter.loadNotifications=async()=>({items:[]});
  const win={location,history,addEventListener(type,fn){events.set(type,fn);},removeEventListener(type){events.delete(type);},
    setInterval(){return 1;},clearInterval(){}};
  const root={innerHTML:'',listeners:new Map(),contains(node){return node?.parentElement===this;},
    addEventListener(type,fn){this.listeners.set(type,fn);},removeEventListener(type){this.listeners.delete(type);}};
  const controller=createPageController({forumDataAdapter:adapter,sessionLifecycle:lifecycle,getCurrentHash:()=>location.hash||'#/',historyLike:history});
  const app=createForumUiApp({root,pageController:controller,sessionLifecycle:lifecycle,forumDataAdapter:adapter,storage,windowLike:win});
  t.after(()=>{for(const release of held.splice(0))release();app.stop();});
  await app.start();await tick();

  function controls(){
    const nav=root.innerHTML.match(/<nav class="feed-controls"[\s\S]*?<\/nav>/)?.[0]??'';
    return [...nav.matchAll(/<a\b([^>]*)>([^<]*)<\/a>/g)].map(m=>({
      attrs:m[1],label:m[2],href:m[1].match(/href="([^"]*)"/)[1].replaceAll('&amp;','&'),
      selected:/aria-current="true"/.test(m[1]),
    }));
  }
  async function click(label,{extra={},wait=true}={}){
    const control=controls().find(c=>c.label===label);
    assert.ok(control,'missing control '+label+' in '+JSON.stringify(controls()));
    let prevented=false;
    const target={parentElement:root,dataset:{},href:control.href,
      closest(selector){return selector==='[data-feed-control]'?target:null;},
      getAttribute(name){return name==='href'?control.href:null;}};
    const pending=root.listeners.get('click')({type:'click',button:0,target,preventDefault(){prevented=true;},...extra});
    if(!prevented && !extra.metaKey)location.hash=control.href;
    if(wait){await pending;await tick();}
    return {prevented,pending,href:control.href};
  }
  async function go(hash){location.hash=hash;await tick();}
  async function back(i){index=i;void events.get('hashchange')?.();await tick();}
  return {controller,app,root,reads,held,storage,data,location,entries,controls,click,go,back,setSession,
    holdNext(){shouldHold=true;},selected(){return controls().filter(c=>c.selected).map(c=>c.label);}};
}

function assertDefaultRead(read){
  assert.equal(read.p.has('min_trust_tier'),false);
  assert.equal(read.p.has('sort'),false);
  assert.equal(read.p.has('cursor'),false);
}
setCurrentLocale('zh-Hant');

test('home defaults to all posts and chronological order, with a 10-row first page',async t=>{
  setCurrentLocale('zh-Hant');
  for(const session of [guest,alice]){
    const h=await setup(t,{session});
    assert.equal(h.reads.length,1);
    assertDefaultRead(h.reads[0]);
    assert.equal(h.reads[0].p.get('limit'),'10');
    assert.deepEqual(h.controls().map(c=>c.label),['最新','驗證優先','全部','只看 Lv.2']);
    assert.deepEqual(h.selected(),['最新','全部']);
  }
});

test('each change makes one server-filtered request and preserves independent sort and filter',async t=>{
  setCurrentLocale('zh-Hant');
  const h=await setup(t);
  await h.click('只看 Lv.2');
  assert.equal(h.reads.length,2);
  assert.equal(h.reads[1].path,'/api/v3/home');
  assert.equal(h.reads[1].p.get('min_trust_tier'),'2');
  assert.equal(h.reads[1].p.has('sort'),false);
  assert.deepEqual(h.selected(),['最新','只看 Lv.2']);
  assert.equal(h.controller.getState().viewModel.publicFeed.items.length,10);
  assert.ok(h.controller.getState().viewModel.publicFeed.items.every(i=>i.trust_tier===2));

  await h.click('驗證優先');
  assert.equal(h.reads.length,3);
  assert.equal(h.reads[2].p.get('sort'),'human_weighted');
  assert.equal(h.reads[2].p.get('min_trust_tier'),'2');

  await h.click('只看 Lv.2');
  await h.click('驗證優先');
  assert.equal(h.reads.length,3,'selecting the current option does not refetch');

  const next=h.controller.getState().viewModel.publicFeed.nextCursor;
   await h.go('#/?'+new URLSearchParams({sort:'human_weighted',min_trust_tier:'2',cursor:String(next)}));
  assert.equal(h.reads.length,4);
  assert.equal(h.reads.at(-1).p.get('limit'),'50');
  assert.equal(h.reads.at(-1).p.get('min_trust_tier'),'2');

  await h.click('全部');
  assert.equal(h.reads.length,5);
  assert.equal(h.reads.at(-1).p.has('min_trust_tier'),false);
  assert.equal(h.reads.at(-1).p.has('cursor'),false);
  assert.equal(h.reads.at(-1).p.get('sort'),'human_weighted');

  await h.click('最新');
  assert.equal(h.reads.length,6);
  assertDefaultRead(h.reads.at(-1));

  const modified=await h.click('只看 Lv.2',{extra:{metaKey:true}});
  assert.equal(modified.prevented,false,'modified clicks can open a new tab');
  assert.equal(h.reads.length,6);
});

test('repeated click while a change is loading does not start another request',async t=>{
  setCurrentLocale('zh-Hant');
  const h=await setup(t);
  h.holdNext();
  const first=await h.click('只看 Lv.2');
  assert.equal(h.reads.length,2);
  const again=await h.click('只看 Lv.2');
  assert.equal(again.prevented,true);
  assert.equal(h.reads.length,2);
  h.held.shift()();
  await first.pending;await tick();
  assert.deepEqual(h.selected(),['最新','只看 Lv.2']);
});

test('switching again cancels the previous request and ignores its late response',async t=>{
  setCurrentLocale('zh-Hant');
  const h=await setup(t);
  h.holdNext();
  await h.click('只看 Lv.2');
  const old=h.reads[1];
  assert.equal(old.signal.aborted,false);
  await h.click('驗證優先');
  assert.equal(old.signal.aborted,true);
  assert.equal(h.reads.length,3);
  assert.equal(h.reads[2].p.get('sort'),'human_weighted');
  h.held.shift()();await tick();
  assert.deepEqual(h.selected(),['驗證優先','全部']);
  assert.equal(h.controller.getState().route.params.sort,'human_weighted');
  assert.equal(h.reads.length,3);
});

test('logout resets the filter and sorting, including browser back navigation',async t=>{
  setCurrentLocale('zh-Hant');
  const h=await setup(t,{initial:'#/?sort=human_weighted&min_trust_tier=2'});
  assert.deepEqual(h.selected(),['驗證優先','只看 Lv.2']);
  await h.go('#/about');
  await h.back(0);
  assert.deepEqual(h.selected(),['驗證優先','只看 Lv.2'],'same account keeps its choice');

  const before=h.reads.length;
  h.setSession(guest);
  await h.app.loadCurrentRoute();await tick();
  assert.equal(h.reads.length,before+1);
  assertDefaultRead(h.reads.at(-1));
  assert.equal(h.location.hash,'#/');
  assert.deepEqual(h.selected(),['最新','全部']);

  h.setSession(alice);
  await h.go('#/?min_trust_tier=2');
  // The first navigation after a switch is reset even if its URL carried a filter.
  assertDefaultRead(h.reads.at(-1));
  await h.go('#/?min_trust_tier=2');
  assert.equal(h.reads.at(-1).p.get('min_trust_tier'),'2');
  const filteredIndex=h.entries.length-1;
  await h.go('#/about');
  h.setSession(guest);
  await h.app.loadCurrentRoute();await tick();
  await h.back(filteredIndex);
  assertDefaultRead(h.reads.at(-1));
  assert.equal(h.location.hash,'#/');
});

test('sign-out and session revocation actions return to the default home feed',async t=>{
  setCurrentLocale('zh-Hant');
  for(const action of ['signOut','revokeSession']){
    const h=await setup(t,{initial:'#/?sort=human_weighted&min_trust_tier=2'});
    await h.app[action]();await tick();
    assert.equal(h.location.hash,'#/');
    assertDefaultRead(h.reads.at(-1));
    assert.deepEqual(h.selected(),['最新','全部']);
    assert.equal(h.reads.length,2);
  }
});

test('account switch aborts an in-flight filtered feed and never shows the previous account data',async t=>{
  setCurrentLocale('zh-Hant');
  const h=await setup(t);
  h.holdNext();
  await h.click('只看 Lv.2');
  const old=h.reads.at(-1);
  h.setSession(bob);
  assert.equal(old.signal.aborted,true);
  await h.app.loadCurrentRoute();await tick();
  assertDefaultRead(h.reads.at(-1));
  assert.equal(h.reads.at(-1).who,'did:elix:bob');
  const count=h.reads.length;
  h.held.shift()();await tick();
  const html=h.root.innerHTML;
  assert.doesNotMatch(html,/did:elix:alice Item/);
  assert.match(html,/did:elix:bob Item/);
  assert.deepEqual(h.selected(),['最新','全部']);
  assert.equal(h.reads.length,count);
});

test('guest filter is not stored for or restored after login',async t=>{
  setCurrentLocale('zh-Hant');
  const h=await setup(t,{session:guest,initial:'#/?sort=human_weighted&min_trust_tier=2'});
  assert.equal(h.reads[0].path,'/api/v1/explore');
  assert.equal(h.reads[0].p.get('min_trust_tier'),'2');
  assert.equal(h.storage.getItem('elix.login.return_route'),'#/');
  await h.go('#/login');
  h.setSession(bob);
  // Even a legacy stored route cannot carry the guest choice into the account.
  await h.go('#/?min_trust_tier=2&sort=human_weighted');
  assertDefaultRead(h.reads.at(-1));
  assert.deepEqual(h.selected(),['最新','全部']);
  for(const [key,value] of h.data){
    assert.doesNotMatch(value,/min_trust_tier|human_weighted/,key);
  }
});

test('filter copy is available in Traditional Chinese and English',async t=>{
  const h=await setup(t,{initial:'#/?min_trust_tier=2'});
  try{
    for(const [locale,labels,explanation] of [
      ['zh-Hant',['最新','驗證優先','全部','只看 Lv.2'],'只顯示目前為 Lv.2 證件驗證的作者，不包含 Lv.1。這只改變你看到的內容，不代表這些內容正確。'],
      ['en',['Latest','Verification first','All','Lv.2 only'],'Shows only authors with current Lv.2 ID verification; Lv.1 is not included. This only changes what you see and does not mean the content is correct.'],
    ]){
      setCurrentLocale(locale);
      const html=renderPageBody(h.controller.getState().viewModel);
      const nav=html.match(/<nav class="feed-controls"[\s\S]*?<\/nav>/)?.[0]??'';
      const actual=[...nav.matchAll(/<a\b[^>]*>([^<]*)<\/a>/g)].map(m=>m[1]);
      assert.deepEqual(actual,labels);
      assert.ok(nav.includes(explanation));
      assert.match(nav,/role="group"/);
      assert.doesNotMatch(html,/僅已驗證真人|Verified humans only/);
      assert.equal(translate('feed.verifiedExplanation',{},locale),locale==='en'?'Verification level first, then publication order.':'先依驗證等級，再依發布順序排序。');
    }
  }finally{setCurrentLocale('zh-Hant');}
  });
