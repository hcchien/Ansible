import assert from 'node:assert/strict';

import { createForumUiApp } from '../src/forum_ui_app.mjs';
import { createFrontendFlowHarness } from '../src/integration_flow_harness.mjs';
import { createPageController } from '../src/page_routes.mjs';
import { PAGE_IDS, buildAppViewModel } from '../src/state_model.mjs';

const root = createFakeRoot();
const windowLike = createFakeWindow('#/', { dispatchesHashchange: false });
const harness = createFrontendFlowHarness({ routeHash: '#/', sessionMode: 'anonymous' });
const pageController = createPageController({ progressive: false,
  getCurrentHash: () => windowLike.location.hash,
  sessionLifecycle: harness.sessionLifecycle,
  forumDataAdapter: harness.forumDataAdapter,
});

const app = createForumUiApp({
  root,
  pageController,
  sessionLifecycle: harness.sessionLifecycle,
  storage: harness.storage,
  windowLike,
});

await app.start();
assert.match(root.innerHTML, /Local Forum Host/);
assert.match(root.innerHTML, /匿名/);
assert.match(root.innerHTML, /href="#\/login"/);
assert.match(root.innerHTML, /class="cols social-home mobile-focus-home"/);
assert.match(root.innerHTML, /data-feed-id="thread:fixture-thread"/);
assert.match(root.innerHTML, /class="mobile-focus-stage"/);
assert.match(root.innerHTML, /data-active-scene="personal"/);
assert.match(root.innerHTML, /mobile-tabbar/);
assert.doesNotMatch(root.innerHTML, /Mira Lin|FROM A FOLLOW|關於信任的地形|MURMUR · 0:38|AI · 橫向橋/);
assert.doesNotMatch(root.innerHTML, /RELAY · 來源|Relay 資料/);
assert.doesNotMatch(root.innerHTML, /Anonymous|Sign in|Read only|Open board/);

await root.listeners.get('click')({
  target: createContainedActionElement(root, 'select-scene', { scene: 'forum' }),
  preventDefault() {},
});
assert.match(root.innerHTML, /data-active-scene="forum"/);
assert.equal(harness.storage.getItem('elix.focus.active_scene'), 'forum');
await root.listeners.get('pointerdown')({
  target: createFocusStageElement(root),
  clientX: 110,
});
await root.listeners.get('pointerup')({
  target: createFocusStageElement(root),
  clientX: 250,
});
assert.match(root.innerHTML, /data-active-scene="personal"/);
assert.equal(harness.storage.getItem('elix.focus.active_scene'), 'personal');

await app.navigate('#/boards/general');
assert.match(root.innerHTML, /General/);
assert.match(root.innerHTML, /登入後發文/);
assert.match(root.innerHTML, /class="board-head"/);
assert.doesNotMatch(root.innerHTML, /Sign in to post|New thread/);

const postRoot = createFakeRoot();
const postWindow = createFakeWindow('#/boards/general', {
  dispatchesHashchange: false,
});
const postHarness = createFrontendFlowHarness({
  routeHash: '#/boards/general',
  sessionMode: 'approvedDid',
});
let submittedDraft = null;
const postingAdapter = {
  ...postHarness.forumDataAdapter,
  async submitThreadDraft(params) {
    submittedDraft = params;
    return {
      accepted: true,
      subjectDid: 'did:plc:fixture',
      trustTier: 'self_custody_did',
    };
  },
};
const postPageController = createPageController({ progressive: false,
  getCurrentHash: () => postWindow.location.hash,
  sessionLifecycle: postHarness.sessionLifecycle,
  forumDataAdapter: postingAdapter,
});
const postApp = createForumUiApp({
  root: postRoot,
  pageController: postPageController,
  sessionLifecycle: postHarness.sessionLifecycle,
  forumDataAdapter: postingAdapter,
  storage: postHarness.storage,
  windowLike: postWindow,
});
await postApp.start();
await postRoot.listeners.get('click')({
  target: createContainedActionElement(postRoot, 'new-thread', {
    boardId: 'general',
  }),
  preventDefault() {},
});
assert.match(postRoot.innerHTML, /data-thread-draft-form/);
assert.match(postRoot.innerHTML, /data-thread-draft-body/);
postRoot.listeners.get('input')({ target: { parentElement: postRoot, dataset: {threadDraftBody: ''}, value: 'Body preserved through review' } });

await postRoot.listeners.get('click')({
  target: createContainedActionElement(postRoot, 'submit-thread-draft', {
    boardId: 'general',
    title: 'Web posted thread',
  }),
  preventDefault() {},
});
assert.equal(submittedDraft, null);
assert.match(postRoot.innerHTML, /確認即將發布的討論串/);

