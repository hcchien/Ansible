import { buildAppViewModel, initialAppState, PAGE_IDS } from './state_model.mjs';
import { DEFAULT_SESSION_VIEW_MODEL } from './session_lifecycle.mjs';

export function parseRoute(hash) {
  const normalized = normalizeHashPath(hash);
  const [path, queryString = ''] = normalized.split('?');
  if (path === '/discover') return { pageId: PAGE_IDS.discover, params: { query: new URLSearchParams(queryString).get('q') ?? '', ...feedParams(queryString) } };
  const segments = path.split('/').filter(Boolean).map(decodeURIComponent);

  if (segments.length === 0) {
    return { pageId: PAGE_IDS.home, params: feedParams(queryString) };
  }

  if (segments.length === 1 && segments[0] === 'boards') {
    return { pageId: PAGE_IDS.boards, params: {} };
  }

  if (segments.length === 2 && segments[0] === 'boards') {
    const {cursor} = feedParams(queryString);
    return { pageId: PAGE_IDS.board, params: { boardId: segments[1], ...(cursor != null ? {cursor} : {}) } };
  }

  if (segments.length === 4 && segments[0] === 'boards' && segments[2] === 'threads') {
    return {
      pageId: PAGE_IDS.thread,
      params: { boardId: segments[1], threadId: segments[3], ...feedParams(queryString) },
    };
  }

  if (
    segments.length === 4 &&
    segments[0] === 'boards' &&
    segments[2] === 'deliberations'
  ) {
    return {
      pageId: PAGE_IDS.deliberation,
      params: { boardId: segments[1], deliberationId: segments[3] },
    };
  }

  if (segments.length === 3 && segments[0] === 'content' && ['thread', 'post', 'comment', 'murmur', 'note'].includes(segments[1])) return { pageId: PAGE_IDS.content, params: { type: segments[1], id: segments[2], ...feedParams(queryString) } };

  if (segments.length === 2 && segments[0] === 'profiles') {
    return { pageId: PAGE_IDS.profile, params: { did: segments[1] } };
  }

  if (segments.length === 1 && segments[0] === 'sessions') {
    const query = new URLSearchParams(queryString);
    const verification = query.get('verification');
    if (['account', 'id', 'credential'].includes(verification)) {
      return { pageId: PAGE_IDS.sessions, params: { verification, returnTo: query.get('return') ?? '' } };
    }
    return { pageId: PAGE_IDS.sessions, params: {} };
  }

  if (segments.length === 1 && segments[0] === 'notifications') {
    const cursor = new URLSearchParams(queryString).get('cursor');
    return { pageId: PAGE_IDS.notifications, params: cursor ? {cursor} : {} };
  }

  if (segments.length === 1 && segments[0] === 'login') {
    return { pageId: PAGE_IDS.login, params: {} };
  }

  if (segments.length === 1 && segments[0] === 'moderation') {
    const query = new URLSearchParams(queryString);
    const params = {};
    if (query.get('view') === 'history') params.view = 'history';
    else if (query.get('overdue') === 'true') params.overdue = 'true';
    if (/^[0-9]{1,18}$/.test(query.get('after'))) params.after = query.get('after');
    return { pageId: PAGE_IDS.moderation, params };
  }

  if (segments.length === 1 && segments[0] === 'about') {
    return { pageId: PAGE_IDS.faq, params: {} };
  }

  return { pageId: PAGE_IDS.home, params: { recoveredFrom: path } };
}

export function routeToHash(route) {
  switch (route.pageId) {
    case PAGE_IDS.discover:
      return feedRouteHash('#/discover', route.params);
    case PAGE_IDS.home:
      return feedRouteHash('#/', route.params);

    case PAGE_IDS.boards:
      return '#/boards';

    case PAGE_IDS.board:
      return feedRouteHash(`#/boards/${encodeURIComponent(route.params.boardId)}`, {cursor:route.params.cursor});

    case PAGE_IDS.thread:
      return feedRouteHash(`#/boards/${encodeURIComponent(route.params.boardId)}/threads/${encodeURIComponent(route.params.threadId)}`, route.params);

    case PAGE_IDS.deliberation:
      return `#/boards/${encodeURIComponent(route.params.boardId)}/deliberations/${encodeURIComponent(route.params.deliberationId)}`;

    case PAGE_IDS.content:
      return feedRouteHash(`#/content/${encodeURIComponent(route.params.type)}/${encodeURIComponent(route.params.id)}`, route.params);
    case PAGE_IDS.profile:
      return `#/profiles/${encodeURIComponent(route.params.did)}`;

    case PAGE_IDS.sessions: {
      const p = route.params ?? {};
      return p.verification
        ? '#/sessions?' + new URLSearchParams({ verification: p.verification, return: p.returnTo ?? '' })
        : '#/sessions';
    }

    case PAGE_IDS.notifications:
      return `#/notifications${route.params?.cursor ? `?cursor=${encodeURIComponent(route.params.cursor)}` : ''}`;

    case PAGE_IDS.login:
      return '#/login';

    case PAGE_IDS.moderation:
      return '#/moderation' + (Object.keys(route.params ?? {}).length ? '?' + new URLSearchParams(route.params) : '');

    case PAGE_IDS.faq:
      return '#/about';

    default:
      return '#/404';
  }
}

