import assert from 'node:assert/strict';
import {createNotificationPoller,normalizeNotificationPollInterval} from '../src/notification_polling.mjs';
import {createPageController} from '../src/page_routes.mjs';
import {DEFAULT_SESSION_VIEW_MODEL} from '../src/session_lifecycle.mjs';
let callback;let interval;let clears=0;let calls=0;let finish;
const timers={setInterval(fn,ms){callback=fn;interval=ms;return 1;},clearInterval(){clears++;}};
const poller=createNotificationPoller({timers,refresh:()=>{calls++;return new Promise(resolve=>{finish=resolve;});}});
poller.start();poller.start();
assert.equal(interval,300000);
assert.equal(calls,0,'initial render does not fetch notifications');
const running=callback();await callback();assert.equal(calls,1,'slow requests do not overlap across ticks');
finish();await running;
poller.stop();await callback();assert.equal(calls,1);assert.equal(clears,1);
assert.equal(normalizeNotificationPollInterval(60000),60000);
assert.equal(normalizeNotificationPollInterval('bad'),300000);
assert.equal(normalizeNotificationPollInterval(0),300000);
let notifications=0;
let session={...DEFAULT_SESSION_VIEW_MODEL,authenticated:true,subjectDid:'alice'};
const adapter={loadForumHome:async()=>({boards:[]}),loadDiscoveryPage:async()=>({}),
  loadBoardPage:async()=>({}),loadThreadPage:async()=>({}),
  loadNotifications:async()=>{notifications++;return {items:[],unreadCount:3};}};
const controller=createPageController({sessionLifecycle:{restore:async()=>({viewModel:session})},forumDataAdapter:adapter});
for(const pageId of ['home','boards','board','thread','discover','home']) await controller.loadRoute({pageId,params:{}});
assert.equal(notifications,0,'ordinary navigation never triggers notification API calls');
await controller.refreshNotifications();assert.equal(notifications,1);
await controller.loadRoute({pageId:'boards',params:{}});
assert.equal(notifications,1);assert.equal(controller.getState().viewModel.notifications.unreadCount,3);
await controller.loadRoute({pageId:'notifications',params:{}});assert.equal(notifications,2,'explicit notification-page visits fetch fresh data');
session={...session,subjectDid:'bob'};await controller.loadRoute({pageId:'boards',params:{}});
assert.equal(controller.getState().viewModel.notifications.unreadCount,0,'account changes clear the previous badge');
console.log('ok - five-minute configurable polling is independent of rendering/navigation and clears on account change');

// A background update preserves the rendered page and active editor DOM.
const {createForumUiApp}=await import('../src/forum_ui_app.mjs');
let listener, writes=0, uiTick;
const badge={textContent:'',hidden:true};
const root={set innerHTML(value){writes++;},get innerHTML(){return '';},
  addEventListener(){},removeEventListener(){},
  querySelectorAll(selector){return selector==='[data-notification-count]'?[badge]:[];}};
const current=controller.getState();
const fakeController={loadCurrentRoute:async()=>current,getState:()=>current,
  subscribe(fn){listener=fn;return ()=>{};},refreshNotifications:async()=>{
    listener({...current,viewModel:{...current.viewModel,notifications:{items:[],unreadCount:7}}},{kind:'notifications'});
  }};
const ui=createForumUiApp({root,pageController:fakeController,storage:null,
  windowLike:{location:{hash:'#/boards'},addEventListener(){},removeEventListener(){},
    setInterval(fn){uiTick=fn;return 1;},clearInterval(){}}});
await ui.start();const rendered=writes;await uiTick();
assert.equal(writes,rendered,'polling must not replace page DOM');
assert.equal(badge.textContent,'7');assert.equal(badge.hidden,false);ui.stop();