await postRoot.listeners.get('click')({
  target: createContainedActionElement(postRoot, 'confirm-thread-draft', {
    boardId: 'general',
  }),
  preventDefault() {},
});
assert.equal(submittedDraft.title, 'Web posted thread');
assert.equal(submittedDraft.content, 'Body preserved through review');
assert.equal(submittedDraft.boardId, 'general');
assert.equal(submittedDraft.sessionViewModel.authenticated, true);
assert.match(postRoot.innerHTML, /已送出討論串/);
postRoot.listeners.get('input')({target:{parentElement:postRoot,dataset:{composeBody:''},value:'A new idea'}});
await postRoot.listeners.get('click')({target:createContainedActionElement(postRoot,'new-personal-post',{postType:'murmur'}),preventDefault(){}});
assert.doesNotMatch(postRoot.innerHTML, /data-thread-draft-title/);
assert.match(postRoot.innerHTML, /A new idea/);
assert.match(postRoot.innerHTML, /確認公開貼文/);
await postRoot.listeners.get('click')({target:createContainedActionElement(postRoot,'submit-thread-draft',{}),preventDefault(){}});
assert.match(postRoot.innerHTML, /確認公開貼文/);
await postRoot.listeners.get('click')({target:createContainedActionElement(postRoot,'confirm-thread-draft',{}),preventDefault(){}});
assert.equal(submittedDraft.type,'murmur');
assert.equal(submittedDraft.content,'A new idea');
const draftClick = (action, data = {}) => postRoot.listeners.get('click')({
  target: createContainedActionElement(postRoot, action, data), preventDefault() {},
});
const draftInput = (dataset, value) => postRoot.listeners.get('input')({
  target: {dataset, value, parentElement:postRoot},
});
await draftClick('new-poll', {boardId:'general'});
await draftClick('submit-thread-draft');
assert.match(postRoot.innerHTML, /請先填寫標題/);
draftInput({threadDraftTitle:''}, 'Pick one');
draftInput({threadDraftBody:''}, 'Poll details');
draftInput({threadDraftPollOption:'0'}, 'A & B');
await draftClick('submit-thread-draft');
assert.match(postRoot.innerHTML, /請至少填寫兩個投票選項/);
draftInput({threadDraftPollOption:'1'}, 'C');
draftInput({threadDraftPollDuration:''}, '');
await draftClick('add-poll-option');
draftInput({threadDraftPollOption:'2'}, 'D');
postWindow.confirm = () => false;
await draftClick('cancel-thread-draft');
assert.match(postRoot.innerHTML, /Poll details/);
await draftClick('submit-thread-draft');
assert.match(postRoot.innerHTML, /<li>A &amp; B<.li>/);
await draftClick('edit-thread-draft');
assert.match(postRoot.innerHTML, /value="D"/);
assert.match(postRoot.innerHTML, /value="" selected/);
draftInput({threadDraftPollOption:'2'}, 'Updated');
await draftClick('submit-thread-draft');
let writes = 0;
let finishPoll;
postingAdapter.submitThreadDraft = async draft => {
  writes++;
  submittedDraft = draft;
  return new Promise(resolve => { finishPoll = resolve; });
};
const pendingPoll = draftClick('confirm-thread-draft');
await draftClick('confirm-thread-draft');
assert.equal(writes, 1);
assert.equal(submittedDraft.content, 'Poll details');
assert.deepEqual(submittedDraft.poll.options.map(o => o.label), ['A & B','C','Updated']);
assert.equal(submittedDraft.poll.closes_at, undefined);
finishPoll({accepted:false});
await pendingPoll;
assert.match(postRoot.innerHTML, /返回編輯/);
assert.match(postRoot.innerHTML, /Updated/);
postApp.stop();