export function createPageController({
  getCurrentHash = () => globalThis.location?.hash ||
    (/^\/(boards|content)\//.test(globalThis.location?.pathname ?? '') ? '#'+globalThis.location.pathname : '#/'),
  sessionLifecycle,
  forumDataAdapter,
  initialSessionLookup,
  initialPublicFeed,
  notificationTimeoutMs = 5000,
  progressive = true,
  historyLike = null,
}) {
  let state = initialAppState();
  let routeRequest = 0;
  const listeners = new Set();
  let notificationOwner = null;
  let notificationSnapshot = null;
  let snapshotCursor = null;
  let notificationRequest = 0;

  let feedAccountKnown = false;
  let feedAccount = null;
  let feedEpoch = 0;
  let feedResetPending = false;
  let feedAbort = null;
  const feedInstance = Math.random().toString(36).slice(2) + Date.now().toString(36);

  function cancelFeed() {
    feedAbort?.abort();
    feedAbort = null;
  }

  function observeFeedAccount(session) {
    const next = session?.authenticated ? String(session.subjectDid ?? '') : null;
    if (!feedAccountKnown) {
      feedAccountKnown = true;
      feedAccount = next;
      return;
    }
    if (next === feedAccount) return;
    feedAccount = next;
    feedEpoch++;
    feedResetPending = true;
    cancelFeed();
  }

  // Feed choices are never persisted; any account change returns to the defaults.
  sessionLifecycle.onAccountChange?.(() => {
    const current = sessionLifecycle.getState?.();
    if (current?.viewModel && current.status !== 'login_pending') observeFeedAccount(current.viewModel);
  });

  function writeFeedHistory(epoch, hash = null) {
    if (!historyLike?.replaceState) return;
    try {
      const previous = historyLike.state;
      const base = previous && typeof previous === 'object' && !Array.isArray(previous) ? previous : {};
      const next = {...base, elixFeed:{instance:feedInstance, epoch}};
      if (hash != null) historyLike.replaceState(next, '', hash);
      else historyLike.replaceState(next, '', null);
    } catch {
      // The route state is still reset if the browser refuses to rewrite history.
    }
  }

  async function loadCurrentRoute() {
    const hash = getCurrentHash();
    const route = parseRoute(hash);
    let entry = null;
    try { entry = historyLike?.state?.elixFeed ?? null; } catch {}
    const owned = entry?.instance === feedInstance;
    const epoch = owned ? entry.epoch : feedEpoch;
    if (hasFeedChoice(route) && !owned) writeFeedHistory(epoch);
    return loadRoute(route, {hash, epoch});
  }

  async function loadRoute(route, historyEntry = null) {
    const request = ++routeRequest;
    cancelFeed();
    const seed = initialPublicFeed;
    const startedEpoch = feedEpoch;
    initialPublicFeed = undefined;
    if (route.pageId === PAGE_IDS.login) {
      return setState(route, DEFAULT_SESSION_VIEW_MODEL, null);
    }

    // Never reuse the bootstrap snapshot after navigation, login or logout.
    const lookup = request === 1 && route.pageId === PAGE_IDS.home ? initialSessionLookup : undefined;
    const sessionState = await sessionLifecycle.restore({ lookup });
    const session = sessionState.viewModel;
    // A superseded URL must not start another page's API fan-out after a slow
    // session check finishes. Every active route still restores its session.
    if (request !== routeRequest) return state;

    observeFeedAccount(session);
    const routeEpoch = feedEpoch;
    const stale = startedEpoch !== feedEpoch || feedResetPending ||
      (historyEntry != null && historyEntry.epoch !== feedEpoch);
    feedResetPending = false;
    if (hasFeedChoice(route)) {
      const sameLocation = historyEntry != null && getCurrentHash() === historyEntry.hash;
      if (stale) {
        route = resetFeedRoute(route);
        if (sameLocation) writeFeedHistory(feedEpoch, routeToHash(route));
      } else if (sameLocation) {
        writeFeedHistory(feedEpoch);
      }
    }

    if (route.pageId === PAGE_IDS.sessions && session.authenticated && session.authRail === 'v3_hosted' &&
        session.subjectDid && forumDataAdapter.loadLegacyClaims) {
      return setStateWithNotifications(route, session, {deferred:[async () => {
        try { return {legacyClaims:await forumDataAdapter.loadLegacyClaims(session.subjectDid)}; }
        catch { return {legacyClaims:null}; }
      }]}, request);
    }

    if (route.pageId === PAGE_IDS.faq) {
      return setStateWithNotifications(route, session, null, request);
    }

    if (route.pageId === PAGE_IDS.home || route.pageId === PAGE_IDS.boards) {
      const abort = route.pageId === PAGE_IDS.home && typeof AbortController === 'function' ? new AbortController() : null;
      feedAbort = abort;
      const forum = await forumDataAdapter.loadForumHome({
        ...(abort ? {signal:abort.signal} : {}),
        sessionViewModel: session,
        progressive,
        includePublicFeed: route.pageId === PAGE_IDS.home,
        ...(seed && route.pageId === PAGE_IDS.home && !session.authenticated && !Object.keys(route.params ?? {}).length
          ? { initialPublicFeed: seed } : {}),
        ...timelineOptions(route.params),
      });
      if (request === routeRequest && routeEpoch !== feedEpoch) {
        // Wait for the account action's own navigation, then reload only if
        // that action did not already start one.
        await new Promise(resolve => setTimeout(resolve, 0));
        if (request !== routeRequest) return state;
        return historyEntry ? loadCurrentRoute() : loadRoute(route);
      }
      return setStateWithNotifications(route, session, forum, request);
    }

    if (route.pageId === PAGE_IDS.discover) {
      const forum = await forumDataAdapter.loadDiscoveryPage({ query: route.params.query, sessionViewModel: session, progressive, ...timelineOptions(route.params) });
      return setStateWithNotifications(route, session, forum, request);
    }

    if (route.pageId === PAGE_IDS.board) {
      const forum = await forumDataAdapter.loadBoardPage({
        boardId: route.params.boardId,
        cursor: route.params.cursor,
        sessionViewModel: session,
        progressive,
      });
      return setStateWithNotifications(route, session, forum, request);
    }

    if (route.pageId === PAGE_IDS.thread) {
      const forum = await forumDataAdapter.loadThreadPage({
        boardId: route.params.boardId,
        threadId: route.params.threadId,
        minTrustTier: route.params.minTrustTier ?? 0,
        cursor: route.params.cursor,
        sessionViewModel: session,
        progressive,
      });
      return setStateWithNotifications(route, session, forum, request);
    }

    if (route.pageId === PAGE_IDS.deliberation) {
      const forum = await forumDataAdapter.loadDeliberationPage({
        boardId: route.params.boardId,
        deliberationId: route.params.deliberationId,
        sessionViewModel: session,
        progressive,
      });
      return setStateWithNotifications(route, session, forum, request);
    }

    if (route.pageId === PAGE_IDS.content) {
      const forum = await forumDataAdapter.loadContentPage({ ...route.params, sessionViewModel: session, progressive });
      return setStateWithNotifications(route, session, forum, request);
    }

    if (route.pageId === PAGE_IDS.profile) {
      const forum = await forumDataAdapter.loadProfilePage({
        did: route.params.did,
        sessionViewModel: session,
        progressive,
      });
      return setStateWithNotifications(route, session, forum, request);
    }

    if (route.pageId === PAGE_IDS.moderation) {
      const forum = await forumDataAdapter.loadModerationConsole({
        filters: route.params,
        sessionViewModel: session,
        progressive,
      });
      return setStateWithNotifications(route, session, forum, request);
    }

    if (route.pageId === PAGE_IDS.notifications) {
      const forum = await forumDataAdapter.loadForumHome({
        sessionViewModel: session,
        progressive,
      });
      return setStateWithNotifications(route, session, forum, request);
    }

    return setStateWithNotifications(route, session, null, request);
  }

  async function setStateWithNotifications(route, session, forum, request) {
    if (request !== routeRequest) return state;
    const tasks = forum?.deferred ?? [];
    const snapshot = setState(route, session, forum ? {...forum, deferred:undefined} : forum);
    const epoch = feedEpoch;
    function runDeferred(tasks) {
      for (const task of tasks) {
        void Promise.resolve().then(() => {
          if (epoch !== feedEpoch) return null;
          return task();
        }).then(patch => {
          if (request !== routeRequest || epoch !== feedEpoch) return;
          const next = typeof patch === 'function' ? patch(state.forum) : {...state.forum, ...patch};
          const nested = next.deferred ?? [];
          const updated = setState(route, session, {...next, deferred:undefined});
          for (const listener of listeners) listener(updated);
          runDeferred(nested);
        }).catch(() => {});
      }
    }
    runDeferred(tasks);
    // Only an explicit visit to Notifications loads its data here. Ordinary
    // navigation never starts notification API calls; the client poller owns it.
    if (route.pageId === PAGE_IDS.notifications) {
      for (const listener of listeners) listener(snapshot);
      return refreshNotifications({cursor: route.params?.cursor ?? null});
    }
    return snapshot;
  }

  async function refreshNotifications({cursor = null} = {}) {
    const session = state.session;
    if (!session?.authenticated || typeof forumDataAdapter.loadNotifications !== 'function') return state;
    const owner = notificationOwner;
    const request = ++notificationRequest;
    let timer;
    let notifications;
    try {
      notifications = await Promise.race([
        Promise.resolve().then(() => forumDataAdapter.loadNotifications({
          sessionViewModel: session, boards: state.forum?.boards ?? null,
          ...(cursor ? {cursor} : {}),
        })),
        new Promise((_, reject) => {
          timer = setTimeout(() => reject(new Error('notifications_timeout')), notificationTimeoutMs);
        }),
      ]);
    } catch {
      notifications = {...(snapshotCursor === cursor && notificationSnapshot ? notificationSnapshot : {items: [], unreadCount: 0}), unavailable: true};
    } finally {
      clearTimeout(timer);
    }
    if (request !== notificationRequest || owner !== notificationOwner) return state;
    snapshotCursor = cursor;
    notificationSnapshot = notifications;
    const updated = setState(state.route, state.session, {...(state.forum ?? {}), notifications});
    for (const listener of listeners) listener(updated, {kind: 'notifications'});
    return updated;
  }

  function getState() {
    return state;
  }

  function setState(route, session, forum) {
    const owner = session?.authenticated ? session.subjectDid : null;
    if (owner !== notificationOwner) {
      notificationOwner = owner;
      notificationSnapshot = null;
      notificationRequest++;
    }
    if (!forum?.notifications) {
      const waiting = route.pageId === PAGE_IDS.notifications && session?.authenticated &&
        typeof forumDataAdapter.loadNotifications === 'function' &&
        (!notificationSnapshot || snapshotCursor !== (route.params?.cursor ?? null));
      if (waiting) {
        forum = {...forum, notifications: {loading: true, items: [], unreadCount: notificationSnapshot?.unreadCount ?? 0}};
      } else if (notificationSnapshot) {
        forum = {...forum, notifications: notificationSnapshot};
      }
    }
    state = {
      route,
      session,
      forum,
      loading: false,
      error: forum?.error ?? session?.error ?? null,
      viewModel: buildAppViewModel({ route, session, forum }),
    };

    return state;
  }

  return { loadCurrentRoute, loadRoute, refreshNotifications, getState, subscribe(listener) {
    listeners.add(listener);
    return () => listeners.delete(listener);
  } };
}

function normalizeHashPath(hash) {
  const value = hash || '#/';
  const withoutHash = value.startsWith('#') ? value.slice(1) : value;
  const path = withoutHash.startsWith('/') ? withoutHash : `/${withoutHash}`;
  return path.replace(/\/+$/, '') || '/';
}

function hasFeedChoice(route) {
  const params = route?.params ?? {};
  if (route?.pageId === PAGE_IDS.home || route?.pageId === PAGE_IDS.discover) {
    return params.sort === 'human_weighted' || params.minTrustTier === 2 || params.cursor != null;
  }
  return (route?.pageId === PAGE_IDS.thread || route?.pageId === PAGE_IDS.content) &&
    (params.minTrustTier === 2 || params.sort === 'human_weighted');
}

function resetFeedRoute(route) {
  const params = {...route.params};
  delete params.sort;
  delete params.minTrustTier;
  delete params.cursor;
  return {...route, params};
}

export function withoutFeedChoices(hash) {
  if (typeof hash !== 'string' || !hash.startsWith('#/')) return hash;
  try {
    const route = parseRoute(hash);
    return hasFeedChoice(route) ? routeToHash(resetFeedRoute(route)) : hash;
  } catch {
    return hash;
  }
}

function feedParams(queryString) {
  const query = new URLSearchParams(queryString);
  const params = {};
  if (query.get('sort') === 'human_weighted') params.sort = 'human_weighted';
  if (query.get('min_trust_tier') === '2') params.minTrustTier = 2;
  if (/^\d+$/.test(query.get('cursor') ?? '')) params.cursor = query.get('cursor');
  return params;
}

function timelineOptions(params = {}) {
  return {cursor: params.cursor ?? null, sort: params.sort ?? 'chronological', minTrustTier: params.minTrustTier ?? 0};
}

function feedRouteHash(base, params = {}) {
  const query = new URLSearchParams();
  if (params.query) query.set('q', params.query);
  if (params.sort === 'human_weighted') query.set('sort', params.sort);
  if (params.minTrustTier === 2) query.set('min_trust_tier', '2');
  if (params.cursor != null) query.set('cursor', String(params.cursor));
  return base + (query.size ? `?${query}` : '');
}
