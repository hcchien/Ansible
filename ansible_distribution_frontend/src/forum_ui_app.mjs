import { createReportDialog } from './report_dialog.mjs';
import { PRIVATE_REPORT_REASON_CODES, REPORT_REASON_CODES } from './moderation_model.mjs';
import { mountCommunityAccount } from './community_account.mjs';
import {createNotificationPoller} from './notification_polling.mjs';
import { normalizeFrontendError } from './error_taxonomy.mjs';
import { renderPageBody } from './forum_page_renderers.mjs';
import { renderAppShell } from './forum_shell_renderer.mjs';
import { moderationActionLabel, publicReasonLabel } from './forum_ui_text.mjs';
import { buildAppViewModel, initialAppState, PAGE_IDS } from './state_model.mjs';
import { createComposerCache } from './v3_composer_cache.mjs';
import { getCurrentLocale, t } from './web_i18n.mjs';
import { buildRecaptchaProof } from './v3_client_integrity.mjs';
import {
  activeMentionDids,
  activeMentionReferences,
  insertMentionAtSelection,
  mentionToken,
} from './web_mentions.mjs';

const UI_STORAGE_KEYS = Object.freeze({
  activeScene: 'elix.focus.active_scene',
  personalTheme: 'elix.focus.personal_theme',
  forumTheme: 'elix.focus.forum_theme',
  motionMode: 'elix.focus.motion_mode',
  coachmarkDismissed: 'elix.focus.coachmark_dismissed',
});

const DEFAULT_UI_PREFERENCES = Object.freeze({
  activeScene: 'personal',
  personalTheme: 'auto',
  forumTheme: 'auto',
  motionMode: 'book',
  coachmarkDismissed: false,
});