const replyRoot = createFakeRoot();
const replyWindow = createFakeWindow('#/boards/general/threads/thread-1', {
  dispatchesHashchange: false,
});
const replySession = {
  authenticated: true,
  subjectDid: 'did:elix:me',
  trustTier: 'self_custody_did',
  capabilities: { canPost: true, canReply: true },
};
const replyRoute = {
  pageId: PAGE_IDS.thread,
  params: { boardId: 'general', threadId: 'thread-1' },
};
const replyViewModel = buildAppViewModel({
  route: replyRoute,
  session: replySession,
  forum: {
    boards: [{ id: 'general', title: 'General' }],
    board: { id: 'general', title: 'General' },
    thread: {
      id: 'thread-1',
      title: 'Mention thread',
      authorDid: 'did:elix:author',
      posts: [],
    },
    capabilities: { canCreateThread: true, canReply: true },
  },
});
let submittedReply = null;
const replyAdapter = {
  async searchMentionActors({ query }) {
    assert.equal(query, 'ali');
    return [{ did: 'did:elix:alice', handle: 'alice.elix.cool', displayName: 'Alice' }];
  },
  async submitReplyDraft(params) {
    submittedReply = params;
    return { accepted: true };
  },
};
const replyPageController = {
  async loadCurrentRoute() {
    return { route: replyRoute, session: replySession, viewModel: replyViewModel };
  },
};
const replyApp = createForumUiApp({
  root: replyRoot,
  pageController: replyPageController,
  sessionLifecycle: {},
  forumDataAdapter: replyAdapter,
  storage: postHarness.storage,
  windowLike: replyWindow,
});
await replyApp.start();
assert.match(replyRoot.innerHTML, /data-reply-body/);
replyRoot.listeners.get('input')({
  target: {
    dataset: { replyBody: '' },
    value: 'Hello @',
    selectionStart: 7,
    selectionEnd: 7,
    parentElement: replyRoot,
  },
});
assert.match(replyRoot.innerHTML, /data-reply-mention-search/);
replyRoot.listeners.get('input')({
  target: { dataset: { replyMentionSearch: '' }, value: 'ali', parentElement: replyRoot },
});
await Promise.resolve();
await Promise.resolve();
assert.match(replyRoot.innerHTML, /Alice/);

const textarea = {
  value: 'Hello @',
  selectionStart: 7,
  selectionEnd: 7,
};
const replyForm = {
  querySelector(selector) {
    return selector === '[data-reply-body]' ? textarea : null;
  },
};
const selectMention = createContainedActionElement(replyRoot, 'select-reply-mention', {
  did: 'did:elix:alice',
  handle: 'alice.elix.cool',
  displayName: 'Alice',
});
selectMention.closest = (selector) => selector === '[data-action]' ? selectMention : replyForm;
await replyRoot.listeners.get('click')({ target: selectMention, preventDefault() {} });
assert.match(replyRoot.innerHTML, /Hello @Alice/);

const submitReply = createContainedActionElement(replyRoot, 'submit-reply-draft');
submitReply.closest = (selector) => selector === '[data-action]'
  ? submitReply
  : {
      querySelector() {
        return { value: 'Hello @Alice ' };
      },
    };
await replyRoot.listeners.get('click')({ target: submitReply, preventDefault() {} });
assert.equal(submittedReply.body, 'Hello @Alice');
assert.deepEqual(submittedReply.mentionDids, ['did:elix:alice']);
assert.deepEqual(submittedReply.mentions, [
  { did: 'did:elix:alice', token: '@Alice' },
]);
assert.equal(submittedReply.threadId, 'thread-1');
assert.match(replyRoot.innerHTML, /已送出回覆/);
assert.match(replyRoot.innerHTML, /data-reply-body/);
assert.doesNotMatch(replyRoot.innerHTML, /Hello @Alice/);
replyApp.stop();

for (const type of ['note', 'murmur', 'post']) {
  const contentRoot = createFakeRoot();
  const contentRoute = {pageId:PAGE_IDS.content,params:{type,id:'personal-1'}};
  const rootId = type === 'post' ? 'personal-root' : 'personal-1';
  const contentVm = buildAppViewModel({route:contentRoute,session:{...replySession,authRail:'v3_hosted'},
    forum:{boards:[{id:'unrelated-board'}],content:{entity_type:type,entity_id:'personal-1',thread_id:type === 'post' ? rootId : null,
      author_did:'did:author',payload:{content:'Original'}}}});
  let sent = null;
  const contentApp = createForumUiApp({root:contentRoot,
    pageController:{loadCurrentRoute:async()=>({route:contentRoute,session:contentVm.session,viewModel:contentVm})},
    sessionLifecycle:{},storage:postHarness.storage,
    windowLike:createFakeWindow(`#/content/${type}/personal-1`,{dispatchesHashchange:false}),
    forumDataAdapter:{submitReplyDraft:async params=>{sent=params;return {accepted:true};}}});
  await contentApp.start();

  assert.match(contentRoot.innerHTML,/data-reply-body/);
  const send = createContainedActionElement(contentRoot,'submit-reply-draft');
  send.closest = selector=>selector === '[data-action]' ? send : {querySelector:()=>({value:'Personal reply'})};
  await contentRoot.listeners.get('click')({target:send,preventDefault(){}});
  assert.equal(sent.threadId,rootId);
  assert.equal(sent.boardId,null);
  assert.equal(sent.body,'Personal reply');
  assert.equal(sent.sessionViewModel.authRail,'v3_hosted');
  assert.match(contentRoot.innerHTML,/已送出回覆/);
  contentApp.stop();
}


