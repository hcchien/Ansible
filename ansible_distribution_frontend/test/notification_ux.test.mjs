import assert from 'node:assert/strict';
import {createForumUiApp} from '../src/forum_ui_app.mjs';
import {createPageController} from '../src/page_routes.mjs';
import {renderPageBody} from '../src/forum_page_renderers.mjs';
import {DEFAULT_SESSION_VIEW_MODEL} from '../src/session_lifecycle.mjs';
import {setCurrentLocale} from '../src/web_i18n.mjs';

setCurrentLocale('zh-Hant');
const session = {...DEFAULT_SESSION_VIEW_MODEL, authenticated:true, subjectDid:'alice'};
let offline = false;
const cursors = [];
const hash = '#/notifications?cursor=older';
const controller = createPageController({
  getCurrentHash: () => hash,
  sessionLifecycle: {restore:async () => ({viewModel:session})},
  forumDataAdapter: {
    loadForumHome: async () => ({boards:[]}),
    loadNotifications: async ({cursor}) => {
      cursors.push(cursor);
      if (offline) throw new Error('offline');
      return {items:[{id:'1', type:'new_follower', actorHandle:cursor || 'alice', targetType:'profile',
        targetId:'1', createdAt:'2026-12-01T00:00:00Z', isRead:false}], unreadCount:1};
    },
  },
});
const frames = [];
controller.subscribe(state => frames.push(renderPageBody(state.viewModel)));
await controller.loadRoute({pageId:'notifications', params:{}});
assert.match(frames[0], /role="status"/);
assert.doesNotMatch(frames[0], /目前沒有通知/);
assert.match(frames.at(-1), /visually-hidden">未讀/);
offline = true;
await controller.refreshNotifications();
assert.match(frames.at(-1), /通知暫時無法載入/);
assert.match(frames.at(-1), /<strong>alice<\/strong>/);
await controller.loadRoute({pageId:'notifications', params:{cursor:'older'}});
assert.doesNotMatch(frames.at(-1), /<strong>alice<\/strong>|目前沒有通知/);
assert.match(frames.at(-1), /重試/);
assert.match(frames.at(-1), /最新通知/);
console.log('ok - notification loading, unread and failure states stay scoped to the current page');

let click;
const root = {
  addEventListener(type, handler) { if (type === 'click') click = handler; },
  removeEventListener() {},
};
const ui = createForumUiApp({
  root, pageController:controller, storage:null,
  windowLike:{location:{hash}, addEventListener(){}, removeEventListener(){},
    setInterval(){return 1;}, clearInterval(){}},
});
await ui.start();
offline = false;
for (const action of ['refresh-notifications', 'mark-all-notifications-read']) {
  const before = cursors.length;
  await click({target:{dataset:{action}, parentElement:root}, preventDefault(){}});
  assert.equal(cursors.length, before + 1);
  assert.equal(cursors.at(-1), 'older');
}
ui.stop();
console.log('ok - retry and mark all read stay on older notifications');
