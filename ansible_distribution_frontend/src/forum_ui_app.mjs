import { normalizeFrontendError } from './error_taxonomy.mjs';
import { renderPageBody } from './forum_page_renderers.mjs';
import { renderAppShell } from './forum_shell_renderer.mjs';
import { moderationActionLabel, reasonCodeLabel } from './forum_ui_text.mjs';
import { buildAppViewModel } from './state_model.mjs';
import { t } from './web_i18n.mjs';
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
  root,
  pageController,
  sessionLifecycle,
  forumDataAdapter = null,
  integrityProvider = null,
  storage,
  windowLike = globalThis.window,
}) {
  let state = null;
  let loginState = null;
  let uiError = null;
  let uiNotice = null;
  let threadDraft = null;
  let replyDraft = null;
  let mentionSearchRequest = 0;
  let deliberationResponses = {};
  let uiPreferences = readUiPreferences(storage);
  let pollTimer = null;
  let bound = false;
  let pendingHashLoad = null;
  let swipeStartX = null;
  let accountBusy = false;

  const handleClick = async (event) => {
    const actionElement = findActionElement(event.target, root);
    const action = actionElement?.dataset?.action;
    if (!action) return;

    if (typeof event.preventDefault === 'function') {
      event.preventDefault();
    }

    try {
      if (action === 'start-login') {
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
      } else if (action === 'select-scene') {
        selectScene(actionElement.dataset.scene);
      } else if (action === 'set-scene-theme') {
        setSceneTheme(actionElement.dataset.scene, actionElement.dataset.theme);
      } else if (action === 'set-motion-mode') {
        setMotionMode(actionElement.dataset.motion);
      } else if (action === 'dismiss-swipe-coachmark') {
        dismissSwipeCoachmark();
      } else if (action === 'new-thread') {
        openThreadDraft(actionElement);
      } else if (action === 'new-poll') {
        openThreadDraft(actionElement, { type: 'poll' });
      } else if (action === 'add-poll-option') {
        addPollOption(actionElement);
      } else if (action === 'cancel-thread-draft') {
        cancelThreadDraft();
      } else if (action === 'submit-thread-draft') {
        reviewThreadDraft(actionElement);
      } else if (action === 'confirm-thread-draft') {
        await submitThreadDraft(actionElement);
      } else if (action === 'open-reply-draft') {
        openReplyDraft(actionElement);
      } else if (action === 'cancel-reply-draft') {
        cancelReplyDraft();
      } else if (action === 'toggle-reply-mention-picker') {
        toggleReplyMentionPicker();
      } else if (action === 'select-reply-mention') {
        selectReplyMention(actionElement);
      } else if (action === 'submit-reply-draft') {
        await submitReplyDraft(actionElement);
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
      } else if (action === 'submit-report') {
        await submitReport(actionElement);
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
    if (!root?.contains?.(element) || !replyDraft) return;
    if (element?.dataset?.replyBody !== undefined) {
      const body = String(element.value ?? '');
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
    return loadCurrentRoute();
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
    await loadCurrentRoute();
  }

  async function navigate(hash) {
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
    try {
      const routeHash = windowLike?.location?.hash ?? '#/';
      if (!currentSessionViewModel()?.authenticated && routeHash.startsWith('#/') && !routeHash.startsWith('#/login')) {
        storage?.setItem?.('elix.login.return_route', routeHash);
      }
      state = await pageController.loadCurrentRoute();
      if (
        replyDraft &&
        String(state?.route?.params?.threadId ?? '') !== String(replyDraft.threadId)
      ) {
        replyDraft = null;
        mentionSearchRequest += 1;
      }
      uiError = null;
      render();
      return state;
    } catch (error) {
      renderUiError(error);
      throw error;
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
    try {
      await sessionLifecycle.revokeCurrentSession();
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
    accountBusy = true;
    render();
    try {
      await sessionLifecycle.revokeCurrentSession();
      loginState = null;
      threadDraft = null;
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
    threadDraft = {
      boardId: currentBoardId(actionElement),
      title: '',
      type,
    };
    uiError = null;
    render();
  }

  function addPollOption(actionElement) {
    const form = findThreadDraftForm(actionElement, root);
    const optionList = form?.querySelector?.('[data-poll-option-list]');
    if (!optionList || optionList.querySelectorAll('[data-thread-draft-poll-option]').length >= 12) return;
    const number = optionList.querySelectorAll('[data-thread-draft-poll-option]').length + 1;
    optionList.insertAdjacentHTML('beforeend', `<label class="poll-draft-option"><input data-thread-draft-poll-option type="text" placeholder="選項 ${number}" autocomplete="off" /><span aria-hidden="true">×</span></label>`);
    const count = form.querySelector?.('[data-poll-option-count]');
    if (count) count.textContent = `${number} 個選項`;
  }

  function cancelThreadDraft() {
    threadDraft = null;
    render();
  }

  function reviewThreadDraft(actionElement) {
    const title = String(readThreadDraftTitle(actionElement)).trim();
    if (!title) return;

    threadDraft = {
      ...threadDraft,
      boardId: currentBoardId(actionElement),
      title,
      reviewing: true,
    };
    uiError = null;
    render();
  }

  async function submitThreadDraft(actionElement) {
    if (!forumDataAdapter?.submitThreadDraft) return;

    try {
      const title = threadDraft?.title ?? readThreadDraftTitle(actionElement);
      const trimmedTitle = String(title).trim();
      if (!trimmedTitle) return;

      await forumDataAdapter.submitThreadDraft({
        title: trimmedTitle,
        boardId: currentBoardId(actionElement),
        poll: readThreadDraftPoll(actionElement),
        sessionViewModel: currentSessionViewModel(),
      });

      uiError = null;
      threadDraft = null;
      uiNotice = {
        tone: 'success',
        title: t('compose.threadSubmitted.title'),
        message: t('compose.threadSubmitted.message'),
      };
      state = await pageController.loadCurrentRoute();
      render();
    } catch (error) {
      renderUiError(error);
    }
  }

  function openReplyDraft(actionElement) {
    replyDraft = {
      boardId: actionElement.dataset.boardId || currentBoardId(actionElement),
      threadId: actionElement.dataset.threadId || state?.viewModel?.thread?.id || '',
      body: '',
      selections: [],
      mentionPickerOpen: false,
      mentionQuery: '',
      mentionResults: [],
      mentionLoading: false,
      mentionError: false,
      submitting: false,
    };
    uiError = null;
    render();
  }

  function cancelReplyDraft() {
    replyDraft = null;
    mentionSearchRequest += 1;
    render();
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
    render();
    const nextTextarea = root?.querySelector?.('[data-reply-body]');
    nextTextarea?.focus?.();
    nextTextarea?.setSelectionRange?.(inserted.cursor, inserted.cursor);
  }

  async function submitReplyDraft(actionElement) {
    if (!replyDraft || !forumDataAdapter?.submitReplyDraft) return;
    const form = actionElement.closest?.('[data-reply-form]');
    const body = String(form?.querySelector?.('[data-reply-body]')?.value ?? replyDraft.body ?? '').trim();
    if (!body) return;
    replyDraft = { ...replyDraft, body, submitting: true };
    render();
    try {
      await forumDataAdapter.submitReplyDraft({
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
      replyDraft = null;
      uiError = null;
      uiNotice = {
        tone: 'success',
        title: t('thread.replySubmittedTitle'),
        message: t('thread.replySubmittedMessage'),
      };
      state = await pageController.loadCurrentRoute();
      render();
    } catch (error) {
      if (replyDraft) replyDraft = { ...replyDraft, submitting: false };
      renderUiError(error);
    }
  }

  function readThreadDraftPoll(actionElement) {
    const form = findThreadDraftForm(actionElement, root);
    if (threadDraft?.type !== 'poll') return null;
    const lines = Array.from(form?.querySelectorAll?.('[data-thread-draft-poll-option]') ?? [])
      .map((input) => String(input.value ?? '').trim()).filter(Boolean).slice(0, 12);
    if (lines.length < 2) return null;
    const durationDays = Number(form?.querySelector?.('[data-thread-draft-poll-duration]')?.value ?? 0);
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
        reactionType: element.dataset.reactionType === 'remove' ? null : element.dataset.reactionType,
        existingId: element.dataset.existingId || null,
        expectedPreviousRevision: element.dataset.revision || null,
        sessionViewModel: currentSessionViewModel(),
      });
      state = await pageController.loadCurrentRoute();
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
      ''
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
      const recorded = await forumDataAdapter.submitModerationAction({
        action: dataset.modAction,
        targetRef: dataset.targetRef,
        boardId: dataset.boardId,
        reasonCode: dataset.reasonCode,
        reportId: dataset.reportId || null,
      });

      uiError = null;
      uiNotice = {
        tone: 'success',
        title: t('moderation.actionDone.title'),
        message: t('moderation.actionDone.message', {
          action: moderationActionLabel(recorded?.action ?? dataset.modAction),
          board: recorded?.boardId ?? dataset.boardId ?? '',
          reason: reasonCodeLabel(recorded?.reasonCode ?? dataset.reasonCode),
        }),
      };
      state = await pageController.loadCurrentRoute();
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

  function render() {
    if (!root || !state?.viewModel) return;

    const viewModel = viewModelForRender();
    const login = loginStateForRender();
    const bodyHtml = renderPageBody(viewModel, {
      login,
      preferences: uiPreferences,
      notice: uiNotice,
      threadDraft,
      replyDraft,
      deliberationResponses,
      accountBusy,
    });
    root.innerHTML = renderAppShell({ viewModel, bodyHtml, uiPreferences });
    uiNotice = null;
  }

  function stop() {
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
      bound = false;
    }
  }

  function bindEvents() {
    if (bound) return;

    root?.addEventListener?.('click', handleClick);
    root?.addEventListener?.('input', handleInput);
    root?.addEventListener?.('submit', handleSubmit);
    root?.addEventListener?.('pointerdown', handlePointerDown);
    root?.addEventListener?.('pointerup', handlePointerUp);
    windowLike?.addEventListener?.('hashchange', handleHashChange);
    bound = true;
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