// Inline drafts survive refreshes and failures, but never cross post/account boundaries.
{
  const draftRoot = createFakeRoot();
  let account = {...replySession};
  let id = 'inline-note';
  let notify;
  let fail = true;
  let resolveWrite;
  let lastWrite;
  const makeState = () => {
    const route = {pageId:PAGE_IDS.content,params:{type:'note',id}};
    return {route,session:account,viewModel:buildAppViewModel({route,session:account,
      forum:{content:{entity_type:'note',entity_id:id,author_did:'did:other',payload:{content:'Original'}}}})};
  };
  const draftApp = createForumUiApp({root:draftRoot,
  draftLeaveDialog: async () => 'discard',
    pageController:{loadCurrentRoute:async()=>makeState(),subscribe:fn=>{notify=fn;return ()=>{};}},
    sessionLifecycle:{},storage:postHarness.storage,
    windowLike:createFakeWindow('#/content/note/inline-note',{dispatchesHashchange:false}),
    forumDataAdapter:{submitReplyDraft:async params=>{
      lastWrite=params;
      if (fail) throw new Error('temporary_failure');
      return new Promise(resolve=>{resolveWrite=resolve;});
    }}});
  const type = value => draftRoot.listeners.get('input')({target:{dataset:{replyBody:''},value,parentElement:draftRoot}});
  const click = action => draftRoot.listeners.get('click')({target:createContainedActionElement(draftRoot,action),preventDefault(){}});
  await draftApp.start();
  assert.match(draftRoot.innerHTML,/data-reply-body/);
  type('Keep across refresh');
  notify(makeState());
  assert.match(draftRoot.innerHTML,/Keep across refresh/);
  await click('submit-reply-draft');
  assert.equal(lastWrite.body,'Keep across refresh');
  assert.match(draftRoot.innerHTML,/Keep across refresh/);
  await click('cancel-reply-draft');
  assert.match(draftRoot.innerHTML,/data-reply-body/);
  assert.doesNotMatch(draftRoot.innerHTML,/Keep across refresh/);
  type('Pending old account');
  fail=false;
  const pending=click('submit-reply-draft');
  account={...account,subjectDid:'did:elix:next'};
  notify(makeState());
  assert.doesNotMatch(draftRoot.innerHTML,/Pending old account/);
  type('New account draft');
  resolveWrite({accepted:true});
  await pending;
  notify(makeState());
  assert.match(draftRoot.innerHTML,/New account draft/);
  id='another-note';
  notify(makeState());
  assert.doesNotMatch(draftRoot.innerHTML,/New account draft/);
  account={authenticated:false};
  notify(makeState());
  assert.doesNotMatch(draftRoot.innerHTML,/data-reply-body/);
  draftApp.stop();
}


await app.navigate('#/login');
assert.match(root.innerHTML, /產生登入 QR code/);
assert.match(root.innerHTML, /class="login-grid"/);

await app.startLogin();
assert.match(root.innerHTML, /用 Elix app 登入/);
assert.match(root.innerHTML, /wsc_fixture/);
assert.match(root.innerHTML, /class="challenge-payload-preview"/);
assert.match(root.innerHTML, /class="qr-code"/);
assert.match(root.innerHTML, /用 Elix app 核准/);
assert.match(root.innerHTML, /我已在 app 核准/);
assert.doesNotMatch(root.innerHTML, /data-action="start-login"/);
assert.doesNotMatch(root.innerHTML, /登入挑戰|建立挑戰|有效挑戰|Start app login|App login challenge|Scan with Elix app/);
assert.doesNotMatch(root.innerHTML, /Deep link|QR payload|Open in app/);
// This legacy test harness omits the bound Relay origin, so no app link is offered.
assert.doesNotMatch(root.innerHTML, /class="primary-action open-elix-app"/);