export function createForumUiApp({
  communitySession = null,
  root,
  pageController,
  sessionLifecycle,
  forumDataAdapter = null,
  reportClient = null,
  integrityProvider = null,
  oauthVerification = null,
  storage,
  windowLike = globalThis.window,
  notificationPollIntervalMs,
  draftStorage,
  draftController = null,
  draftLeaveDialog = null,
  onLogoutDraftChoice = null,
}) {
  let closeCommunity;
  let state = initialAppState();
  let loginState = null;
  let uiError = null;
  let uiNotice = null;
  let threadDraft = null;
  let composeBody = '';
  let composeAuthor;
  let homeSlot;
  const copy = (zh, en) => getCurrentLocale().startsWith('zh') ? zh : en;
  const cache = createComposerCache(draftStorage, updateDraftStatus);
  // Server draft sync runtime is loaded lazily (external module, not in the
  // main bundle) once a signed-in V3 account uses a composer.
  let draftSyncRuntime = null;
  let draftSyncLoading = null;
  const DRAFT_SYNC_MODULE = '/src/v3_draft_sync_runtime.mjs';

  function updateDraftStatus(slot) {
    if (!slot) return;
    const name = slot === threadDraft?.slot ? 'thread' : slot === replyDraft?.slot ? 'reply'
      : slot === homeSlot ? 'home' : null;
    const label = name && root?.querySelector?.('[data-draft-status="' + name + '"]');
    if (!label) return;
    const sync = draftSyncRuntime?.bridge?.statusFor?.(slot) ?? '';
    const c = draftSyncRuntime?.copy;
    const syncText = c && ({
      synced: c.synced, syncOff: c.off, syncUnavailable: c.unavailable, syncFailed: c.failed,
      syncConflict: c.conflict, locked: c.locked, undecryptable: c.undecryptable,
    })[sync];
    label.textContent = ({
      saving: copy('正在儲存…', 'Saving…'),
      saved: syncText || copy('草稿已加密儲存在此裝置', 'Draft saved encrypted on this device'),
      restored: syncText || copy('已恢復此裝置的草稿', 'Draft restored from this device'),
      failed: copy('無法存取本機草稿，請先複製內容', 'Local storage unavailable. Copy your text before leaving.'),
    })[slot.status] ?? '';
    const host = label.parentElement;
    if (host && (sync === 'locked' || sync === 'undecryptable')) {
      let btn = host.querySelector?.('[data-draft-unlock]');
      if (!btn && c) {
        btn = label.ownerDocument.createElement('button');
        btn.type = 'button';
        btn.className = 'draft-link-btn';
        btn.setAttribute('data-draft-unlock', sync);
        btn.textContent = sync === 'locked' ? c.unlock : c.setup;
        btn.onclick = async () => {
          const owner = currentSessionViewModel()?.subjectDid;
          await draftSyncRuntime?.runtime?.unlock?.(owner);
          label.textContent = c.lockedUnavailable;
        };
        host.append(btn);
      }
    } else {
      host?.querySelector?.('[data-draft-unlock]')?.remove();
    }
  }

  function refreshAllDraftStatuses() {
    for (const slot of [homeSlot, threadDraft?.slot, replyDraft?.slot]) updateDraftStatus(slot);
  }

  function ensureDraftSync() {
    const session = currentSessionViewModel();
    if (session?.authRail !== 'v3_hosted' || !session?.subjectDid) return Promise.resolve(null);
    if (draftSyncRuntime) return Promise.resolve(draftSyncRuntime);
    if (!draftSyncLoading) {
      draftSyncLoading = import(/* @vite-ignore */ DRAFT_SYNC_MODULE).then((mod) => {
        const runtime = mod.createDraftSyncRuntime({
          relayBaseUrl: globalThis.__ELIX_RUNTIME_CONFIG__?.relayBaseUrl ?? '',
          draftStorage,
          locale: () => getCurrentLocale(),
          exclusiveLocal: cache.exclusive,
        });
        draftSyncRuntime = { runtime, bridge: runtime.bridge, copy: mod.draftSyncCopy(getCurrentLocale()), mountSettings: runtime.mountSettings };
        cache.setBridge(runtime.bridge);
        runtime.bridge.subscribe(() => refreshAllDraftStatuses());
        return draftSyncRuntime;
      }).catch(() => { draftSyncLoading = null; return null; });
    }
    return draftSyncLoading;
  }

  function mountDraftSyncSettings() {
    const container = root?.querySelector?.('[data-draft-sync-settings]');
    const owner = currentSessionViewModel()?.subjectDid;
    if (!container || !owner) return;
    ensureDraftSync().then((rt) => rt?.mountSettings?.(container, owner)).catch(() => {});
  }

  function edit(draft) {
    draft.idempotencyKey = undefined;
    draft.slot?.save(draft);
  }

  function preparePublication(draft) {
    draft.idempotencyKey ??= globalThis.crypto?.randomUUID?.();
    draft.slot?.save(draft);
    return cache.flush();
  }

  function openSlot(draft, target) {
    if (currentSessionViewModel()?.authRail !== 'v3_hosted') return;
    void ensureDraftSync();
    const slot = cache.open(draft.authorDid, target, ({ title, body, metadata }) => {
      const current = target[0] === 'reply' ? replyDraft : threadDraft;
      if (!bound || !current || current.slot !== slot || current.submitting || current.reviewing ||
          current.authorDid !== currentSessionViewModel()?.subjectDid) return;
      Object.assign(current, { title, body, idempotencyKey: metadata.idempotencyKey });
      if (current.type === 'poll') {
        current.options = metadata.options;
        current.duration = metadata.duration;
      }
      if (target[0] === 'reply') current.selections = metadata.selections ?? [];
      render();
    });
    draft.slot = slot;
  }

  let replyDraft = null;
  let replyDraftSequence = 0;
  let mentionSearchRequest = 0;
  let deliberationResponses = {};
  let uiPreferences = readUiPreferences(storage);
  let pollTimer = null;
  let bound = false;
  let unsubscribePage = null;
  let pendingHashLoad = null;
  let swipeStartX = null;
  let accountBusy = false;
  let subscriptionSaving = false;
  let routeLoads = 0;
  const notificationPoller = createNotificationPoller({
    intervalMs: notificationPollIntervalMs,
    timers: windowLike,
    refresh: () => {
      if (routeLoads > 0) return;
      if (state?.route?.pageId === PAGE_IDS.notifications && state.route.params?.cursor) return;
      return pageController.refreshNotifications?.();
    },
  });

  const handleClick = async (event) => {
    const actionElement = findActionElement(event.target, root);
    const action = actionElement?.dataset?.action;
    if (!action) return;

    if (typeof event.preventDefault === 'function') {
      event.preventDefault();
    }

    try {
      if (action === 'refresh-notifications') {
        await pageController.refreshNotifications?.({cursor: state.route.params?.cursor ?? null});
        return;
      }
      if (action === 'toggle-private-author') {
        const session = currentSessionViewModel();
        const {did,owner} = actionElement.dataset;
        const view = state?.viewModel;
        if (subscriptionSaving || !owner || owner !== session?.subjectDid || view?.profile?.did !== did ||
            typeof view.privateAuthor !== 'boolean') return;
        subscriptionSaving = true;
        actionElement.disabled = true;
        try {
          await forumDataAdapter.privateAuthor({did, subscribed:!view.privateAuthor, sessionViewModel:session});
          if (currentSessionViewModel()?.subjectDid !== owner || state?.viewModel?.profile?.did !== did) return;
          uiError = null;
          const loaded = await pageController.loadCurrentRoute();
          state = pageController.getState?.() ?? loaded;
          render();
        } finally { subscriptionSaving = false; actionElement.disabled = false; }
      } else if (action === 'toggle-board-subscription') {
        if (subscriptionSaving) return;
        subscriptionSaving = true;
        actionElement.disabled = true;
        const session = currentSessionViewModel();
        try {
          await forumDataAdapter.setBoardSubscription({boardId:actionElement.dataset.boardId,
            subscribed:actionElement.dataset.subscribed !== 'true', sessionViewModel:session});
          if (currentSessionViewModel()?.subjectDid !== session?.subjectDid) return;
          const loaded = await pageController.loadCurrentRoute();
          state = pageController.getState?.() ?? loaded;
          uiError = null;
          render();
        } finally { subscriptionSaving = false; actionElement.disabled = false; }
      } else if (action === 'reload-board-subscriptions') {
        const loaded = await pageController.loadCurrentRoute();
        state = pageController.getState?.() ?? loaded;
        render();
      } else if (action === 'start-login') {
        await startLogin();
      } else if (action === 'toggle-v3-auth-mode') {
        if (loginState?.v3Submitting) return;
        loginState = {
          ...(loginState ?? {}),
          v3Mode: loginState?.v3Mode === 'login' ? 'register' : 'login',
        };
        uiError = null;
        render();
      } else if (action === 'poll-login') {
        await pollLoginOnce();
      } else if (action === 'revoke-session') {
        await revokeSession();
      } else if (action === 'sign-out') {
        await signOut();
      } else if (action === 'refresh-account') {
        await refreshAccount();
      } else if (action === 'verify-oauth') {
        await startOAuthVerification(actionElement.dataset.provider);
      } else if (action === 'select-scene') {
        selectScene(actionElement.dataset.scene);
      } else if (action === 'set-scene-theme') {
        setSceneTheme(actionElement.dataset.scene, actionElement.dataset.theme);
      } else if (action === 'set-motion-mode') {
        setMotionMode(actionElement.dataset.motion);
      } else if (action === 'dismiss-swipe-coachmark') {
        dismissSwipeCoachmark();
      } else if (action === 'new-personal-post') {
        if (!currentSessionViewModel()?.authenticated) { await navigate('#/login'); return; }
        openThreadDraft(actionElement, { type: actionElement.dataset.postType === 'note' ? 'note' : 'murmur' });
      } else if (action === 'new-thread') {
        openThreadDraft(actionElement);
      } else if (action === 'new-poll') {
        openThreadDraft(actionElement, { type: 'poll' });
      } else if (action === 'add-poll-option') {
        addPollOption();
      } else if (action === 'edit-thread-draft') {
        if (!threadDraft?.reviewing || threadDraft.submitting) return;
        threadDraft = {...threadDraft, reviewing: false};
        uiError = null;
        render();
        focusDraft();
      } else if (action === 'keep-thread-draft') {
        const draft = threadDraft;
        if (!draft?.slot || draft.submitting) return;
        await cache.flush();
        if (threadDraft === draft && draft.slot.status === 'saved') {
          threadDraft = null;
          render();
        }
      } else if (action === 'cancel-thread-draft') {
        await cancelThreadDraft();
      } else if (action === 'submit-thread-draft') {
        reviewThreadDraft(actionElement);
      } else if (action === 'confirm-thread-draft') {
        await submitThreadDraft();
      } else if (action === 'open-reply-draft') {
        openReplyDraft(actionElement);
      } else if (action === 'cancel-reply-draft') {
        await cancelReplyDraft();
      } else if (action === 'toggle-reply-mention-picker') {
        toggleReplyMentionPicker();
      } else if (action === 'select-reply-mention') {
        selectReplyMention(actionElement);
      } else if (action === 'submit-reply-draft') {
        await submitReplyDraft(actionElement);
      } else if (action === 'retry-replies') {
        await loadCurrentRoute();
      } else if (action === 'react') {
        await submitReaction(actionElement);
      } else if (action === 'cast-poll-vote') {
        await castPollVote(actionElement);
      } else if (action === 'new-deliberation') {
        await createDeliberation(actionElement);
      } else if (action === 'add-deliberation-statement') {
        await addDeliberationStatement(actionElement);
      } else if (action === 'cast-deliberation-vote') {
        await castDeliberationVote(actionElement);
      } else if (action === 'withdraw-deliberation-vote') {
        await withdrawDeliberationVote(actionElement);
      } else if (action === 'export-deliberation') {
        await exportDeliberation(actionElement);
      } else if (action === 'edit-own-content') {
        await editOwnContent(actionElement);
      } else if (action === 'delete-own-content') {
        await deleteOwnContent(actionElement);
      } else if (action === 'open-report') {
        reportDialog.sync();
        reportDialog.openFrom(actionElement);
      } else if (action === 'submit-report') {
        await submitReport(actionElement);
      } else if (action === 'safety-decision') {
        const panel = actionElement.closest('[data-case]');
        if (panel.dataset.reviewer && panel.dataset.reviewer !== 'platform') return;
        const reason = panel.querySelector('textarea');
        if (!reason.value.trim() || !reason.reportValidity()) { reason.focus(); return; }
        const decision = actionElement.dataset.decision;
        const picker = panel.querySelector('select');
        if (decision === 'remove' && !REPORT_REASON_CODES.includes(picker.value)) { picker.focus(); return; }
        if (decision === 'remove' && (!picker.reportValidity() || !windowLike.confirm(actionElement.dataset.confirm))) return;
        const controls = panel.querySelectorAll('button');
        controls.forEach(button => { button.disabled = true; });
        try {
          await forumDataAdapter.decideSafety({id:Number(panel.dataset.case), decision, reason:reason.value.trim(),
            ...(decision === 'remove' ? {public_reason:picker.value} : {})});
          uiError = null;
          await pageController.loadCurrentRoute();
          await pageController.refreshNotifications();
          state = pageController.getState();
          render();
        } catch (error) {
          renderUiError(error);
        } finally { controls.forEach(button => { button.disabled = false; }); }
      } else if (action === 'moderation-action') {
        await submitModerationAction(actionElement);
      } else if (action === 'open-notification') {
        await openNotification(actionElement);
      } else if (action === 'retry-current-page') {
        await navigate(windowLike.location.hash);
      } else if (action === 'mark-all-notifications-read') {
        await markAllNotificationsRead();
      }
    } catch (error) {
      renderUiError(error);
    }
  };

  const handleSubmit = async (event) => {
    if (!isWithinRoot(event.target, root)) return;
    if (event.target?.matches?.('[data-v3-passkey-form]')) {
      event.preventDefault();
      await submitV3PasskeyAuth(event.target);
      return;
    }
    if (event.target?.matches?.('[data-v3-auth-form]')) {
      event.preventDefault();
      await submitV3WebAuth(event.target);
      return;
    }
    if (!event.target?.matches?.('[data-public-search]')) return;
    event.preventDefault();
    const query = String(event.target.querySelector('[name="q"]')?.value ?? '').trim().slice(0, 200);
    await navigate(`#/discover${query ? `?q=${encodeURIComponent(query)}` : ''}`);
  };

  async function submitV3PasskeyAuth(form) {
    if (loginState?.v3Submitting) return;
    const mode = form?.dataset?.v3AuthMode === 'login' ? 'login' : 'register';
    const handle = String(form?.querySelector?.('[name="handle"]')?.value ?? '').trim();
    const recaptchaToken = String(
      form?.querySelector?.('[name="g-recaptcha-response"]')?.value ?? '',
    ).trim();
    if (mode === 'register' && !handle) return;
    loginState = { ...(loginState ?? {}), v3Mode: mode, v3Handle: handle, v3Submitting: true };
    uiError = null;
    render();
    try {
      if (!recaptchaToken && !integrityProvider) throw new Error('recaptcha_site_key_unconfigured');
      await integrityProvider?.prepare?.();
      // Generate the short-lived bot token after the system Passkey ceremony.
      const integrityOpts = { getClientIntegrity: () => authIntegrity(mode, recaptchaToken) };
      if (mode === 'register') {
        await sessionLifecycle.registerV3WithPasskey({
          handle,
          ...integrityOpts,
        });
      } else {
        await sessionLifecycle.loginV3WithPasskey({
          ...(handle ? { handle } : {}),
          ...integrityOpts,
        });
      }
      loginState = null;
      const target = storage?.getItem?.('elix.login.return_route');
      storage?.removeItem?.('elix.login.return_route');
      await navigate(typeof target === 'string' && target.startsWith('#/') && !target.startsWith('#/login') ? target : '#/');
    } catch (error) {
      loginState = { ...(loginState ?? {}), v3Mode: mode, v3Submitting: false };
      renderUiError(error);
    }
  }

  async function submitV3WebAuth(form) {
    if (loginState?.v3Submitting) return;
    const mode = form?.dataset?.v3AuthMode === 'login' ? 'login' : 'register';
    const handle = String(form?.querySelector?.('[name="handle"]')?.value ?? '').trim();
    const authSubject = String(form?.querySelector?.('[name="auth_subject"]')?.value ?? '').trim();
    const recaptchaToken = String(
      form?.querySelector?.('[name="g-recaptcha-response"]')?.value ?? '',
    ).trim();
    if (!authSubject) return;
    loginState = { ...(loginState ?? {}), v3Mode: mode, v3Submitting: true };
    uiError = null;
    render();
    try {
      const clientIntegrity = await authIntegrity(mode, recaptchaToken);
      if (mode === 'register') {
        await sessionLifecycle.registerV3Hosted({
          handle,
          authMethod: 'email',
          authSubject,
          clientIntegrity,
        });
      } else {
        await sessionLifecycle.loginV3Hosted({
          authMethod: 'email',
          authSubject,
          clientIntegrity,
        });
      }
      loginState = null;
      const target = storage?.getItem?.('elix.login.return_route');
      storage?.removeItem?.('elix.login.return_route');
      await navigate(typeof target === 'string' && target.startsWith('#/') && !target.startsWith('#/login') ? target : '#/');
    } catch (error) {
      loginState = { ...(loginState ?? {}), v3Mode: mode, v3Submitting: false };
      renderUiError(error);
    }
  }

  const handleInput = (event) => {
    const element = event.target;
    if (!root?.contains?.(element)) return;
    if (element?.dataset?.composeBody !== undefined) {
      composeAuthor = currentSessionViewModel()?.subjectDid;
      composeBody = String(element.value ?? '');
      homeSlot?.save({ body: composeBody });
      return;
    }
    if (threadDraft?.invalid && (element?.dataset?.threadDraftTitle !== undefined ||
        element?.dataset?.threadDraftBody !== undefined || element?.dataset?.threadDraftPollOption !== undefined)) {
      threadDraft.invalid = null;
      root.querySelector?.('.draft-validation')?.remove();
    }
    if (threadDraft?.type === 'poll' && element?.dataset?.threadDraftPollOption !== undefined) {
      threadDraft.options[Number(element.dataset.threadDraftPollOption)] = element.value;
      edit(threadDraft);
      return;
    }
    if (threadDraft?.type === 'poll' && element?.dataset?.threadDraftPollDuration !== undefined) {
      threadDraft.duration = element.value;
      edit(threadDraft);
      return;
    }
    if (threadDraft && element?.dataset?.threadDraftTitle !== undefined) {
      threadDraft = { ...threadDraft, title: String(element.value ?? '') };
      edit(threadDraft);
      return;
    }
    if (threadDraft && element?.dataset?.threadDraftBody !== undefined) {
      threadDraft = { ...threadDraft, body: String(element.value ?? '') };
      edit(threadDraft);
      return;
    }
    if (!replyDraft) return;
    if (element?.dataset?.replyBody !== undefined) {
      const body = String(element.value ?? '');
      const submit = root.querySelector?.('[data-action="submit-reply-draft"]');
      if (submit) submit.disabled = replyDraft.submitting || !body.trim();
      const cursor = Number(element.selectionStart);
      const typedMentionTrigger = Number.isInteger(cursor) && cursor > 0 &&
        body[cursor - 1] === '@' && (cursor === 1 || /\s/.test(body[cursor - 2]));
      replyDraft = {
        ...replyDraft,
        body,
        ...(typedMentionTrigger ? {
          mentionPickerOpen: true,
          mentionTrigger: { start: cursor - 1, end: cursor },
          mentionError: false,
        } : {}),
      };
      edit(replyDraft);
      if (typedMentionTrigger) {
        render();
        root?.querySelector?.('[data-reply-mention-search]')?.focus?.();
      }
    } else if (element?.dataset?.replyMentionSearch !== undefined) {
      void searchReplyMentions(String(element.value ?? ''));
    }
  };

  const handleHashChange = async () => {
    const loadPromise = loadCurrentRoute();

    if (pendingHashLoad) {
      const pending = pendingHashLoad;
      pendingHashLoad = null;
      loadPromise.then(pending.resolve, pending.reject);
    }

    return loadPromise;
  };

  const handlePointerDown = (event) => {
    if (!findFocusStageElement(event.target, root)) return;
    swipeStartX = Number(event.clientX);
  };

  const handlePointerUp = (event) => {
    if (swipeStartX === null || !findFocusStageElement(event.target, root)) {
      swipeStartX = null;
      return;
    }

    const deltaX = Number(event.clientX) - swipeStartX;
    swipeStartX = null;

    if (deltaX <= -48) {
      selectScene('forum');
    } else if (deltaX >= 48) {
      selectScene('personal');
    }
  };

  async function start() {
    bindEvents();
    state = { ...state, loading: true, viewModel: { ...state.viewModel, loading: true } };
    if (!root.querySelector?.('[data-home-preview]')) render();
    await loadCurrentRoute();
    if (oauthVerification?.hasCallback()) {
      accountBusy = true;
      render();
      try {
        await oauthVerification.complete({ accountDid: currentSessionViewModel()?.subjectDid });
        await loadCurrentRoute();
        uiNotice = { tone: 'success', title: t('account.oauthSuccess'), message: t('account.oauthSuccessMessage') };
      } catch (error) {
        uiError = normalizeFrontendError(error);
      } finally {
        accountBusy = false;
        render();
      }
    }
    notificationPoller.start();
    return state;
  }

  async function startOAuthVerification(provider) {
    if (accountBusy) return;
    accountBusy = true;
    uiError = null;
    render();
    try {
      if (!oauthVerification) throw new Error('oauth_provider_unconfigured');
      await oauthVerification.start({ provider,
        accountDid: currentSessionViewModel()?.subjectDid, integrityProvider });
    } catch (error) {
      accountBusy = false;
      renderUiError(error);
    }
  }

  async function openNotification(actionElement) {
    forumDataAdapter?.markNotificationRead?.({
      sessionViewModel: currentSessionViewModel(),
      notificationId: actionElement.dataset.notificationId,
    });
    const href = actionElement.getAttribute?.('href') ?? actionElement.href;
    if (href) await navigate(href);
  }

  async function markAllNotificationsRead() {
    forumDataAdapter?.markAllNotificationsRead?.({
      sessionViewModel: currentSessionViewModel(),
      notificationIds: (state?.viewModel?.notifications?.items ?? []).map(
        (notification) => notification.id,
      ),
    });
    await pageController.refreshNotifications?.({cursor: state.route.params?.cursor ?? null});
  }

  async function navigate(hash) {
    void cache.flush();
    if (draftController?.flush) {
      await draftController.flush({ keepalive: true }).catch(() => {});
    }
    const previousHash = windowLike.location.hash;
    const relyOnHashchange = previousHash !== hash && shouldRelyOnHashchange(windowLike);
    let hashLoadPromise = null;

    if (relyOnHashchange) {
      pendingHashLoad = {};
      hashLoadPromise = new Promise((resolve, reject) => {
        pendingHashLoad.resolve = resolve;
        pendingHashLoad.reject = reject;
      });
      pendingHashLoad.promise = hashLoadPromise;
    }

    windowLike.location.hash = hash;

    if (relyOnHashchange) {
      return hashLoadPromise;
    }

    return loadCurrentRoute();
  }

  async function loadCurrentRoute() {
    routeLoads++;
    try {
      const routeHash = windowLike?.location?.hash ?? '#/';
      if (!currentSessionViewModel()?.authenticated && routeHash.startsWith('#/') && !routeHash.startsWith('#/login')) {
        storage?.setItem?.('elix.login.return_route', routeHash);
      }
      const loaded = await pageController.loadCurrentRoute();
      state = pageController.getState?.() ?? loaded;
      uiError = null;
      render();
      reportDialog.finishLoginRoute();
      return state;
    } catch (error) {
      state = { ...state, viewModel: { ...state.viewModel, loadFailed: true } };
      renderUiError(error);
      throw error;
    } finally {
      routeLoads--;
    }
  }

  async function startLogin() {
    try {
      loginState = await sessionLifecycle.startAppLogin();
      uiError = null;
      render();
      return loginState;
    } catch (error) {
      renderUiError(error);
      throw error;
    }
  }

  async function pollLoginOnce() {
    try {
      loginState = await sessionLifecycle.pollLoginChallenge();
      if (loginState?.viewModel?.authenticated || loginState?.status === 'authenticated') {
        const target = storage?.getItem?.('elix.login.return_route');
        storage?.removeItem?.('elix.login.return_route');
        await navigate(typeof target === 'string' && target.startsWith('#/') && !target.startsWith('#/login') ? target : '#/');
        return loginState;
      }
      uiError = null;
      render();
      return loginState;
    } catch (error) {
      renderUiError(error);
      throw error;
    }
  }

  async function revokeSession() {
    reportDialog.reset();
    try {
      await sessionLifecycle.revokeCurrentSession();
      homeSlot = null;
      composeAuthor = undefined;
      loginState = null;
      uiError = null;
      return loadCurrentRoute();
    } catch (error) {
      renderUiError(error);
      throw error;
    }
  }

  async function signOut() {
    if (accountBusy) return;
    reportDialog.reset();
    accountBusy = true;
    render();
    try {
      const session = currentSessionViewModel();
      if (!draftController && session?.authRail === 'v3_hosted' && (draftStorage || windowLike.confirm)) {
        const choose = onLogoutDraftChoice ?? (() => {
          if (windowLike.confirm?.(copy('登出後要在此裝置保留加密草稿嗎？', 'Keep encrypted drafts on this device after signing out?'))) return 'keep_encrypted';
          return windowLike.confirm?.(copy('確定要刪除此帳號的本機草稿並登出嗎？', 'Delete local drafts for this account and sign out?')) ? 'discard' : 'cancel';
        });
        if (!await cache.logout(session.subjectDid, choose)) return;
      }
      if (draftController?.prepareLogout) {
        const subjectDid = currentSessionViewModel()?.subjectDid ?? null;
        const prompt = await draftController.prepareLogout(subjectDid);
        if (prompt?.needsChoice) {
          const choice = typeof onLogoutDraftChoice === 'function'
            ? await onLogoutDraftChoice(prompt)
            : 'keep_encrypted';
          const outcome = await draftController.completeLogout(subjectDid, choice);
          if (!outcome?.proceed) return;
        } else if (draftController.completeLogout) {
          await draftController.completeLogout(subjectDid, 'keep_encrypted');
        }
      }
      await sessionLifecycle.revokeCurrentSession();
      homeSlot = null;
      composeAuthor = undefined;
      loginState = null;
      threadDraft = null;
      composeBody = '';
      replyDraft = null;
      deliberationResponses = {};
      uiError = null;
      return await navigate('#/');
    } catch (error) {
      renderUiError(error);
      throw error;
    } finally {
      accountBusy = false;
      render();
    }
  }

  async function refreshAccount() {
    if (accountBusy) return;
    accountBusy = true;
    loginState = null;
    uiError = null;
    render();
    try {
      await loadCurrentRoute();
    } finally {
      accountBusy = false;
      render();
    }
  }

  function openThreadDraft(actionElement, { type = 'discussion' } = {}) {
    const personal = ['note', 'murmur'].includes(type);
    const boardId = personal ? '' : currentBoardId(actionElement);
    if (threadDraft?.submitting) return;
    if (threadDraft?.type === type && threadDraft.boardId === boardId && threadDraft.authorDid === currentSessionViewModel()?.subjectDid) {
      focusDraft();
      return;
    }
    if (leavingDraft) return;
    if (hasDraftContent(threadDraft)) {
      leaveEditor(threadDraft, false, () => openThreadDraft(actionElement, { type }));
      return;
    }
    void threadDraft?.slot?.remove();
    threadDraft = {
      boardId, title: '', body: personal ? composeBody : '',
      authorDid: currentSessionViewModel()?.subjectDid, type,
      ...(type === 'poll' ? {options: ['', ''], duration: '3'} : {}),
    };
    openSlot(threadDraft, ['post', type, boardId]);
    if (personal && composeBody) {
      const source = homeSlot;
      const destination = threadDraft.slot;
      edit(threadDraft);
      composeBody = '';
      if (source && destination) {
        void cache.flush().then(() => {
          if (homeSlot === source && !composeBody && destination.status === 'saved') return source.remove();
        });
      }
    }
    if (type === 'murmur' && threadDraft.body.trim()) threadDraft.reviewing = true;
    uiError = null;
    render();
    focusDraft();
  }

  function focusDraft() {
    const selector = threadDraft.reviewing ? '#thread-draft-title'
      : threadDraft.type === 'murmur' ? '[data-thread-draft-body]' : '[data-thread-draft-title]';
    root.querySelector?.(selector)?.focus();
  }

  let leavingDraft = false;
  function hasDraftContent(draft) {
    return Boolean(draft && (draft.title?.trim() || draft.body?.trim() ||
      draft.options?.some(value => value.trim())));
  }

  function leaveEditor(draft, reply, after) {
    if (!draft || draft.submitting || leavingDraft) return;
    if (!hasDraftContent(draft)) {
      void draft.slot?.remove();
      if (reply) {
        replyDraft = null;
        mentionSearchRequest += 1;
      } else {
        threadDraft = null;
        uiError = null;
      }
      render();
      return;
    }
    return confirmLeaveEditor(draft, reply, after);
  }

  async function confirmLeaveEditor(draft, reply, after) {
    leavingDraft = true;
    const get = () => reply ? replyDraft : threadDraft;
    const isCurrent = () => {
      const current = get();
      return current === draft || Boolean(current && draft.slot && current.slot === draft.slot);
    };
    try {
      let choice = 'discard';
      if (hasDraftContent(draft)) {
        const modulePath = '/src/v3_draft_dialog.mjs';
        const show = draftLeaveDialog ?? (await import(/* @vite-ignore */ modulePath)).leaveEditorDraft;
        choice = await show({
          document: root?.ownerDocument ?? globalThis.document,
          locale: getCurrentLocale(),
          draft: get(),
          cache,
          isCurrent,
        });
      }
      if ((choice !== 'keep' && choice !== 'discard') || !isCurrent()) return;
      if (reply) {
        replyDraft = null;
        mentionSearchRequest += 1;
      } else {
        threadDraft = null;
        uiError = null;
      }
      render();
      leavingDraft = false;
      after?.();
    } finally {
      leavingDraft = false;
    }
  }

  function addPollOption() {
    if (threadDraft?.type !== 'poll' || threadDraft.reviewing || threadDraft.options.length >= 12) return;
    threadDraft.options.push('');
    render();
    root.querySelector?.(`[data-thread-draft-poll-option="${threadDraft.options.length - 1}"]`)?.focus();
  }

  function cancelThreadDraft() {
    if (!threadDraft) return;
    return leaveEditor(threadDraft, false);
  }

  function reviewThreadDraft(actionElement) {
    if (!threadDraft || threadDraft.reviewing) return;
    const title = String(readThreadDraftTitle(actionElement)).trim();
    const form = findThreadDraftForm(actionElement, root);
    const body = String(form?.querySelector?.('[data-thread-draft-body]')?.value ?? threadDraft.body);
    const poll = readThreadDraftPoll();
    let invalid;
    if (threadDraft.type !== 'murmur' && !title) invalid = ['title', 'compose.needTitle'];
    else if (['note','murmur'].includes(threadDraft.type) && !body.trim()) invalid = ['body', 'compose.needBody'];
    else if (threadDraft.type === 'poll' && !poll) invalid = ['poll-option', 'compose.needOptions'];
    if (threadDraft.title !== title || threadDraft.body !== body) threadDraft.idempotencyKey = undefined;
    threadDraft = {...threadDraft, title, body, poll, reviewing: !invalid, invalid};
    uiError = null;
    render();
    if (invalid) {
      const selector = invalid[0] === 'poll-option'
        ? `[data-thread-draft-poll-option="${threadDraft.options.findIndex(v => !v.trim())}"]`
        : `[data-thread-draft-${invalid[0]}]`;
      root.querySelector?.(selector)?.focus();
    } else {
      focusDraft();
    }
  }

  async function submitThreadDraft() {
    if (!threadDraft?.reviewing || threadDraft.submitting || !forumDataAdapter?.submitThreadDraft) return;
    const draft = threadDraft;
    const personal = ['note', 'murmur'].includes(draft.type);
    draft.submitting = true;
    uiError = null;
    render();
    try {
      if (draft.authorDid !== currentSessionViewModel()?.subjectDid) throw new Error('oauth_account_changed');
      if (draft.slot) await preparePublication(draft);
      if (draft !== threadDraft || draft.authorDid !== currentSessionViewModel()?.subjectDid) return;
      const result = await forumDataAdapter.submitThreadDraft({
        title: draft.title, content: draft.body, type: personal ? draft.type : 'thread',
        boardId: draft.boardId, poll: draft.poll,
        ...(draft.idempotencyKey ? { idempotencyKey: draft.idempotencyKey } : {}),
        ...(draft.slot && draft.idempotencyKey ? { entityId: 'e_' + draft.idempotencyKey } : {}),
        sessionViewModel: currentSessionViewModel(),
      });
      if (!result?.accepted) throw new Error('publication_not_accepted');
      await draft.slot?.remove();
    } catch (error) {
      if (threadDraft !== draft) return;
      draft.submitting = false;
      renderUiError(error);
      return;
    }
    if (threadDraft !== draft) return;
    threadDraft = null;
    const notice = {
      tone: 'success',
      title: t(personal ? 'compose.personalSubmitted.title' : 'compose.threadSubmitted.title'),
      message: t(personal ? 'compose.personalSubmitted.message' : 'compose.threadSubmitted.message'),
    };
    try {
      const loaded = await pageController.loadCurrentRoute();
      state = pageController.getState?.() ?? loaded;
    } catch {
      notice.message = t('compose.refreshFailed');
    }
    if (currentSessionViewModel()?.subjectDid === draft.authorDid) uiNotice = notice;
    render();
  }

  function syncInlineReplyDraft(viewModel) {
    const session = viewModel.session;
    const item = viewModel.content;
    const thread = viewModel.thread;
    const isThread = viewModel.route?.pageId === PAGE_IDS.thread;
    const isContent = viewModel.route?.pageId === PAGE_IDS.content;
    const threadId = isThread ? thread?.id
      : isContent ? (item?.thread_id || item?.payload?.threadId || item?.entity_id) : null;
    const boardId = isThread ? (viewModel.board?.id || viewModel.route?.params?.boardId || null)
      : (item?.board_id || item?.payload?.boardId || null);
    const locked = isThread ? thread?.locked : (item?.locked || item?.payload?.locked);
    const permitted = isThread ? viewModel.actions?.canReply : session?.capabilities?.canReply;
    const authorDid = session?.subjectDid || session?.did;
    const scope = JSON.stringify([viewModel.route?.pageId, isContent ? item?.entity_id : threadId, boardId, threadId, authorDid]);
    if (!threadId || !session?.authenticated || !permitted || locked || !authorDid) {
      if (replyDraft) mentionSearchRequest++;
      replyDraft = null;
      return;
    }
    if (replyDraft?.scope === scope) return;
    mentionSearchRequest++;
    replyDraft = {
      id: ++replyDraftSequence, scope, authorDid, boardId, threadId,
      body: '', selections: [], mentionPickerOpen: false, mentionQuery: '',
      mentionResults: [], mentionLoading: false, mentionError: false, submitting: false,
    };
    openSlot(replyDraft, ['reply', boardId, threadId, isContent ? item.entity_id : null]);
  }

  function openReplyDraft() {
    syncInlineReplyDraft(viewModelForRender());
    uiError = null;
    render();
    root?.querySelector?.('[data-reply-body]')?.focus?.();
  }

  function cancelReplyDraft() {
    if (!replyDraft || replyDraft.submitting) return;
    return leaveEditor(replyDraft, true);
  }

  function toggleReplyMentionPicker() {
    if (!replyDraft) return;
    replyDraft = {
      ...replyDraft,
      mentionPickerOpen: !replyDraft.mentionPickerOpen,
      mentionTrigger: null,
      mentionError: false,
    };
    render();
  }

  async function searchReplyMentions(query) {
    if (!replyDraft) return;
    const requestId = ++mentionSearchRequest;
    const normalized = String(query ?? '').trim();
    replyDraft = {
      ...replyDraft,
      mentionQuery: query,
      mentionLoading: Boolean(normalized),
      mentionError: false,
      ...(normalized ? {} : { mentionResults: [] }),
    };
    if (!normalized) {
      render();
      return;
    }
    try {
      const results = await forumDataAdapter?.searchMentionActors?.({
        query: normalized,
        sessionViewModel: currentSessionViewModel(),
      });
      if (!replyDraft || requestId !== mentionSearchRequest) return;
      replyDraft = {
        ...replyDraft,
        mentionResults: results ?? [],
        mentionLoading: false,
        mentionError: false,
      };
    } catch {
      if (!replyDraft || requestId !== mentionSearchRequest) return;
      replyDraft = {
        ...replyDraft,
        mentionResults: [],
        mentionLoading: false,
        mentionError: true,
      };
    }
    render();
  }

  function selectReplyMention(actionElement) {
    if (!replyDraft) return;
    const actor = {
      did: String(actionElement.dataset.did ?? '').trim(),
      handle: String(actionElement.dataset.handle ?? '').trim() || null,
      displayName: String(actionElement.dataset.displayName ?? '').trim() || null,
    };
    if (!actor.did.startsWith('did:')) return;
    const form = actionElement.closest?.('[data-reply-form]');
    const textarea = form?.querySelector?.('[data-reply-body]');
    const body = String(textarea?.value ?? replyDraft.body ?? '');
    const token = mentionToken(actor, {
      selections: replyDraft.selections ?? [],
    });
    const inserted = insertMentionAtSelection(
      body,
      replyDraft.mentionTrigger?.start ?? textarea?.selectionStart,
      replyDraft.mentionTrigger?.end ?? textarea?.selectionEnd,
      { ...actor, token },
    );
    const selections = [
      ...(replyDraft.selections ?? []).filter(
        (selection) => selection.did !== actor.did,
      ),
      { ...actor, token: inserted.token },
    ];
    replyDraft = {
      ...replyDraft,
      body: inserted.text,
      selections,
      mentionPickerOpen: false,
      mentionTrigger: null,
      mentionQuery: '',
      mentionResults: [],
    };
    edit(replyDraft);
    render();
    const nextTextarea = root?.querySelector?.('[data-reply-body]');
    nextTextarea?.focus?.();
    nextTextarea?.setSelectionRange?.(inserted.cursor, inserted.cursor);
  }

  async function submitReplyDraft(actionElement) {
    const draftId = replyDraft?.id;
    syncInlineReplyDraft(viewModelForRender());
    if (!replyDraft || replyDraft.id !== draftId || replyDraft.submitting || !forumDataAdapter?.submitReplyDraft) return;
    const authorDid = replyDraft.authorDid;
    const form = actionElement.closest?.('[data-reply-form]');
    const body = String(form?.querySelector?.('[data-reply-body]')?.value ?? replyDraft.body ?? '').trim();
    if (!body) return;
    replyDraft = { ...replyDraft, body, submitting: true };
    render();
    try {
      const draft = replyDraft;
      if (draft.slot) await preparePublication(draft);
      if (replyDraft?.id !== draftId || currentSessionViewModel()?.subjectDid !== authorDid) return;
      const receipt = await forumDataAdapter.submitReplyDraft({
        ...(draft.slot && draft.idempotencyKey ? {
          idempotencyKey: draft.idempotencyKey, entityId: 'e_' + draft.idempotencyKey,
        } : {}),
        body,
        boardId: replyDraft.boardId,
        threadId: replyDraft.threadId,
        mentionDids: activeMentionDids({
          body,
          selections: replyDraft.selections,
          excludingDid: currentSessionViewModel()?.subjectDid,
        }),
        mentions: activeMentionReferences({
          body,
          selections: replyDraft.selections,
          excludingDid: currentSessionViewModel()?.subjectDid,
        }),
        sessionViewModel: currentSessionViewModel(),
      });
      if (draft.slot && !receipt?.accepted) throw new Error('publication_not_accepted');
      await draft.slot?.remove();
      if (replyDraft?.id !== draftId || currentSessionViewModel()?.subjectDid !== authorDid) return;
      replyDraft = null;
      mentionSearchRequest++;
      uiError = null;
      uiNotice = {
        tone: 'success',
        title: t('thread.replySubmittedTitle'),
        message: t('thread.replySubmittedMessage'),
      };
      const loaded = await pageController.loadCurrentRoute();
      state = pageController.getState?.() ?? loaded;
      render();
    } catch (error) {
      if (replyDraft?.id !== draftId || currentSessionViewModel()?.subjectDid !== authorDid) return;
      replyDraft = { ...replyDraft, submitting: false };
      renderUiError(error);
    }
  }

  function readThreadDraftPoll() {
    if (threadDraft?.type !== 'poll') return null;
    const lines = threadDraft.options.map(value => value.trim()).filter(Boolean).slice(0, 12);
    if (lines.length < 2) return null;
    const durationDays = Number(threadDraft.duration);
    const closesAt = durationDays > 0 ? new Date(Date.now() + durationDays * 86400000).toISOString() : null;
    return { options: lines.map((label, index) => ({ id: `option-${index + 1}`, label })), ...(closesAt ? { closes_at: closesAt } : {}) };
  }

  let reactionSubmitting = false;
  async function submitReaction(element) {
    if (reactionSubmitting || !forumDataAdapter?.submitReaction) return;
    reactionSubmitting = true;
    element.disabled = true;
    try {
      await forumDataAdapter.submitReaction({
        boardId: element.dataset.boardId, targetId: element.dataset.targetId,
        targetType: element.dataset.targetType,
        reactionType: element.getAttribute('aria-pressed') === 'true' ? null : element.dataset.reactionType,
        existingId: element.dataset.existingId || null,
        expectedPreviousRevision: element.dataset.revision || null,
        sessionViewModel: currentSessionViewModel(),
      });
      const loaded = await pageController.loadCurrentRoute();
      state = pageController.getState?.() ?? loaded;
      uiError = null;
      render();
    } finally { reactionSubmitting = false; element.disabled = false; }
  }

  async function castPollVote(actionElement) {
    if (!forumDataAdapter?.submitPollVote) return;
    await forumDataAdapter.submitPollVote({
      boardId: actionElement.dataset.boardId,
      pollId: actionElement.dataset.pollId,
      optionId: actionElement.dataset.optionId,
      sessionViewModel: currentSessionViewModel(),
    });
    uiNotice = { tone: 'success', title: '已送出投票', message: '你的選擇已記入本版的投票結果。' };
    state = await pageController.loadCurrentRoute();
    render();
  }

  async function createDeliberation(actionElement) {
    if (!forumDataAdapter?.submitDeliberationDraft) return;
    const title = windowLike.prompt?.(t('deliberation.createTitlePrompt'));
    if (title == null || !String(title).trim()) return;
    const prompt = windowLike.prompt?.(t('deliberation.createPromptPrompt'));
    if (prompt == null || !String(prompt).trim()) return;

    const result = await forumDataAdapter.submitDeliberationDraft({
      boardId: currentBoardId(actionElement),
      title: String(title).trim(),
      prompt: String(prompt).trim(),
      exportMode: 'aggregates_only',
      sessionViewModel: currentSessionViewModel(),
    });
    uiNotice = {
      tone: 'success',
      title: t('deliberation.createdTitle'),
      message: t('deliberation.createdMessage'),
    };
    const deliberationId = result?.deliberation?.id;
    if (deliberationId) {
      return navigate(
        `#/boards/${encodeURIComponent(currentBoardId(actionElement))}/deliberations/${encodeURIComponent(deliberationId)}`,
      );
    }
    state = await pageController.loadCurrentRoute();
    render();
  }

  async function addDeliberationStatement(actionElement) {
    if (!forumDataAdapter?.submitDeliberationStatement) return;
    const text = windowLike.prompt?.(t('deliberation.statementPrompt'));
    if (text == null || !String(text).trim()) return;
    await forumDataAdapter.submitDeliberationStatement({
      boardId: actionElement.dataset.boardId,
      deliberationId: actionElement.dataset.deliberationId,
      text: String(text).trim(),
      sessionViewModel: currentSessionViewModel(),
    });
    uiNotice = {
      tone: 'success',
      title: t('deliberation.statementAddedTitle'),
      message: t('deliberation.statementAddedMessage'),
    };
    state = await pageController.loadCurrentRoute();
    render();
  }

  async function castDeliberationVote(actionElement) {
    if (!forumDataAdapter?.submitDeliberationVote) return;
    const statementId = actionElement.dataset.statementId;
    const current = deliberationResponses[statementId] ?? null;
    const result = await forumDataAdapter.submitDeliberationVote({
      boardId: actionElement.dataset.boardId,
      deliberationId: actionElement.dataset.deliberationId,
      statementId,
      stance: actionElement.dataset.stance,
      supersedesIntentId: current?.lastIntentId ?? current?.last_intent_id ?? null,
      sessionViewModel: currentSessionViewModel(),
    });
    const response = result?.response ?? {};
    deliberationResponses = {
      ...deliberationResponses,
      [statementId]: {
        stance: response.stance ?? actionElement.dataset.stance,
        lastIntentId: response.last_intent_id ?? current?.lastIntentId ?? null,
      },
    };
    uiNotice = {
      tone: 'success',
      title: t('deliberation.voteRecordedTitle'),
      message: t('deliberation.voteRecordedMessage'),
    };
    state = await pageController.loadCurrentRoute();
    render();
  }

  async function exportDeliberation(actionElement) {
    if (!forumDataAdapter?.exportDeliberation) return;
    const result = await forumDataAdapter.exportDeliberation({
      boardId: actionElement.dataset.boardId,
      deliberationId: actionElement.dataset.deliberationId,
      view: 'aggregates',
      sessionViewModel: currentSessionViewModel(),
    });
    downloadJson(windowLike, result?.export ?? result, `elix-deliberation-${actionElement.dataset.deliberationId}.json`);
    uiNotice = {
      tone: 'success',
      title: t('deliberation.exportReadyTitle'),
      message: t('deliberation.exportReadyMessage'),
    };
    render();
  }

  async function withdrawDeliberationVote(actionElement) {
    if (!forumDataAdapter?.withdrawDeliberationVote) return;
    const statementId = actionElement.dataset.statementId;
    const current = deliberationResponses[statementId]
      ?? state?.viewModel?.deliberation?.viewerResponses?.[statementId]
      ?? null;
    const supersedesIntentId = current?.lastIntentId ?? current?.last_intent_id;
    if (!supersedesIntentId) return;
    await forumDataAdapter.withdrawDeliberationVote({
      boardId: actionElement.dataset.boardId,
      deliberationId: actionElement.dataset.deliberationId,
      statementId,
      supersedesIntentId,
      sessionViewModel: currentSessionViewModel(),
    });
    deliberationResponses = { ...deliberationResponses };
    delete deliberationResponses[statementId];
    if (state?.viewModel?.deliberation?.viewerResponses) {
      delete state.viewModel.deliberation.viewerResponses[statementId];
    }
    uiNotice = {
      tone: 'success',
      title: t('deliberation.voteWithdrawnTitle'),
      message: t('deliberation.voteWithdrawnMessage'),
    };
    state = await pageController.loadCurrentRoute();
    render();
  }

  function readThreadDraftTitle(actionElement) {
    const form = findThreadDraftForm(actionElement, root);
    return (
      form?.querySelector?.('[data-thread-draft-title]')?.value ??
      actionElement?.dataset?.title ??
      threadDraft?.title ?? ''
    );
  }

  async function editOwnContent(actionElement) {
    if (!forumDataAdapter?.submitContentMutation) return;
    const dataset = actionElement.dataset ?? {};
    const current = dataset.currentValue ?? '';
    const next = windowLike.prompt?.(t('content.editPrompt'), current);
    if (next == null || !String(next).trim() || String(next).trim() === current) return;
    await forumDataAdapter.submitContentMutation({
      action: 'forum.edit',
      entityType: dataset.entityType,
      entityId: dataset.entityId,
      boardId: dataset.boardId,
      expectedPreviousRevision: dataset.revision,
      payload:
        dataset.entityType === 'thread'
          ? { title: String(next).trim() }
          : { content: String(next).trim() },
      sessionViewModel: currentSessionViewModel(),
    });
    state = await pageController.loadCurrentRoute();
    uiNotice = {
      tone: 'success',
      title: t('content.updatedTitle'),
      message: t('content.updatedMessage'),
    };
    render();
  }

  async function deleteOwnContent(actionElement) {
    if (!forumDataAdapter?.submitContentMutation) return;
    if (windowLike.confirm && !windowLike.confirm(t('content.deleteConfirm'))) return;
    const dataset = actionElement.dataset ?? {};
    await forumDataAdapter.submitContentMutation({
      action: 'forum.delete',
      entityType: dataset.entityType,
      entityId: dataset.entityId,
      boardId: dataset.boardId,
      expectedPreviousRevision: dataset.revision,
      payload: { deletedAt: new Date().toISOString() },
      sessionViewModel: currentSessionViewModel(),
    });
    uiNotice = {
      tone: 'success',
      title: t('content.deletedTitle'),
      message: t('content.deletedMessage'),
    };
    state = await pageController.loadCurrentRoute();
    render();
  }

  // Submits a report from an inline report form. The target travels on the
  // action element's dataset; reason/note come from the form fields (with a
  // dataset fallback so non-DOM hosts can drive the same action).
  async function submitReport(actionElement) {
    if (!forumDataAdapter?.submitReport) return;

    try {
      const form = findReportForm(actionElement, root);
      const dataset = { ...(form?.dataset ?? {}), ...(actionElement.dataset ?? {}) };
      const reasonCode =
        form?.querySelector?.('[data-report-reason]')?.value ?? dataset.reasonCode;
      const note =
        form?.querySelector?.('[data-report-note]')?.value ?? dataset.note ?? '';

      const { duplicate } = await forumDataAdapter.submitReport({
        targetKind: dataset.targetKind,
        targetRef: dataset.targetRef,
        boardId: dataset.boardId,
        reasonCode,
        note,
        sessionViewModel: currentSessionViewModel(),
      });

      uiError = null;
      uiNotice = duplicate
        ? {
            tone: 'warning',
            title: t('report.duplicate.title'),
            message: t('report.duplicate.message'),
          }
        : {
            tone: 'success',
            title: t('report.submitted.title'),
            message: t('report.submitted.message'),
          };
      render();
    } catch (error) {
      renderUiError(error);
    }
  }

  // Runs a moderation action from the console queue, then reloads the route
  // so the open-report queue and audit history reflect the relay state.
  async function submitModerationAction(actionElement) {
    if (!forumDataAdapter?.submitModerationAction) return;

    try {
      const dataset = actionElement.dataset ?? {};
      if (dataset.reportReviewer && dataset.reportReviewer !== 'board') return;
      let publicReason = dataset.reasonCode;
      if (PRIVATE_REPORT_REASON_CODES.includes(publicReason)) {
        const selector = actionElement.closest?.('article[data-report-id]')?.querySelector?.('[data-public-report-reason]');
        // Dismissing a report does not publish a moderation reason.
        if (dataset.modAction === 'dismiss_report') {
          publicReason = 'other';
        } else {
          publicReason = selector?.value ?? '';
          if (!REPORT_REASON_CODES.includes(publicReason)) {
            selector?.setAttribute?.('aria-invalid', 'true');
            selector?.focus?.();
            uiError = null;
            uiNotice = {
              tone: 'warning',
              title: t('report.u3.moderation.required'),
              message: t('report.u3.moderation.required'),
            };
            // Preserve the current moderation panel and its selector.
            if (!selector) render();
            else {
              let hint = selector.parentElement.querySelector('[data-public-reason-error]');
              if (!hint) {
                hint = selector.ownerDocument.createElement('span');
                hint.dataset.publicReasonError = '';
                hint.setAttribute('role', 'alert');
                selector.parentElement.append(hint);
              }
              hint.textContent = t('report.u3.moderation.required');
              uiNotice = null;
            }
            return;
          }
        }
      }
      const recorded = await forumDataAdapter.submitModerationAction({
        action: dataset.modAction,
        targetRef: dataset.targetRef,
        boardId: dataset.boardId,
        reasonCode: publicReason,
        reportId: dataset.reportId || null,
      });

      uiError = null;
      uiNotice = {
        tone: 'success',
        title: t('moderation.actionDone.title'),
        message: t('moderation.actionDone.message', {
          action: moderationActionLabel(recorded?.action ?? dataset.modAction),
          board: recorded?.boardId ?? dataset.boardId ?? '',
          reason: publicReasonLabel(recorded?.reasonCode ?? publicReason),
        }),
      };
      const loaded = await pageController.loadCurrentRoute();
      state = pageController.getState?.() ?? loaded;
      render();
    } catch (error) {
      renderUiError(error);
    }
  }

  function currentSessionViewModel() {
    if (loginState?.viewModel?.authenticated) {
      return loginState.viewModel;
    }

    return state?.session ?? null;
  }

  function currentBoardId(actionElement) {
    const datasetBoardId = actionElement?.dataset?.boardId;
    if (datasetBoardId) return datasetBoardId;

    return (
      state?.viewModel?.board?.id ||
      state?.viewModel?.board?.slug ||
      state?.viewModel?.boards?.[0]?.id ||
      state?.viewModel?.boards?.[0]?.slug ||
      null
    );
  }

  const reportDialog = createReportDialog({
    root,
    windowLike,
    getSession: () => currentSessionViewModel(),
    submit: (request, session) => {
      if (reportClient) return reportClient(request, session);
      if (forumDataAdapter?.submitCategorizedReport) {
        return forumDataAdapter.submitCategorizedReport(request, session);
      }
      throw { code: 'report_unavailable', status: 501 };
    },
    requestLogin: async (origin) => {
      storage?.setItem?.('elix.login.return_route', origin || '#/');
      await navigate('#/login');
    },
    route: () => windowLike?.location?.hash ?? '',
  });

  function render() {
    if (!root || !state?.viewModel) return;

    const viewModel = viewModelForRender();
    const previousDraftId = replyDraft?.id;
    const active = root.ownerDocument?.activeElement;
    const focusedReply = active && root.contains?.(active) && active?.dataset?.replyBody !== undefined
      ? { start: active.selectionStart, end: active.selectionEnd, scroll: active.scrollTop } : null;
    syncInlineReplyDraft(viewModel);
    if (composeAuthor !== viewModel.session?.subjectDid) {
      composeBody = '';
      composeAuthor = viewModel.session?.subjectDid;
      homeSlot = viewModel.session?.authRail === 'v3_hosted'
        ? (ensureDraftSync(), cache.open(composeAuthor, ['home'], ({ body }) => {
            if (!bound || homeSlot !== captured || composeBody) return;
            composeBody = body;
            render();
          })) : null;
      const captured = homeSlot;
    }
    if (threadDraft && threadDraft.authorDid !== viewModel.session?.subjectDid) threadDraft = null;
    const login = loginStateForRender();
    const bodyHtml = renderPageBody(viewModel, {
      login,
      preferences: uiPreferences,
      notice: uiNotice,
      threadDraft,
      composeBody,
      replyDraft,
      deliberationResponses,
      accountBusy,
    });
    closeCommunity?.();
    closeCommunity = null;
    root.innerHTML = renderAppShell({ viewModel, bodyHtml, uiPreferences });
    refreshAllDraftStatuses();
    mountDraftSyncSettings();
    const panel = root.querySelector?.('[data-community-account]');
    if (panel && communitySession && viewModel.session?.authenticated) {
      const session = communitySession(viewModel.session.subjectDid);
      if (session && session.did === viewModel.session.subjectDid)
        closeCommunity = mountCommunityAccount(panel, session);
    }
    if (focusedReply && previousDraftId === replyDraft?.id && !replyDraft?.submitting) {
      const field = root.querySelector?.('[data-reply-body]');
      field?.focus?.({ preventScroll: true });
      field?.setSelectionRange?.(focusedReply.start, focusedReply.end);
      if (field) field.scrollTop = focusedReply.scroll;
    }
    reportDialog.sync();
    uiNotice = null;
  }

  function stop() {
    void cache.flush();
    reportDialog.destroy();
    closeCommunity?.();
    closeCommunity = null;
    notificationPoller.stop();
    unsubscribePage?.();
    unsubscribePage = null;
    if (pollTimer) {
      windowLike.clearInterval(pollTimer);
      pollTimer = null;
    }

    if (bound) {
      root?.removeEventListener?.('click', handleClick);
      root?.removeEventListener?.('input', handleInput);
      root?.removeEventListener?.('submit', handleSubmit);
      root?.removeEventListener?.('pointerdown', handlePointerDown);
      root?.removeEventListener?.('pointerup', handlePointerUp);
      windowLike?.removeEventListener?.('hashchange', handleHashChange);
      windowLike?.removeEventListener?.('pagehide', handleDraftPageHide);
      windowLike?.removeEventListener?.('pageshow', handleDraftPageShow);
      windowLike?.removeEventListener?.('online', handleDraftOnline);
      windowLike?.document?.removeEventListener?.('visibilitychange', handleDraftVisibilityChange);
      root?.removeEventListener?.('compositionstart', handleCompositionStart);
      root?.removeEventListener?.('compositionend', handleCompositionEnd);
      bound = false;
    }
  }

  function bindEvents() {
    if (bound) return;
    unsubscribePage = pageController.subscribe?.((updated, change) => {
      const previousDraftId = replyDraft?.id;
      const previousOwner = currentSessionViewModel()?.subjectDid;
      state = updated;
      if (previousOwner !== currentSessionViewModel()?.subjectDid) {
        render();
        return;
      }
      reportDialog.sync();
      if (change?.kind === 'notifications' && state?.route?.pageId !== PAGE_IDS.notifications) {
        updateNotificationBadges();
        return;
      }
      syncInlineReplyDraft(viewModelForRender());
      const replyScopeChanged = previousDraftId !== replyDraft?.id;
      // A background badge refresh must not replace an active text field.
      const active = windowLike.document?.activeElement;
      if (root?.querySelector?.('.reaction-picker[open]')) return;
      if (!replyScopeChanged && active && root?.contains?.(active) && active.matches?.('input, textarea, select, [contenteditable="true"]')) return;
      render();
    });

    root?.addEventListener?.('click', handleClick);
    root?.addEventListener?.('input', handleInput);
    root?.addEventListener?.('submit', handleSubmit);
    root?.addEventListener?.('pointerdown', handlePointerDown);
    root?.addEventListener?.('pointerup', handlePointerUp);
    windowLike?.addEventListener?.('hashchange', handleHashChange);
    windowLike?.addEventListener?.('pagehide', handleDraftPageHide);
    windowLike?.addEventListener?.('pageshow', handleDraftPageShow);
    windowLike?.addEventListener?.('online', handleDraftOnline);
    windowLike?.document?.addEventListener?.('visibilitychange', handleDraftVisibilityChange);
    root?.addEventListener?.('compositionstart', handleCompositionStart);
    root?.addEventListener?.('compositionend', handleCompositionEnd);
    bound = true;
  }

  function handleDraftVisibilityChange() {
    if (windowLike?.document?.visibilityState === 'hidden') {
      void cache.flush();
      draftController?.flush?.({ keepalive: true })?.catch?.(() => {});
    }
  }

  function handleDraftPageHide() {
    void cache.flush();
    draftController?.flush?.({ keepalive: true })?.catch?.(() => {});
  }

  function handleDraftPageShow(event) {
    if (event?.persisted) void loadCurrentRoute().catch(() => {});
    if (event?.persisted && draftController?.handleAccountSwitch) {
      draftController.handleAccountSwitch(currentSessionViewModel()?.subjectDid ?? null);
    }
  }

  function handleDraftOnline() {
    draftController?.handleReconnect?.()?.catch?.(() => {});
  }

  function handleCompositionStart() {
    draftController?.setComposing?.(true);
  }

  function handleCompositionEnd() {
    draftController?.setComposing?.(false);
  }

  function updateNotificationBadges() {
    const count = Number(state?.viewModel?.notifications?.unreadCount ?? 0);
    for (const badge of root.querySelectorAll?.('[data-notification-count]') ?? []) {
      badge.textContent = count > 99 ? '99+' : String(count);
      badge.hidden = count <= 0;
    }
    for (const dot of root.querySelectorAll?.('[data-notification-dot]') ?? []) dot.hidden = count <= 0;
    for (const indicator of root.querySelectorAll?.('[data-notification-indicator]') ?? []) {
      indicator.classList.toggle('has-unread', count > 0);
    }
  }

  function viewModelForRender() {
    const loginViewModel = loginState?.viewModel;
    let viewModel = state.viewModel;

    if (!loginViewModel?.authenticated) {
      return uiError ? { ...viewModel, error: uiError } : viewModel;
    }

    viewModel = buildAppViewModel({
      route: state.route,
      session: loginViewModel,
      forum: state.forum,
      loading: state.loading,
      error: state.error,
    });

    return uiError ? { ...viewModel, error: uiError } : viewModel;
  }

  function loginStateForRender() {
    if (!loginState) return null;

    return {
      v3Mode: loginState.v3Mode,
      v3Handle: loginState.v3Handle,
      v3Submitting: loginState.v3Submitting,
      status: loginState.status === 'login_pending' ? 'pending' : loginState.status,
      challenge: loginState.viewModel?.challenge ?? loginState.challenge,
      requestedScopes: loginState.viewModel?.scopes ?? [],
    };
  }

  async function authIntegrity(mode, token) {
    if (token) return buildRecaptchaProof(token);
    if (!integrityProvider) throw new Error('recaptcha_site_key_unconfigured');
    return integrityProvider.execute(mode === 'register' ? 'auth_register' : 'auth_login');
  }

  function renderUiError(error) {
    uiError = normalizeFrontendError(error);
    uiNotice = null;
    state = state ?? pageController.getState?.() ?? null;
    if (state) state = { ...state, loading: false, viewModel: { ...state.viewModel, loading: false } };
    render();
  }

  function selectScene(scene) {
    const nextScene = normalizeScene(scene);
    uiPreferences = { ...uiPreferences, activeScene: nextScene, coachmarkDismissed: true };
    writeUiPreference(storage, UI_STORAGE_KEYS.activeScene, nextScene);
    writeUiPreference(storage, UI_STORAGE_KEYS.coachmarkDismissed, 'true');
    render();
  }

  function setSceneTheme(scene, theme) {
    const sceneKey = normalizeScene(scene);
    const themeValue = normalizeTheme(theme);
    const preferenceKey = sceneKey === 'forum' ? 'forumTheme' : 'personalTheme';
    const storageKey =
      sceneKey === 'forum' ? UI_STORAGE_KEYS.forumTheme : UI_STORAGE_KEYS.personalTheme;

    uiPreferences = { ...uiPreferences, [preferenceKey]: themeValue };
    writeUiPreference(storage, storageKey, themeValue);
    render();
  }

  function setMotionMode(motion) {
    const nextMotion = normalizeMotionMode(motion);
    uiPreferences = { ...uiPreferences, motionMode: nextMotion };
    writeUiPreference(storage, UI_STORAGE_KEYS.motionMode, nextMotion);
    render();
  }

  function dismissSwipeCoachmark() {
    uiPreferences = { ...uiPreferences, coachmarkDismissed: true };
    writeUiPreference(storage, UI_STORAGE_KEYS.coachmarkDismissed, 'true');
    render();
  }

  return {
    start,
    navigate,
    loadCurrentRoute,
    startLogin,
    pollLoginOnce,
    revokeSession,
    signOut,
    render,
    stop,
  };
}