await app.pollLoginOnce();
assert.match(root.innerHTML, /自持有 DID/);
await app.navigate('#/sessions');
assert.match(root.innerHTML, /class="settings-home"/);
assert.match(root.innerHTML, /每版的光/);
await root.listeners.get('click')({
  target: createContainedActionElement(root, 'set-scene-theme', {
    scene: 'personal',
    theme: 'dark',
  }),
  preventDefault() {},
});
assert.match(root.innerHTML, /data-personal-theme="dark"/);
assert.equal(harness.storage.getItem('elix.focus.personal_theme'), 'dark');
await root.listeners.get('click')({
  target: createContainedActionElement(root, 'set-motion-mode', { motion: 'book' }),
  preventDefault() {},
});
assert.match(root.innerHTML, /data-motion-mode="book"/);
assert.equal(harness.storage.getItem('elix.focus.motion_mode'), 'book');

app.stop();

const hashRoot = createFakeRoot();
const hashWindow = createFakeWindow('#/', { dispatchesHashchange: true });
let routeLoadCount = 0;
const hashHarness = createFrontendFlowHarness({ routeHash: '#/', sessionMode: 'anonymous' });
const hashPageController = createPageController({ progressive: false,
  getCurrentHash: () => hashWindow.location.hash,
  sessionLifecycle: hashHarness.sessionLifecycle,
  forumDataAdapter: hashHarness.forumDataAdapter,
});
const countedPageController = {
  ...hashPageController,
  async loadCurrentRoute() {
    routeLoadCount += 1;
    return hashPageController.loadCurrentRoute();
  },
};
const hashApp = createForumUiApp({
  root: hashRoot,
  pageController: countedPageController,
  sessionLifecycle: hashHarness.sessionLifecycle,
  storage: hashHarness.storage,
  windowLike: hashWindow,
});
await hashApp.start();
assert.equal(routeLoadCount, 1);
await hashApp.navigate('#/boards/general');
assert.equal(routeLoadCount, 2);
assert.match(hashRoot.innerHTML, /General/);
hashApp.stop();

const failureRoot = createFakeRoot();
const failureWindow = createFakeWindow('#/login', { dispatchesHashchange: false });
const failureHarness = createFrontendFlowHarness({ routeHash: '#/login', sessionMode: 'anonymous' });
const failurePageController = createPageController({ progressive: false,
  getCurrentHash: () => failureWindow.location.hash,
  sessionLifecycle: failureHarness.sessionLifecycle,
  forumDataAdapter: failureHarness.forumDataAdapter,
});
const failureApp = createForumUiApp({
  root: failureRoot,
  pageController: failurePageController,
  sessionLifecycle: {
    ...failureHarness.sessionLifecycle,
    async pollLoginChallenge() {
      throw new Error('poll failed');
    },
  },
  storage: failureHarness.storage,
  windowLike: failureWindow,
});
await failureApp.start();
await failureApp.startLogin();
await assert.rejects(() => failureApp.pollLoginOnce(), /poll failed/);
assert.match(failureRoot.innerHTML, /Forum 錯誤/);
assert.match(failureRoot.innerHTML, /poll failed/);
await failureRoot.listeners.get('click')({
  target: createContainedActionElement(failureRoot, 'poll-login'),
  preventDefault() {},
});
assert.match(failureRoot.innerHTML, /poll failed/);
failureApp.stop();

const scopedRoot = createFakeRoot();
const scopedWindow = createFakeWindow('#/login', { dispatchesHashchange: false });
let outsideStarted = false;
const scopedHarness = createFrontendFlowHarness({ routeHash: '#/login', sessionMode: 'anonymous' });
const scopedPageController = createPageController({ progressive: false,
  getCurrentHash: () => scopedWindow.location.hash,
  sessionLifecycle: scopedHarness.sessionLifecycle,
  forumDataAdapter: scopedHarness.forumDataAdapter,
});
const outsideAction = createOutsideActionElement('start-login');
const scopedApp = createForumUiApp({
  root: scopedRoot,
  pageController: scopedPageController,
  sessionLifecycle: {
    ...scopedHarness.sessionLifecycle,
    async startAppLogin() {
      outsideStarted = true;
      return scopedHarness.sessionLifecycle.startAppLogin();
    },
  },
  storage: scopedHarness.storage,
  windowLike: scopedWindow,
});
await scopedApp.start();
await scopedRoot.listeners.get('click')({
  target: { closest: () => outsideAction },
  preventDefault() {
    throw new Error('outside action should not be handled');
  },
});
assert.equal(outsideStarted, false);
scopedApp.stop();

const moderationRoot = createFakeRoot();
const moderationWindow = createFakeWindow('#/moderation', { dispatchesHashchange: false });
const moderationHarness = createFrontendFlowHarness({
  routeHash: '#/moderation',
  sessionMode: 'approvedDid',
});
const moderationPageController = createPageController({ progressive: false,
  getCurrentHash: () => moderationWindow.location.hash,
  sessionLifecycle: moderationHarness.sessionLifecycle,
  forumDataAdapter: moderationHarness.forumDataAdapter,
});
const moderationApp = createForumUiApp({
  root: moderationRoot,
  pageController: moderationPageController,
  sessionLifecycle: moderationHarness.sessionLifecycle,
  forumDataAdapter: moderationHarness.forumDataAdapter,
  storage: moderationHarness.storage,
  windowLike: moderationWindow,
});

await moderationApp.start();
assert.match(moderationRoot.innerHTML, /板務主控台/);
assert.match(moderationRoot.innerHTML, /待處理檢舉 · 3/);
assert.match(moderationRoot.innerHTML, /data-mod-action="dismiss_report"/);
assert.match(moderationRoot.innerHTML, /處理紀錄/);

await moderationRoot.listeners.get('click')({
  target: createContainedActionElement(moderationRoot, 'moderation-action', {
    modAction: 'lock_thread',
    reportId: '42',
    targetRef: 'thread-9',
    boardId: 'general',
    reasonCode: 'harassment',
  }),
  preventDefault() {},
});
assert.match(moderationRoot.innerHTML, /已記錄板務動作/);
assert.match(moderationRoot.innerHTML, /鎖定討論串/);

// Both the button and the enclosing case have data-report-id. Only the
// case contains the moderator's public reason picker.
const privateButton = createContainedActionElement(moderationRoot, 'moderation-action', {
  modAction: 'lock_thread', reportId: '43', targetRef: 'thread-9',
  boardId: 'general', reasonCode: 'suspected_misinformation',
});
const submitted = [];
const originalSubmit = moderationHarness.forumDataAdapter.submitModerationAction;
moderationHarness.forumDataAdapter.submitModerationAction = async (params) => {
  submitted.push(params);
  return params;
};
privateButton.closest = (selector) => selector === 'article[data-report-id]'
  ? { querySelector: () => ({ value: 'spam' }) } : privateButton;
await moderationRoot.listeners.get('click')({ target: privateButton, preventDefault() {} });
assert.equal(submitted[0].reasonCode, 'spam');
privateButton.dataset.modAction = 'dismiss_report';
await moderationRoot.listeners.get('click')({ target: privateButton, preventDefault() {} });
assert.equal(submitted[1].reasonCode, 'other');
moderationHarness.forumDataAdapter.submitModerationAction = originalSubmit;

await moderationApp.navigate('#/boards/general');
await moderationRoot.listeners.get('click')({
  target: createContainedActionElement(moderationRoot, 'submit-report', {
    targetKind: 'thread',
    targetRef: 'thread-9',
    boardId: 'general',
    reasonCode: 'spam',
  }),
  preventDefault() {},
});
assert.match(moderationRoot.innerHTML, /已送出檢舉/);

await moderationRoot.listeners.get('click')({
  target: createContainedActionElement(moderationRoot, 'submit-report', {
    targetKind: 'thread',
    targetRef: 'thread-9',
    boardId: 'general',
    reasonCode: 'other',
    note: '',
  }),
  preventDefault() {},
});
assert.match(moderationRoot.innerHTML, /檢舉未送出|選擇「其他」時/);
moderationApp.stop();