function downloadJson(windowLike, value, filename) {
  const BlobCtor = windowLike?.Blob ?? globalThis.Blob;
  const documentLike = windowLike?.document;
  if (!BlobCtor || !documentLike?.createElement || !windowLike?.URL?.createObjectURL) return;
  const blob = new BlobCtor([JSON.stringify(value, null, 2)], { type: 'application/json' });
  const url = windowLike.URL.createObjectURL(blob);
  const link = documentLike.createElement('a');
  link.href = url;
  link.download = filename;
  link.click?.();
  windowLike.URL.revokeObjectURL?.(url);
}

function readUiPreferences(storage) {
  return {
    activeScene: normalizeScene(storage?.getItem?.(UI_STORAGE_KEYS.activeScene)),
    personalTheme: normalizeTheme(storage?.getItem?.(UI_STORAGE_KEYS.personalTheme)),
    forumTheme: normalizeTheme(storage?.getItem?.(UI_STORAGE_KEYS.forumTheme)),
    motionMode: normalizeMotionMode(storage?.getItem?.(UI_STORAGE_KEYS.motionMode)),
    coachmarkDismissed: storage?.getItem?.(UI_STORAGE_KEYS.coachmarkDismissed) === 'true',
  };
}

function writeUiPreference(storage, key, value) {
  storage?.setItem?.(key, value);
}