// V3 state must survive the controller-to-renderer boundary.
for (const mode of ['login', 'register']) {
  const authRoot = createFakeRoot();
  const authWindow = createFakeWindow('#/login');
  const authHarness = createFrontendFlowHarness({ routeHash: '#/login', sessionMode: 'anonymous' });
  let finishAuth;
  let signalAuthStarted;
  const authStarted = new Promise(resolve => { signalAuthStarted = resolve; });
  let called;
  let integrityCalls = 0;
  const lifecycle = {
    ...authHarness.sessionLifecycle,
    registerV3WithPasskey: async (args) => {
      args.clientIntegrity = await args.getClientIntegrity();
      called = { mode: 'register', args };
      signalAuthStarted();
      return new Promise((resolve, reject) => { finishAuth = reject; });
    },
    loginV3WithPasskey: async (args) => {
      args.clientIntegrity = await args.getClientIntegrity();
      called = { mode: 'login', args };
      signalAuthStarted();
      return new Promise((resolve, reject) => { finishAuth = reject; });
    },
  };
  const authApp = createForumUiApp({
    root: authRoot,
    windowLike: authWindow,
    storage: authHarness.storage,
    sessionLifecycle: lifecycle,
    integrityProvider: {
      async execute(action) {
        integrityCalls += 1;
        assert.equal(action, mode === 'register' ? 'auth_register' : 'auth_login');
        return { platform: 'web_recaptcha', token: 'fresh-test-token' };
      },
    },
    pageController: createPageController({ progressive: false,
      getCurrentHash: () => authWindow.location.hash,
      sessionLifecycle: lifecycle,
      forumDataAdapter: authHarness.forumDataAdapter,
    }),
  });
  await authApp.start();
  assert.match(authRoot.innerHTML, /data-v3-auth-mode="register"/);
  const toggle = () => authRoot.listeners.get('click')({
    target: createContainedActionElement(authRoot, 'toggle-v3-auth-mode'),
    preventDefault() {},
  });
  await toggle();
  assert.match(authRoot.innerHTML, /data-v3-auth-mode="login"/);
  assert.doesNotMatch(authRoot.innerHTML, /name="handle"/);
  await toggle();
  assert.match(authRoot.innerHTML, /data-v3-auth-mode="register"/);
  if (mode === 'login') await toggle();
  const form = {
    parentElement: authRoot,
    dataset: { v3AuthMode: mode },
    matches: (selector) => selector === '[data-v3-passkey-form]',
    querySelector: (selector) => selector === '[name="handle"]' && mode === 'register' ? { value: 'alice' } : null,
  };
  const submit = () => authRoot.listeners.get('submit')({ target: form, preventDefault() {} });
  const pending = submit();
  assert.match(authRoot.innerHTML, /aria-busy="true"/);
  assert.match(authRoot.innerHTML, /type="submit" disabled/);
  assert.match(authRoot.innerHTML, /驗證中/);
  await toggle();
  await submit(); // A duplicate event must not launch a second ceremony.
  await authStarted;
  assert.equal(integrityCalls, 1);
  assert.equal(called.mode, mode);
  assert.equal(called.args.clientIntegrity.token, 'fresh-test-token');
  assert.match(authRoot.innerHTML, new RegExp(`data-v3-auth-mode="${mode}"`));
  finishAuth(Object.assign(new Error('cancelled'), { name: 'NotAllowedError' }));
  await pending;
  assert.match(authRoot.innerHTML, /aria-busy="false"/);
  assert.doesNotMatch(authRoot.innerHTML, /type="submit" disabled/);
  assert.match(authRoot.innerHTML, /Passkey 操作已取消或逾時/);
  if (mode === 'register') assert.match(authRoot.innerHTML, /value="alice"/);
  authApp.stop();
}

// Missing integrity setup is visible, and never sends a placeholder proof.
{
  const authRoot = createFakeRoot();
  const authWindow = createFakeWindow('#/login');
  const authHarness = createFrontendFlowHarness({ routeHash: '#/login', sessionMode: 'anonymous' });
  let calls = 0;
  const lifecycle = { ...authHarness.sessionLifecycle, registerV3WithPasskey: async () => { calls += 1; } };
  const authApp = createForumUiApp({
    root: authRoot, windowLike: authWindow, storage: authHarness.storage,
    sessionLifecycle: lifecycle,
    pageController: createPageController({ progressive: false, getCurrentHash: () => authWindow.location.hash,
      sessionLifecycle: lifecycle, forumDataAdapter: authHarness.forumDataAdapter }),
  });
  await authApp.start();
  await authRoot.listeners.get('submit')({
    preventDefault() {},
    target: { parentElement: authRoot, dataset: { v3AuthMode: 'register' },
      matches: (selector) => selector === '[data-v3-passkey-form]',
      querySelector: (selector) => selector === '[name="handle"]' ? { value: 'alice' } : null },
  });
  assert.equal(calls, 0);
  assert.match(authRoot.innerHTML, /網站尚未設定安全驗證/);
  assert.match(authRoot.innerHTML, /value="alice"/);
  authApp.stop();
}

console.log('ok - forum UI app controller');

function createFakeRoot() {
  return {
    innerHTML: '',
    listeners: new Map(),
    contains(node) {
      let current = node;
      while (current) {
        if (current === this) return true;
        current = current.parentElement;
      }
      return false;
    },
    addEventListener(type, listener) {
      this.listeners.set(type, listener);
    },
    removeEventListener(type, listener) {
      if (this.listeners.get(type) === listener) {
        this.listeners.delete(type);
      }
    },
  };
}