function normalizeScene(value) {
  return value === 'forum' ? 'forum' : DEFAULT_UI_PREFERENCES.activeScene;
}

function normalizeTheme(value) {
  return ['light', 'dark', 'auto'].includes(value) ? value : DEFAULT_UI_PREFERENCES.personalTheme;
}

function normalizeMotionMode(value) {
  return ['slide', 'book', 'cube'].includes(value) ? value : DEFAULT_UI_PREFERENCES.motionMode;
}

function findActionElement(target, root) {
  if (!target) return null;

  if (typeof target.closest === 'function') {
    const element = target.closest('[data-action]');
    return isWithinRoot(element, root) ? element : null;
  }

  let node = target;
  while (node) {
    if (node.dataset?.action) {
      return isWithinRoot(node, root) ? node : null;
    }
    node = node.parentElement;
  }

  return null;
}

function findReportForm(element, root) {
  if (!element) return null;

  if (typeof element.closest === 'function') {
    const form = element.closest('[data-report-form]');
    return isWithinRoot(form, root) ? form : null;
  }

  let node = element;
  while (node) {
    if (node.dataset && 'reportForm' in node.dataset) {
      return isWithinRoot(node, root) ? node : null;
    }
    node = node.parentElement;
  }

  return null;
}

function findThreadDraftForm(element, root) {
  if (!element) return null;

  if (typeof element.closest === 'function') {
    const form = element.closest('[data-thread-draft-form]');
    return isWithinRoot(form, root) ? form : null;
  }

  let node = element;
  while (node) {
    if (node.dataset && 'threadDraftForm' in node.dataset) {
      return isWithinRoot(node, root) ? node : null;
    }
    node = node.parentElement;
  }

  return null;
}

function findFocusStageElement(target, root) {
  if (!target) return null;

  if (typeof target.closest === 'function') {
    const element = target.closest('.mobile-focus-stage');
    return isWithinRoot(element, root) ? element : null;
  }

  return null;
}

function isWithinRoot(element, root) {
  if (!element || !root) return false;
  if (element === root) return true;
  if (typeof root.contains === 'function') {
    return root.contains(element);
  }

  let node = element;
  while (node) {
    if (node === root) return true;
    node = node.parentElement;
  }

  return false;
}

function shouldRelyOnHashchange(windowLike) {
  return (
    typeof windowLike?.addEventListener === 'function' &&
    windowLike.dispatchesHashchange !== false
  );
}