function createFakeWindow(hash, { dispatchesHashchange = false } = {}) {
  const listeners = new Map();
  const location = {};
  Object.defineProperty(location, 'hash', {
    get() {
      return hash;
    },
    set(value) {
      const previousHash = hash;
      hash = value;
      if (dispatchesHashchange && previousHash !== value) {
        listeners.get('hashchange')?.();
      }
    },
  });

  return {
    dispatchesHashchange,
    location,
    listeners,
    addEventListener(type, listener) {
      this.listeners.set(type, listener);
    },
    removeEventListener(type, listener) {
      if (this.listeners.get(type) === listener) {
        this.listeners.delete(type);
      }
    },
    setInterval() {
      return 1;
    },
    clearInterval() {},
  };
}

function createContainedActionElement(root, action, dataset = {}) {
  return {
    dataset: { ...dataset, action },
    parentElement: root,
  };
}

function createOutsideActionElement(action) {
  return {
    dataset: { action },
    parentElement: null,
  };
}

function createFocusStageElement(root) {
  const stage = {
    className: 'mobile-focus-stage',
    parentElement: root,
  };

  return {
    parentElement: stage,
    closest(selector) {
      return selector === '.mobile-focus-stage' ? stage : null;
    },
  };
}

// Pending and rejected first loads must always leave visible UI.
const startupRoot = createFakeRoot();
let rejectStartup;
const pendingStartup = new Promise((_, reject) => { rejectStartup = reject; });
const startupApp = createForumUiApp({
  root: startupRoot,
  pageController: { loadCurrentRoute: () => pendingStartup },
  sessionLifecycle: {}, storage: harness.storage,
  windowLike: createFakeWindow('#/'),
});
const startup = startupApp.start();
assert.match(startupRoot.innerHTML, /role="status"/);
assert.match(startupRoot.innerHTML, /正在載入/);
rejectStartup(new TypeError('network unavailable'));
await assert.rejects(startup, /network unavailable/);
assert.match(startupRoot.innerHTML, /retry-current-page/);
assert.doesNotMatch(startupRoot.innerHTML, /aria-busy="true"/);
startupApp.stop();
console.log('ok - initial loading and failure keep the page visible');

// Click the rendered choice: select, switch, toggle off, then select again.
const reactionRoot = createFakeRoot();
const reactionSession = {authenticated:true,authRail:'v3_hosted',subjectDid:'did:viewer',capabilities:{canReact:true}};
let currentReaction = null;
const reactionCalls = [];
const reactionApp = createForumUiApp({root:reactionRoot,sessionLifecycle:{},
 windowLike:createFakeWindow('#/'),pageController:{async loadCurrentRoute(){
  const route={pageId:PAGE_IDS.home,params:{}};
  const forum={publicFeed:{items:[{entity_type:'note',entity_id:'n',payload:{content:'Test'},
   comment_count:0,reaction_count:currentReaction ? 1 : 0,my_reaction:currentReaction}]}};
  return {route,session:reactionSession,forum,viewModel:buildAppViewModel({route,session:reactionSession,forum})};
 }},forumDataAdapter:{async submitReaction(params){
  reactionCalls.push(params);
  currentReaction=params.reactionType ? {id:'mine',revision:'revision-'+reactionCalls.length,authorDid:'did:viewer',reactionType:params.reactionType} : null;
 }}});
await reactionApp.start();
for (const type of ['happy','angry','angry','happy']) {
 const tag=reactionRoot.innerHTML.match(new RegExp('<button[^>]*data-reaction-type="'+type+'"[^>]*>'))[0];
 const attr=name=>tag.match(new RegExp(name+'="([^"]*)"'))?.[1] ?? null;
 const element=createContainedActionElement(reactionRoot,'react',{
  boardId:attr('data-board-id'),targetType:attr('data-target-type'),targetId:attr('data-target-id'),
  reactionType:type,existingId:attr('data-existing-id'),revision:attr('data-revision')});
 element.getAttribute=attr;
 await reactionRoot.listeners.get('click')({target:element,preventDefault(){}});
 assert.doesNotMatch(reactionRoot.innerHTML,/data-reaction-type="remove"/);
}
assert.deepEqual(reactionCalls.map(p=>p.reactionType),['happy','angry',null,'happy']);
assert.deepEqual(reactionCalls.map(p=>p.existingId),[null,'mine','mine',null]);
assert.deepEqual(reactionCalls.map(p=>p.expectedPreviousRevision),[null,'revision-1','revision-2',null]);
assert.match(reactionRoot.innerHTML,/data-reaction-type="happy" aria-pressed="true"/);
reactionApp.stop();
console.log('ok - rendered reaction choices select, replace, toggle off and reselect');
