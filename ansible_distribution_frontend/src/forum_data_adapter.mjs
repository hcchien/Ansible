import { createReportClient } from './report_client.mjs';
import { writeV3Content } from './v3_hosted_auth_client.mjs';
import {
  createHostedWebThread,
  createWebDeliberation,
  fetchBoardDeliberation,
  fetchBoardDeliberations,
  fetchBoardModerationState,
  fetchContextNoteStatuses,
  fetchForumHostInfo,
  fetchHostedBoards,
  submitBoardPollVote,
  submitWebDeliberationStatement,
  submitWebDeliberationVote,
  fetchWebDeliberationResponses,
  withdrawWebDeliberationVote,
  requestWebDeliberationExport,
  fetchWebModerationActions,
  fetchWebModerationReports,
  submitWebModerationAction,
  submitWebReport,
} from './forum_host_client.mjs';
import {
  fetchEngagement,
  fetchAuthorTimeline,
  fetchTimelineFeed,
  fetchBoardExternalContent,
  fetchBoardFeed,
  fetchPublicProfile,
  searchActors,
  searchPublicContent,
  fetchThreadFeed,
  fetchCommunityNotes,
} from './appview_client.mjs';
import {
  containsMentionToken,
  normalizeMentionDids,
  normalizeMentionReferences,
} from './web_mentions.mjs';
import {
  createWebNotificationReadStore,
  projectWebReplyNotifications,
} from './web_notifications.mjs';
import {
  createPasskeySignedOperation,
  createPasskeySignedThread,
} from './web_publication_client.mjs';
import { ERROR_TYPES, normalizeFrontendError, notFoundError, scopeError } from './error_taxonomy.mjs';
import {
  applyModerationStateToThreads,
  groupReportsByBoard,
  normalizeModerationAction,
  normalizeModerationState,
  normalizeReport,
  validateReportDraft,
} from './moderation_model.mjs';
import { createRelayApiClient } from './relay_api_client.mjs';

const PROHIBITED_CREDENTIAL_CLAIMS = new Set([
  'nationalid',
  'legalname',
  'birthdate',
  'documentnumber',
  'passportnumber',
  'nationalidhash',
  'passportnumberhash',
  'rawproviderassertion',
]);

export function mergeCommunityNotes(notes = [], statuses = []) {
  const byId = new Map(statuses.map((status) => [status?.note_id, status]));
  return notes.map((note) => ({
    ...note,
    aggregate: byId.get(note?.note_id) ?? null,
  }));
}

export function createForumDataAdapter({
  relayBaseUrl,
  // The AppView is a separate read service; external/federated content is
  // surfaced only through it. Defaults to the relay base URL so dev works
  // out of the box, but production points it at the AppView origin.
  appViewBaseUrl = relayBaseUrl,
  storage = globalThis.localStorage,
  fetchImpl = globalThis.fetch,
  forumHostClient = {
    fetchForumHostInfo,
    fetchHostedBoards,
    createHostedWebThread,
    submitWebReport,
    fetchWebModerationReports,
    fetchWebModerationActions,
    submitWebModerationAction,
    fetchBoardModerationState,
    fetchContextNoteStatuses,
    submitBoardPollVote,
    fetchBoardDeliberations,
    fetchBoardDeliberation,
    createWebDeliberation,
    submitWebDeliberationStatement,
    submitWebDeliberationVote,
    fetchWebDeliberationResponses,
    withdrawWebDeliberationVote,
    requestWebDeliberationExport,
  },
  webPublicationClient = { createPasskeySignedThread, createPasskeySignedOperation },
  appViewClient = {
    fetchEngagement,
  fetchAuthorTimeline,
    fetchTimelineFeed,
    fetchBoardExternalContent,
    fetchBoardFeed,
    fetchPublicProfile,
    searchActors,
    searchPublicContent,
    fetchThreadFeed,
    fetchCommunityNotes,
  },
}) {
  const notificationReadStore = createWebNotificationReadStore({ storage });
  const publicHandleCache = new Map();
  // Accepted local writes bridge AppView indexing latency without pretending
  // that an unsigned or failed publication succeeded.
  const acceptedReactions = new Map();
  let engagementGeneration = 0;
  function rememberReaction(response, targetType, targetId, reactionType, subjectDid) {
    const publication = response?.publication;
    if (response?.accepted && publication?.entity_id && publication?.operation_id) {
      acceptedReactions.set(`${targetType}:${targetId}:${subjectDid}`, {
        targetType, targetId, subjectDid, removed: reactionType === null,
        reaction: { id: publication.entity_id, revision: publication.operation_id,
          authorDid: subjectDid, signingAuthorDid: subjectDid, reactionType },
      });
    }
    return response;
  }
  function mergeAcceptedReactions(threads) {
    for (const thread of threads) {
      for (const [targetType, entity] of [['thread', thread], ...(thread.posts ?? []).map((post) => ['post', post])]) {
        for (const [key, pending] of acceptedReactions) {
          if (pending.targetType !== targetType || pending.targetId !== entity.id) continue;
          const current = (entity.reactions ?? []).find((r) => (r.signingAuthorDid || r.authorDid) === pending.subjectDid);
          if ((!current && pending.removed) || current?.revision === pending.reaction.revision) {
            acceptedReactions.delete(key);
            continue;
          }
          entity.reactions = (entity.reactions ?? []).filter((r) => (r.signingAuthorDid || r.authorDid) !== pending.subjectDid);
          if (!pending.removed) entity.reactions.push(pending.reaction);
          entity.likeCount = entity.reactions.length;
        }
      }
    }
  }
  const mentionProfileCache = new Map();
  const firstFeedPageSize = 10;
  const olderFeedPageSize = 50;

  async function loadCurrentContent(type, id) {
    const api = createRelayApiClient({relayBaseUrl, fetchImpl});
    const result = await api.getJson(`/api/v3/content/${encodeURIComponent(type)}/${encodeURIComponent(id)}`);
    return {item: result.content};
  }

  async function loadSubscriptions(sessionViewModel) {
    if (!sessionViewModel?.authenticated || sessionViewModel.authRail !== 'v3_hosted') return {status:'signed_out', boardIds:[]};
    try {
      const data = await createRelayApiClient({relayBaseUrl, fetchImpl}).getJson('/api/v3/board-subscriptions',
        {authenticated:true, signal:AbortSignal.timeout(15000)});
      if (!Array.isArray(data?.board_ids) || !data.board_ids.every(id => typeof id === 'string')) throw new Error('invalid_subscription_receipt');
      return {status:'ready', boardIds:data.board_ids};
    } catch { return {status:'error', boardIds:[]}; }
  }

  async function setBoardSubscription({boardId, subscribed, sessionViewModel}) {
    if (!sessionViewModel?.authenticated || sessionViewModel.authRail !== 'v3_hosted') throw new Error('hosted_session_required');
    const receipt = await createRelayApiClient({relayBaseUrl, fetchImpl}).postJson('/api/v3/board-subscriptions',
      {board_id:boardId, subscribed}, {authenticated:true, signal:AbortSignal.timeout(15000)});
    if (typeof receipt?.board_id !== 'string' || receipt.subscribed !== subscribed) throw new Error('invalid_subscription_receipt');
    return receipt;
  }

  function emptyHome(sessionViewModel) {
    return {...buildForumHomeViewModel({host: null, boards: [], sessionViewModel}), subscriptions:{status:sessionViewModel?.authenticated ? 'loading' : 'signed_out', boardIds:[]}};
  }
  function metadataTask(sessionViewModel) {
    return () => loadForumHome({sessionViewModel});
  }
  function engagementTask(items, sessionViewModel) {
    const generation = engagementGeneration;
    return async () => {
      try {
        const targets = [...new Map(items.filter(i => ['thread','post','comment','murmur','note'].includes(i.entity_type))
          .map(i => [i.entity_type + ':' + i.entity_id, {entity_type:i.entity_type, entity_id:i.entity_id}])).values()];
        const stats = new Map();
        for (let offset = 0; offset < targets.length; offset += 100) {
          const result = await (appViewClient.fetchEngagement ?? fetchEngagement)({appViewBaseUrl, fetchImpl,
            targets: targets.slice(offset, offset + 100),
            viewerDid: sessionViewModel?.authenticated ? sessionViewModel.subjectDid : null});
          for (const row of result.items ?? []) stats.set(row.entity_type + ':' + row.entity_id, row);
        }
        return current => {
          if (generation !== engagementGeneration) return current;
          const raw = i => i ? {...i, ...stats.get(i.entity_type + ':' + i.entity_id)} : i;
          const thread = t => {
            const stat = stats.get('thread:' + t.id);
            return {...t, ...(stat ? {reactionCount:stat.reaction_count, myReaction:stat.my_reaction,
              replyCount:stat.comment_count, engagementLoaded:true} : {}),
              posts:(t.posts ?? []).map(p => {
                const r = stats.get('post:' + p.id);
                return r ? {...p, reactionCount:r.reaction_count, myReaction:r.my_reaction,
                  engagementLoaded:true} : p;
              })};
          };
          return {...current,
            ...(current.publicFeed ? {publicFeed:{...current.publicFeed, items:current.publicFeed.items.map(raw)}} : {}),
            ...(current.discovery ? {discovery:{...current.discovery, posts:current.discovery.posts.map(raw)}} : {}),
            ...(current.content ? {content:raw(current.content)} : {}),
            ...(current.threads ? {threads:current.threads.map(thread)} : {}),
            ...(current.thread ? {thread:thread(current.thread)} : {}),
            ...(current.contentReplies ? {contentReplies:current.contentReplies.map(raw)} : {})};
        };
      } catch { return {engagementUnavailable:true}; }
    };
  }

  async function loadForumHome({ sessionViewModel, initialPublicFeed, includePublicFeed = false, progressive = false,
    cursor = null, sort = 'chronological', minTrustTier = 0, signal } = {}) {
    // Read metadata and the single timeline concurrently; never fan out across
    // boards or re-fetch every author just to render the home feed.
    const feedRequest = includePublicFeed ? loadFeed() : Promise.resolve(null);
    async function loadFeed() {
      try {
        const guestHome = !sessionViewModel?.authenticated;
        const page = (guestHome ? initialPublicFeed : null) ?? await appViewClient.fetchTimelineFeed({
          guestHome,
          appViewBaseUrl, fetchImpl,
          readerDid: sessionViewModel?.authenticated ? sessionViewModel.subjectDid : null,
          authenticatedHome: sessionViewModel?.authenticated && sessionViewModel.authRail === 'v3_hosted',
          cursor, sort, minTrustTier,
          ...(signal ? {signal} : {}),
          limit: cursor == null && (progressive || !sessionViewModel?.authenticated)
            ? firstFeedPageSize : olderFeedPageSize,
          includeEngagement: !progressive,
        });
        return {items: page.items ?? [], nextCursor: page.next_cursor,
          hasMore: page.has_more, unavailable: page.unavailable === true};
      } catch {
        return {items: [], unavailable: true};
      }
    }
    if (progressive && includePublicFeed) {
      const publicFeed = await feedRequest;
      return {...emptyHome(sessionViewModel), publicFeed,
        deferred:[metadataTask(sessionViewModel), engagementTask(publicFeed.items, sessionViewModel)]};
    }
    const [host, boardsResponse, publicFeed] = await Promise.all([
      forumHostClient.fetchForumHostInfo({ relayBaseUrl, fetchImpl }),
      forumHostClient.fetchHostedBoards({ relayBaseUrl, fetchImpl }),
      feedRequest,
    ]);
    const home = {...buildForumHomeViewModel({host, boards: boardsResponse.boards ?? [], sessionViewModel}),
      subscriptions:{status:sessionViewModel?.authenticated && sessionViewModel.authRail === 'v3_hosted' ? 'loading' : 'signed_out', boardIds:[]},
      ...(sessionViewModel?.authenticated && sessionViewModel.authRail === 'v3_hosted'
        ? {deferred:[async () => ({subscriptions:await loadSubscriptions(sessionViewModel)})]} : {})};
    return publicFeed ? {...home, publicFeed} : home;
  }

  async function loadContentPage({type, id, sessionViewModel, progressive = false, cursor = null} = {}) {
    const home = progressive ? emptyHome(sessionViewModel) : await loadForumHome({sessionViewModel});
    try {
      const api = createRelayApiClient({relayBaseUrl: appViewBaseUrl, fetchImpl});
      const response = progressive ? await loadCurrentContent(type, id)
        : await api.getJson(`/api/v1/content/${encodeURIComponent(type)}/${encodeURIComponent(id)}`);
      if (progressive) {
        const rootId = response.item.thread_id || response.item.payload?.threadId || id;
        return {...home, content:{...response.item, engagement_loaded:false}, contentReplies:[], repliesLoading:true,
          deferred:[metadataTask(sessionViewModel), engagementTask([response.item], sessionViewModel), async () => {
            try {
              const page = await appViewClient.fetchThreadFeed({appViewBaseUrl, fetchImpl, threadId:rootId,
                cursor, limit:50, includeEngagement:false, contentOnly:true});
              const replies = (page.items ?? []).filter(i => ['post','comment'].includes(i.entity_type) && i.entity_id !== id);
              return {contentReplies:replies, repliesLoading:false, repliesNextCursor:page.has_more ? page.next_cursor : null};
            } catch { return {repliesLoading:false, repliesUnavailable:true}; }
          }]};
      }
      try {
        const rootId = response.item.thread_id || response.item.payload?.threadId || id;
        const replies = await loadThreadFeed(rootId);
        return {...home, content: response.item, contentReplies: (replies?.items ?? []).filter(item => ['post', 'comment'].includes(item.entity_type) && !(item.entity_type === type && item.entity_id === id)), error: null};
      } catch (error) { return {...home, content: response.item, contentReplies: [], error: normalizeFrontendError(error)}; }
    } catch (error) {
      return {...home, content: null, contentReplies: [], error: normalizeFrontendError(error)};
    }
  }

  async function loadDiscoveryPage({query = '', sessionViewModel, progressive = false,
    cursor = null, sort = 'chronological', minTrustTier = 0} = {}) {
    query = String(query).trim().slice(0, 200);
    if (progressive) {
      let page;
      try { page = query
        ? await appViewClient.searchPublicContent({appViewBaseUrl, fetchImpl, query, limit:50, includeEngagement:false})
        : await appViewClient.fetchTimelineFeed({appViewBaseUrl, fetchImpl, cursor, sort, minTrustTier, limit:50, includeEngagement:false});
      } catch { page = {items:[], unavailable:true}; }
      return {...emptyHome(sessionViewModel), discovery:{posts:page.items ?? [], actors:[], boards:[],
        nextCursor:page.next_cursor, hasMore:page.has_more, unavailable:page.unavailable},
        deferred:[engagementTask(page.items ?? [], sessionViewModel), async () => {
          const home = await loadForumHome({sessionViewModel});
          const actors = query ? await appViewClient.searchActors({appViewBaseUrl, fetchImpl, query, limit:30}).catch(() => ({items:[]})) : {items:[]};
          return current => ({...current, ...home, discovery:{...current.discovery, actors:actors.items ?? [],
            boards:home.boards.filter(b => !query || `${b.title} ${b.description ?? ''}`.toLowerCase().includes(query.toLowerCase()))}});
        }]};
    }
    const [home, results] = await Promise.all([
      loadForumHome({sessionViewModel}),
      Promise.allSettled([
        query ? appViewClient.searchActors({appViewBaseUrl, fetchImpl, query, limit: 30})
          : Promise.resolve({items: []}),
        query ? appViewClient.searchPublicContent({appViewBaseUrl, fetchImpl, query, limit: 20,
          viewerDid: sessionViewModel?.authenticated ? sessionViewModel.subjectDid : null})
          : appViewClient.fetchTimelineFeed({appViewBaseUrl, fetchImpl, cursor, sort, minTrustTier, limit: 50,
            viewerDid: sessionViewModel?.authenticated ? sessionViewModel.subjectDid : null}),
      ]),
    ]);
    const page = results[1].status === 'fulfilled' ? results[1].value : {};
    return {...home, discovery: {
      actors: results[0].status === 'fulfilled' ? results[0].value.items ?? [] : [],
      posts: page.items ?? [], nextCursor: page.next_cursor, hasMore: page.has_more,
      boards: home.boards.filter(board => !query || `${board.title} ${board.description ?? ''}`.toLocaleLowerCase().includes(query.toLocaleLowerCase())),
      unavailable: results.some(result => result.status === 'rejected'),
    }};
  }

  async function loadLegacyClaims(owner) {
    const result = await createRelayApiClient({relayBaseUrl, fetchImpl}).getJson(
      '/api/v3/legacy-claim', {authenticated:true, signal:AbortSignal.timeout(10000)});
    if (result?.target_did !== owner || !Array.isArray(result.claims)) throw new Error('account_changed');
    return result.claims.length;
  }

  async function privateAuthor({did, subscribed, sessionViewModel: session}) {
    if (!session?.authenticated || session.authRail !== 'v3_hosted' || !session.subjectDid || session.subjectDid === did) {
      throw new Error('hosted_session_required');
    }
    const receipt = await createRelayApiClient({relayBaseUrl, fetchImpl}).postJson(
      '/api/v3/private-authors', {author_did:did, expected_author_did:session.subjectDid, subscribed},
      {authenticated:true, signal:AbortSignal.timeout(15000)});
    if (receipt?.author_did !== did || typeof receipt.subscribed !== 'boolean' ||
        (subscribed !== undefined && receipt.subscribed !== subscribed)) throw new Error('invalid_subscription_receipt');
    return receipt.subscribed;
  }

  async function loadProfilePage({ did, sessionViewModel, progressive = false } = {}) {
    const identity = String(did ?? '').trim();
    const preference = async () => {
      if (!sessionViewModel?.authenticated || sessionViewModel.authRail !== 'v3_hosted' ||
          identity === sessionViewModel.subjectDid) return {};
      try { return {privateAuthor:await privateAuthor({did:identity,sessionViewModel})}; }
      catch { return {privateAuthor:'error'}; }
    };
    if (progressive) {
      let page;
      try { page = await appViewClient.fetchAuthorTimeline({appViewBaseUrl, fetchImpl, did:identity, limit:100, includeEngagement:false}); }
      catch { page = {items:[], unavailable:true}; }
      return {...emptyHome(sessionViewModel), profile:{did:identity, missing:false},
        profilePosts:buildPublicProfileEntries(page.items ?? []), profilePostsUnavailable:Boolean(page.unavailable),
        deferred:[metadataTask(sessionViewModel), preference, async () => {
          try { return {profile:normalizePublicProfile(await appViewClient.fetchPublicProfile({appViewBaseUrl, fetchImpl, did:identity}), identity)}; }
          catch (error) { return {profile:{did:identity, missing:true, unavailable:error?.status !== 404}}; }
        }]};
    }
    const home = await loadForumHome({ sessionViewModel });
    const [profileResult, timelineResult] = await Promise.allSettled([
      appViewClient.fetchPublicProfile({
        appViewBaseUrl,
        fetchImpl,
        did: identity,
      }),
      appViewClient.fetchAuthorTimeline({
        appViewBaseUrl,
        fetchImpl,
        did: identity,
        limit: 100,
      }),
    ]);

    const profile = profileResult.status === 'fulfilled'
      ? normalizePublicProfile(profileResult.value, identity)
      : {
          did: identity,
          handle: null,
          displayName: null,
          bio: null,
          reputationTier: null,
          missing: true,
          unavailable: profileResult.reason?.status !== 404,
        };
    const profilePosts = timelineResult.status === 'fulfilled'
      ? buildPublicProfileEntries(timelineResult.value?.items ?? [])
      : [];

    return {
      ...home,
      profile,
      ...await preference(),
      profilePosts,
      profilePostsUnavailable: timelineResult.status === 'rejected',
      error: null,
    };
  }

  async function loadBoardPage({ boardId, sessionViewModel, progressive = false, cursor = null } = {}) {
    if (progressive) {
      // Start independent metadata now, but never make it a prerequisite for
      // displaying the feed already filtered by the public read plane.
      const feedRequest = appViewClient.fetchBoardFeed({appViewBaseUrl, fetchImpl, boardId, cursor,
        limit:cursor == null ? firstFeedPageSize : olderFeedPageSize,
        includeEngagement:false, contentOnly:true, rootsOnly:true});
      const metadataRequest = Promise.resolve().then(() => loadForumHome({sessionViewModel})).catch(() => null);
      const feed = await feedRequest;
      const home = emptyHome(sessionViewModel);
      const board = {id:boardId, slug:boardId, title:boardId};
      const threads = buildThreadsFromFeed(feed.items ?? []);
      return {...home, board, threads, boardFeed:{hasMore:feed.has_more, nextCursor:feed.next_cursor},
        deferred:[engagementTask(feed.items ?? [], sessionViewModel), async () => {
        const metadata = await metadataRequest;
        if (!metadata) return current => current;
        const resolvedBoard = metadata.boards.find(b => boardMatchesRoute(b, boardId));
        if (!resolvedBoard) return {...metadata, board:{...board, missing:true}, error:notFoundError('board_not_found', {boardId})};
        return {...metadata, board:resolvedBoard, deferred:[...(metadata.deferred ?? []), async () => {
          const [moderationState, externalContent, deliberations] = await Promise.all([
            loadPublicModerationState(resolvedBoard.id), loadBoardExternalContent(resolvedBoard), loadBoardDeliberations(resolvedBoard.id)]);
          return current => ({...current, moderationState, externalContent,
            threads:applyModerationStateToThreads(current.threads, moderationState),
            deliberations:(deliberations?.deliberations ?? []).map(normalizeDeliberation)});
        }]};
      }]};
    }
    const home = await loadForumHome({ sessionViewModel });
    const board = home.boards.find((candidate) => boardMatchesRoute(candidate, boardId));

    if (!board) {
      return {
        ...home,
        board: {
          id: boardId,
          slug: boardId,
          title: boardId,
          description: null,
          missing: true,
        },
        threads: [],
        moderationState: normalizeModerationState(null),
        error: notFoundError('board_not_found', { boardId }),
      };
    }

    const [moderationState, externalContent, feedResponse, deliberationsResponse] = await Promise.all([
      loadPublicModerationState(board.id),
      loadBoardExternalContent(board),
      loadBoardFeed(board.id, sessionViewModel),
      loadBoardDeliberations(board.id),
    ]);

    const rawThreads = buildThreadsFromFeed(feedResponse?.items ?? []);
    await fillMissingAuthorHandles(rawThreads);

    return {
      ...home,
      board,
      threads: applyModerationStateToThreads(rawThreads, moderationState),
      deliberations: (deliberationsResponse?.deliberations ?? []).map(normalizeDeliberation),
      moderationState,
      externalContent,
      error: null,
    };
  }

  async function loadDeliberationPage({ boardId, deliberationId, sessionViewModel } = {}) {
    const boardPage = await loadBoardPage({ boardId, sessionViewModel });
    if (boardPage.board?.missing) {
      return { ...boardPage, deliberation: null };
    }
    try {
      const response = await forumHostClient.fetchBoardDeliberation({
        relayBaseUrl,
        fetchImpl,
        boardId: boardPage.board.id,
        deliberationId,
      });
      let viewerResponses = {};
      if (
        sessionViewModel?.authenticated &&
        typeof forumHostClient.fetchWebDeliberationResponses === 'function'
      ) {
        const own = await forumHostClient.fetchWebDeliberationResponses({
          relayBaseUrl,
          storage,
          fetchImpl,
          boardId: boardPage.board.id,
          deliberationId,
        });
        viewerResponses = own?.responses ?? {};
      }
      return {
        ...boardPage,
        deliberation: {
          ...normalizeDeliberation(response?.deliberation),
          viewerResponses,
        },
        error: null,
      };
    } catch (error) {
      return {
        ...boardPage,
        deliberation: null,
        error: normalizeFrontendError(error),
      };
    }
  }

  async function loadBoardDeliberations(boardId) {
    if (typeof forumHostClient.fetchBoardDeliberations !== 'function') {
      return { deliberations: [] };
    }
    try {
      return await forumHostClient.fetchBoardDeliberations({
        relayBaseUrl,
        fetchImpl,
        boardId,
      });
    } catch {
      return { deliberations: [], unavailable: true };
    }
  }

  async function loadThreadPage({ boardId, threadId, sessionViewModel, progressive = false, minTrustTier = 0, cursor = null } = {}) {
    if (progressive) {
      const root = await loadCurrentContent('thread', threadId);
      const threads = buildThreadsFromFeed([{...root.item, engagement_loaded:false}]);
      const thread = threads[0];
      if (!thread) return {...emptyHome(sessionViewModel), error:notFoundError('thread_not_found', {threadId})};
      return {...emptyHome(sessionViewModel), board:{id:boardId, title:boardId}, thread, threads,
        repliesLoading:true, deferred:[engagementTask([root.item], sessionViewModel), async () => {
          const home = await loadForumHome({sessionViewModel});
          return {...home, board:home.boards.find(b => boardMatchesRoute(b, boardId)) ?? {id:boardId, missing:true}};
        }, async () => {
          try {
            const page = await appViewClient.fetchThreadFeed({appViewBaseUrl, fetchImpl, threadId, cursor, minTrustTier, limit:50, includeEngagement:false, contentOnly:true});
            const loaded = buildThreadsFromFeed([root.item, ...(page.items ?? []).filter(i => i.entity_id !== threadId)]);
            return current => ({...current, repliesLoading:false, repliesNextCursor:page.has_more ? page.next_cursor : null,
              thread:{...current.thread, posts:loaded[0]?.posts ?? []},
              deferred:[engagementTask(page.items ?? [], sessionViewModel)]});
          } catch { return {repliesLoading:false, repliesUnavailable:true}; }
        }, async () => {
          const [notes, statuses] = await Promise.all([loadCommunityNotes(threadId), loadContextNoteStatuses(threadId)]);
          return {communityNotes:mergeCommunityNotes(notes?.notes ?? [], statuses?.statuses ?? [])};
        }]};
    }
    const home = await loadForumHome({ sessionViewModel });
    const board = home.boards.find((candidate) => boardMatchesRoute(candidate, boardId));

    if (!board) {
      return {
        ...home,
        board: {
          id: boardId,
          slug: boardId,
          title: boardId,
          description: null,
          missing: true,
        },
        thread: null,
        threads: [],
        moderationState: normalizeModerationState(null),
        error: notFoundError('board_not_found', { boardId }),
      };
    }

    const [moderationState, threadFeedResponse, notesResponse, statusesResponse] = await Promise.all([
      loadPublicModerationState(board.id),
      loadThreadFeed(threadId),
      loadCommunityNotes(threadId),
      loadContextNoteStatuses(threadId),
    ]);
    const threads = applyModerationStateToThreads(
      buildThreadsFromFeed(threadFeedResponse?.items ?? []),
      moderationState,
    );
    await fillMissingAuthorHandles(threads);
    await fillMissingMentionReferences(threads);
    const thread = threads.find((candidate) => candidate.id === threadId) ?? null;

    return {
      ...home,
      board,
      thread,
      threads,
      moderationState,
      communityNotes: mergeCommunityNotes(
        notesResponse?.notes ?? [],
        statusesResponse?.statuses ?? [],
      ),
      externalContent: null,
      error: thread ? null : notFoundError('thread_not_found', { boardId, threadId }),
    };
  }

  async function loadBoardFeed(boardId, sessionViewModel) {
    if (typeof appViewClient.fetchBoardFeed !== 'function') {
      return { items: [] };
    }

    try {
      return await appViewClient.fetchBoardFeed({
        appViewBaseUrl,
        fetchImpl,
        boardId,
        viewerDid: sessionViewModel?.authenticated ? sessionViewModel.subjectDid : null,
      });
    } catch {
      return { items: [] };
    }
  }

  async function loadThreadFeed(threadId) {
    if (typeof appViewClient.fetchThreadFeed !== 'function') return { items: [] };
    const items = [];
    let cursor;
    do {
      const page = await appViewClient.fetchThreadFeed({ appViewBaseUrl, fetchImpl, threadId, cursor });
      items.push(...(page.items ?? []));
      if (!page.has_more || page.next_cursor == null || page.next_cursor === cursor) break;
      cursor = page.next_cursor;
    } while (true);
    return { items };
  }

  async function loadCommunityNotes(targetRef) {
    if (typeof appViewClient.fetchCommunityNotes !== 'function') return { notes: [] };
    try {
      return await appViewClient.fetchCommunityNotes({ appViewBaseUrl, fetchImpl, targetRef });
    } catch {
      return { notes: [], unavailable: true };
    }
  }

  async function loadContextNoteStatuses(targetRef) {
    if (typeof forumHostClient.fetchContextNoteStatuses !== 'function') return { statuses: [] };
    try {
      return await forumHostClient.fetchContextNoteStatuses({ relayBaseUrl, fetchImpl, targetRef });
    } catch {
      return { statuses: [], unavailable: true };
    }
  }

  // AppView profiles carry display names and handles when a public profile op
  // exists. A Relay-registered handle is also public, stable DID anchor data,
  // however, and older accounts may have one without a profile op. Resolve it
  // only as a presentation fallback; it never changes the author DID or any
  // authorization decision.
  async function fillMissingAuthorHandles(threads) {
    mergeAcceptedReactions(threads);
    const authors = [];
    for (const thread of threads) {
      authors.push(thread, ...(thread.reactions ?? []), ...(thread.posts ?? []));
      for (const post of thread.posts ?? []) authors.push(...(post.reactions ?? []));
    }

    await Promise.all(
      authors.map(async (author) => {
        if (author?.authorHandle || !String(author?.authorDid ?? '').startsWith('did:')) return;
        const handle = await resolveRelayHandle(author.authorDid);
        if (handle) author.authorHandle = handle;
      }),
    );
  }

  async function resolveRelayHandle(did) {
    const identity = String(did ?? '').trim();
    if (!identity.startsWith('did:')) return null;
    if (!publicHandleCache.has(identity)) {
      const request = createRelayApiClient({ relayBaseUrl, fetchImpl })
        .getJson(`/api/v1/identity/handle/${encodeURIComponent(identity)}`)
        .then((response) => String(response?.handle ?? '').trim() || null)
        .catch(() => null);
      publicHandleCache.set(identity, request);
    }
    return publicHandleCache.get(identity);
  }

  async function fillMissingMentionReferences(threads) {
    if (typeof appViewClient.fetchPublicProfile !== 'function') return;
    const posts = threads.flatMap((thread) => thread.posts ?? []);
    await Promise.all(posts.map(async (post) => {
      const body = String(post.content ?? post.body ?? '');
      const existing = Array.isArray(post.mentions) ? post.mentions : [];
      const seen = new Set(existing.map((mention) => mention.did));
      for (const did of post.mentionDids ?? []) {
        if (seen.has(did) || existing.length >= 10) continue;
        if (!mentionProfileCache.has(did)) {
          mentionProfileCache.set(
            did,
            appViewClient.fetchPublicProfile({ appViewBaseUrl, fetchImpl, did }).catch(() => null),
          );
        }
        const profile = await mentionProfileCache.get(did);
        const displayName = String(profile?.display_name ?? profile?.displayName ?? '').trim();
        const handle = String(profile?.handle ?? '').trim().replace(/^@/, '');
        const candidates = [
          displayName ? `@${displayName}` : null,
          handle ? `@${handle}` : null,
        ].filter(Boolean);
        const token = candidates.find((candidate) => containsMentionToken(body, candidate));
        if (!token) continue;
        existing.push({ did, token });
        seen.add(did);
      }
      post.mentions = existing;
    }));
  }

  // Share only live requests. No notification bodies, sessions or visibility
  // decisions are retained after completion or shared between accounts/pages.
  const notificationRequests = new Map();
  async function loadNotifications(options = {}) {
    const session = options.sessionViewModel;
    if (!session?.authenticated || session.authRail !== 'v3_hosted') {
      return loadNotificationsPage(options);
    }
    const key = JSON.stringify([session.subjectDid, options.cursor ?? null]);
    const existing = notificationRequests.get(key);
    if (existing) return existing;
    const pending = loadNotificationsPage(options);
    notificationRequests.set(key, pending);
    try {
      return await pending;
    } finally {
      if (notificationRequests.get(key) === pending) notificationRequests.delete(key);
    }
  }

  async function loadNotificationsPage({ sessionViewModel, boards = null, cursor = null } = {}) {
    const subjectDid = sessionViewModel?.subjectDid;
    if (!sessionViewModel?.authenticated || !subjectDid) {
      return { items: [], unreadCount: 0 };
    }

    if (sessionViewModel.authRail === 'v3_hosted') {
      const path = '/api/v3/notifications' + (cursor ? `?cursor=${encodeURIComponent(cursor)}` : '');
      const response = await createRelayApiClient({relayBaseUrl, fetchImpl}).getJson(path, {authenticated: true, signal: AbortSignal.timeout(5000)});
      if (response.account_did !== subjectDid) throw new Error('notification_account_mismatch');
      const read = new Set(notificationReadStore.migrateReadIds(subjectDid, response.source_dids ?? []));
      const items = (response.items ?? []).map((item) => ({...item,
        isRead: read.has(item.id) || (item.readAliases ?? []).some((id) => read.has(id)),
      }));
      notificationReadStore.markAllRead(subjectDid, items.filter((item) => item.isRead).map((item) => item.id));
      const safetyOpen = Number.isSafeInteger(response.safety_open) && response.safety_open > 0 ? response.safety_open : 0;
      return {items, ...(safetyOpen ? {safetyOpen} : {}), unreadCount: items.filter((item) => !item.isRead).length + safetyOpen,
        nextCursor: response.next_cursor, hasMore: response.has_more};
    }

    let availableBoards = boards;
    if (!Array.isArray(availableBoards)) {
      const response = await forumHostClient.fetchHostedBoards({
        relayBaseUrl,
        fetchImpl,
      });
      availableBoards = (response?.boards ?? []).map(normalizeHostedBoard);
    }

    const feeds = await Promise.all(
      availableBoards.map(async (board) => ({
        boardId: board.id,
        ...(await loadBoardFeed(board.id)),
      })),
    );
    const subjectDids = [
      subjectDid,
      ...(sessionViewModel.identityAliases ?? []),
    ];
    const items = projectWebReplyNotifications({
      feeds,
      subjectDids,
      readIds: notificationReadStore.readIds(subjectDid),
    });
    return {
      items,
      unreadCount: items.filter((item) => !item.isRead).length,
    };
  }

  function markNotificationRead({ sessionViewModel, notificationId }) {
    if (!sessionViewModel?.subjectDid || !notificationId) return;
    notificationReadStore.markRead(sessionViewModel.subjectDid, notificationId);
  }

  function markAllNotificationsRead({ sessionViewModel, notificationIds }) {
    if (!sessionViewModel?.subjectDid) return;
    notificationReadStore.markAllRead(
      sessionViewModel.subjectDid,
      notificationIds ?? [],
    );
  }

  // External (federated) content is fetched ONLY when the board host opted in
  // via posting_policy.external_inclusion. Anonymous public web has no per-user
  // opt-in, so the board opt-in is the sole gate here. The AppView is a separate
  // service and may be down — a failure degrades to an empty external section
  // and must never take the board page down (constitution Base Rule 6 spirit:
  // a public read failing closed-but-renderable, never a hard error).
  async function loadBoardExternalContent(board) {
    if (board?.postingPolicy?.externalInclusion !== true) {
      return null;
    }

    if (typeof appViewClient.fetchBoardExternalContent !== 'function') {
      return { items: [], unavailable: true };
    }

    try {
      const response = await appViewClient.fetchBoardExternalContent({
        appViewBaseUrl,
        fetchImpl,
        boardId: board.id,
      });
      return {
        items: (response?.items ?? []).map(normalizeExternalItem),
        nextCursor: response?.next_cursor ?? null,
        hasMore: Boolean(response?.has_more),
        unavailable: false,
      };
    } catch {
      return { items: [], unavailable: true };
    }
  }

  // The moderation-state endpoint is public and reason-coded by design
  // (constitution Base Rule 6); a failure must not take the board page down.
  async function loadPublicModerationState(boardId) {
    if (typeof forumHostClient.fetchBoardModerationState !== 'function') {
      return normalizeModerationState(null);
    }

    try {
      const state = await forumHostClient.fetchBoardModerationState({
        relayBaseUrl,
        fetchImpl,
        boardId,
      });
      return normalizeModerationState(state);
    } catch {
      return normalizeModerationState(null);
    }
  }

  async function hostedWrite(options) {
    const receipt = await writeV3Content({ relayBaseUrl, fetchImpl, ...options });
    return { ...receipt, publication: { ...receipt, operation_id: receipt.publication_id } };
  }

  async function submitThreadDraft({
    title, content = '', type = 'thread', boardId, poll = null,
    idempotencyKey = null, draftId = null, draftRevision = null, entityId = null,
    sessionViewModel,
  }) {
    if (!sessionViewModel?.capabilities?.canPost) {
      throw scopeError('forum:post');
    }

    if (sessionViewModel?.authRail === 'v3_hosted') {
      if (!['thread', 'note', 'murmur'].includes(type)) throw new Error('unsupported_content_type');
      const payload = type === 'thread' ? { boardId, title, content, ...(poll ? { poll } : {}) }
        : { content, visibility: 'public', ...(type === 'note' ? { title } : {}) };
      const key = idempotencyKey || (typeof globalThis.crypto?.randomUUID === 'function' ? globalThis.crypto.randomUUID() : null);
      return normalizeThreadSubmission(await hostedWrite({
        entityType: type,
        ...(entityId ? { entityId } : {}),
        payload,
        expectedAuthorDid: sessionViewModel.subjectDid,
        ...(key ? { idempotencyKey: key } : {}),
        ...(draftId && draftRevision ? { draftId, draftRevision } : {}),
        protocolVersion: '3',
      }));
    }

    if (type !== 'thread') throw new Error('unsupported_content_type');

    if (
      typeof forumHostClient.fetchForumHostInfo !== 'function' &&
      typeof forumHostClient.createHostedWebThread === 'function'
    ) {
      const legacyFixtureResponse = await forumHostClient.createHostedWebThread({
        relayBaseUrl,
        storage,
        fetchImpl,
        boardId,
        title,
      });
      return normalizeThreadSubmission(legacyFixtureResponse);
    }

    const [host, boardsResponse] = await Promise.all([
      forumHostClient.fetchForumHostInfo({ relayBaseUrl, fetchImpl }),
      forumHostClient.fetchHostedBoards({ relayBaseUrl, fetchImpl }),
    ]);
    const boards = boardsResponse.boards ?? [];
    const selectedBoardId =
      boardId ??
      (String(boards[0]?.board_id ?? boards[0]?.hosted_board_id ?? '') || null);
    const board = boards.find(
      (candidate) =>
        String(candidate.board_id ?? candidate.hosted_board_id ?? '') === selectedBoardId,
    );
    if (!board) throw notFoundError('board_not_found', { boardId: selectedBoardId });

    const publisher =
      forumHostClient.createPasskeySignedThread ??
      webPublicationClient.createPasskeySignedThread;
    const response = await publisher({
      relayBaseUrl,
      storage,
      fetchImpl,
      authorDid: sessionViewModel.subjectDid,
      targetForumHost:
        host.canonical_base_url ?? host.base_url ?? relayBaseUrl,
      boardId: String(board.board_id ?? board.hosted_board_id),
      boardPolicyVersion: board.access_policy_version ?? 1,
      ...(entityId ? { entityId } : {}),
      title,
      content,
      poll,
    });

    return normalizeThreadSubmission(response);
  }

  async function searchMentionActors({ query, sessionViewModel } = {}) {
    const normalized = String(query ?? '').trim().replace(/^@/, '');
    if (!normalized || typeof appViewClient.searchActors !== 'function') return [];
    const response = await appViewClient.searchActors({
      appViewBaseUrl,
      fetchImpl,
      query: normalized,
      limit: 10,
    });
    const excludingDid = String(sessionViewModel?.subjectDid ?? '').trim();
    return (response?.items ?? [])
      .map((actor) => ({
        did: String(actor?.did ?? '').trim(),
        handle: String(actor?.handle ?? '').trim() || null,
        displayName: String(actor?.display_name ?? actor?.displayName ?? '').trim() || null,
        avatarUrl: String(actor?.avatar_url ?? actor?.avatarUrl ?? '').trim() || null,
      }))
      .filter((actor) => actor.did.startsWith('did:') && actor.did !== excludingDid)
      .slice(0, 10);
  }

  async function submitReplyDraft({
    body,
    boardId,
    threadId,
    mentionDids = [],
    mentions = [],
    idempotencyKey = null,
    draftId = null,
    draftRevision = null,
    entityId = null,
    sessionViewModel,
  }) {
    if (!sessionViewModel?.capabilities?.canReply) throw scopeError('forum:reply');
    const content = String(body ?? '').trim();
    if (!content) throw notFoundError('reply_body_required');
    if (sessionViewModel?.authRail === 'v3_hosted') {
      const normalizedDids = normalizeMentionDids(mentionDids, { excludingDid: sessionViewModel.subjectDid });
      const key = idempotencyKey || (typeof globalThis.crypto?.randomUUID === 'function' ? globalThis.crypto.randomUUID() : null);
      return hostedWrite({
        entityType: 'post',
        ...(entityId ? { entityId } : {}),
        payload: {
          content, boardId, threadId,
          mentionDids: normalizedDids,
          mentions: normalizeMentionReferences(mentions, { allowedDids: normalizedDids }),
        },
        expectedAuthorDid: sessionViewModel.subjectDid,
        ...(key ? { idempotencyKey: key } : {}),
        ...(draftId && draftRevision ? { draftId, draftRevision } : {}),
        protocolVersion: '3',
      });
    }


    const [host, boardsResponse] = await Promise.all([
      forumHostClient.fetchForumHostInfo({ relayBaseUrl, fetchImpl }),
      forumHostClient.fetchHostedBoards({ relayBaseUrl, fetchImpl }),
    ]);
    const board = (boardsResponse.boards ?? []).find(
      (candidate) =>
        String(candidate.board_id ?? candidate.hosted_board_id ?? '') === String(boardId),
    );
    if (!board) throw notFoundError('board_not_found', { boardId });

    const publisher =
      forumHostClient.createPasskeySignedOperation ??
      webPublicationClient.createPasskeySignedOperation;
    const normalizedMentionDids = normalizeMentionDids(mentionDids, {
      excludingDid: sessionViewModel.subjectDid,
    });
    const normalizedMentions = normalizeMentionReferences(mentions, {
      allowedDids: normalizedMentionDids,
    });
    return publisher({
      relayBaseUrl,
      storage,
      fetchImpl,
      authorDid: sessionViewModel.subjectDid,
      targetForumHost: host.canonical_base_url ?? host.base_url ?? relayBaseUrl,
      boardId: String(board.board_id ?? board.hosted_board_id),
      boardPolicyVersion: board.access_policy_version ?? 1,
      action: 'forum.reply',
      entityType: 'post',
      parentId: String(threadId),
      payload: {
        content,
        mentionDids: normalizedMentionDids,
        ...(normalizedMentions.length ? { mentions: normalizedMentions } : {}),
      },
    });
  }

  async function submitReaction({ boardId, targetType, targetId, reactionType,
    existingId, expectedPreviousRevision, sessionViewModel }) {
    engagementGeneration++;
    if (!sessionViewModel?.capabilities?.canReact) throw scopeError('forum:react');
    const targetTypes = sessionViewModel?.authRail === 'v3_hosted'
      ? ['thread', 'post', 'comment', 'note', 'murmur'] : ['thread', 'post'];
    if (!targetTypes.includes(targetType) || !targetId ||
        (reactionType !== null && !['thumbsUp', 'happy', 'sad', 'angry'].includes(reactionType))) {
      throw notFoundError('invalid_reaction');
    }
    const payload = { targetType, targetId, ...(reactionType ? { reactionType } : {}) };
    if (existingId) {
      const response = await submitContentMutation({
        action: reactionType === null ? 'forum.delete' : 'forum.edit',
        entityType: 'reaction', entityId: existingId, boardId,
        expectedPreviousRevision, payload, sessionViewModel,
      });
      return rememberReaction(response, targetType, targetId, reactionType, sessionViewModel.subjectDid);
    }
    if (reactionType === null) throw notFoundError('reaction_not_found');
    if (sessionViewModel?.authRail === 'v3_hosted') {
      return rememberReaction(await hostedWrite({ entityType: 'reaction', payload }),
        targetType, targetId, reactionType, sessionViewModel.subjectDid);
    }

    const [host, boardsResponse] = await Promise.all([
      forumHostClient.fetchForumHostInfo({ relayBaseUrl, fetchImpl }),
      forumHostClient.fetchHostedBoards({ relayBaseUrl, fetchImpl }),
    ]);
    const board = (boardsResponse.boards ?? []).find((b) => String(b.board_id ?? b.hosted_board_id) === String(boardId));
    if (!board) throw notFoundError('board_not_found', { boardId });
    const publisher = forumHostClient.createPasskeySignedOperation ?? webPublicationClient.createPasskeySignedOperation;
    const response = await publisher({ relayBaseUrl, storage, fetchImpl,
      authorDid: sessionViewModel.subjectDid,
      targetForumHost: host.canonical_base_url ?? host.base_url ?? relayBaseUrl,
      boardId: String(board.board_id ?? board.hosted_board_id),
      boardPolicyVersion: board.access_policy_version ?? 1,
      action: 'forum.react', entityType: 'reaction', parentId: String(targetId), payload,
    });
    return rememberReaction(response, targetType, targetId, reactionType, sessionViewModel.subjectDid);
  }

  async function submitPollVote({ boardId, pollId, optionId, sessionViewModel }) {
    if (!sessionViewModel?.capabilities?.canPost) throw scopeError('forum:post');

    if (sessionViewModel?.authRail === 'v3_hosted') {
      return createRelayApiClient({ relayBaseUrl, fetchImpl }).postJson(
        `/api/v3/boards/${encodeURIComponent(boardId)}/polls/${encodeURIComponent(pollId)}/votes`,
        { option_id: optionId }, { authenticated: true });
    }
    if (typeof forumHostClient.submitBoardPollVote !== 'function') {
      throw notFoundError('poll_not_found', { boardId, pollId });
    }
    return forumHostClient.submitBoardPollVote({
      relayBaseUrl, storage, fetchImpl, boardId, pollId, optionId,
    });
  }

  async function submitDeliberationDraft({
    boardId,
    title,
    prompt,
    exportMode,
    sessionViewModel,
  }) {
    if (!sessionViewModel?.capabilities?.canPost) throw scopeError('forum:post');
    return forumHostClient.createWebDeliberation({
      relayBaseUrl,
      storage,
      fetchImpl,
      boardId,
      title,
      prompt,
      exportMode,
    });
  }

  async function submitDeliberationStatement({
    boardId,
    deliberationId,
    text,
    sessionViewModel,
  }) {
    if (!sessionViewModel?.capabilities?.canPost) throw scopeError('forum:post');
    return forumHostClient.submitWebDeliberationStatement({
      relayBaseUrl,
      storage,
      fetchImpl,
      boardId,
      deliberationId,
      text,
    });
  }

  async function submitDeliberationVote({
    boardId,
    deliberationId,
    statementId,
    stance,
    supersedesIntentId = null,
    sessionViewModel,
  }) {
    if (!sessionViewModel?.capabilities?.canPost) throw scopeError('forum:post');
    return forumHostClient.submitWebDeliberationVote({
      relayBaseUrl,
      storage,
      fetchImpl,
      boardId,
      deliberationId,
      statementId,
      stance,
      supersedesIntentId,
    });
  }

  async function exportDeliberation({
    boardId,
    deliberationId,
    view = 'aggregates',
    sessionViewModel,
  }) {
    if (!sessionViewModel?.authenticated) throw scopeError('forum:read');
    return forumHostClient.requestWebDeliberationExport({
      relayBaseUrl,
      storage,
      fetchImpl,
      boardId,
      deliberationId,
      view,
    });
  }

  async function withdrawDeliberationVote({
    boardId,
    deliberationId,
    statementId,
    supersedesIntentId,
    sessionViewModel,
  }) {
    if (!sessionViewModel?.capabilities?.canPost) throw scopeError('forum:post');
    if (!supersedesIntentId) throw notFoundError('deliberation_response_not_found');
    return forumHostClient.withdrawWebDeliberationVote({
      relayBaseUrl,
      storage,
      fetchImpl,
      boardId,
      deliberationId,
      statementId,
      supersedesIntentId,
    });
  }

  async function submitContentMutation({
    action,
    entityType,
    entityId,
    boardId,
    expectedPreviousRevision,
    payload,
    sessionViewModel,
  }) {
    const requiredCapability =
      action === 'forum.edit' ? 'canEdit' : 'canDelete';
    if (!sessionViewModel?.capabilities?.[requiredCapability]) {
      throw scopeError(action === 'forum.edit' ? 'forum:edit' : 'forum:delete');
    }

    if (sessionViewModel?.authRail === 'v3_hosted') {
      return hostedWrite({ entityType, entityId, payload,
        action: action === 'forum.edit' ? 'update' : 'delete', expectedRevision: expectedPreviousRevision });
    }

    const [host, boardsResponse] = await Promise.all([
      forumHostClient.fetchForumHostInfo({ relayBaseUrl, fetchImpl }),
      forumHostClient.fetchHostedBoards({ relayBaseUrl, fetchImpl }),
    ]);
    const board = (boardsResponse.boards ?? []).find(
      (candidate) =>
        String(candidate.board_id ?? candidate.hosted_board_id ?? '') ===
        String(boardId),
    );
    if (!board) throw notFoundError('board_not_found', { boardId });

    const publisher =
      forumHostClient.createPasskeySignedOperation ??
      webPublicationClient.createPasskeySignedOperation;
    return publisher({
      relayBaseUrl,
      storage,
      fetchImpl,
      authorDid: sessionViewModel.subjectDid,
      targetForumHost: host.canonical_base_url ?? host.base_url ?? relayBaseUrl,
      boardId: String(board.board_id ?? board.hosted_board_id),
      boardPolicyVersion: board.access_policy_version ?? 1,
      action,
      entityType,
      entityId,
      expectedPreviousRevision,
      payload,
    });
  }

  // POST /web/reports. Validates the draft locally first (mirrors the relay
  // rule set) so the picker can fail fast, then submits over the cookie rail.
  async function submitReport({
    targetKind,
    targetRef,
    boardId,
    reasonCode,
    note,
    sessionViewModel,
  }) {
    if (!sessionViewModel?.authenticated) {
      throw signInRequiredError();
    }

    const draftError = validateReportDraft({ reasonCode, note });
    if (draftError) {
      throw draftError;
    }

    const { report, duplicate } = await forumHostClient.submitWebReport({
      relayBaseUrl,
      storage,
      fetchImpl,
      targetKind,
      targetRef,
      boardId,
      reasonCode,
      note: String(note ?? '').trim() || null,
    });

    return { report: normalizeReport(report), duplicate: Boolean(duplicate) };
  }

  const categorizedReportClient = createReportClient({ relayBaseUrl, fetchImpl });
  async function submitCategorizedReport(request, sessionViewModel) {
    return categorizedReportClient(request, sessionViewModel);
  }

  // Loads the moderator console: open reports grouped by board + the audit
  // trail. A relay 403 not_board_moderator becomes a renderable console state
  // instead of a thrown error.
  async function decideSafety(body) {
    const result = await createRelayApiClient({relayBaseUrl, fetchImpl}).postJson(
      '/api/v3/safety/decisions', body, {authenticated:true, signal:AbortSignal.timeout(15000)});
    if (result.id !== body.id || result.status !== (body.decision === 'dismissed' ? 'dismissed' : 'actioned')) {
      throw new Error('invalid_safety_decision');
    }
  }

  async function loadModerationConsole({ sessionViewModel, filters = {} } = {}) {
    const board = await loadBoardConsole(sessionViewModel);
    if (sessionViewModel?.authenticated && sessionViewModel.authRail === 'v3_hosted' && sessionViewModel.canReviewSafety) {
      const params = new URLSearchParams();
      if (filters.view === 'history') params.set('view', 'history');
      if (filters.after) params.set('after', filters.after);
      if (filters.view !== 'history' && [true, false, 'true', 'false'].includes(filters.overdue)) {
        params.set('overdue', String(filters.overdue));
      }
      const queue = await createRelayApiClient({relayBaseUrl, fetchImpl}).getJson(
        '/api/v3/safety/cases?' + params, {authenticated:true, signal:AbortSignal.timeout(15000)});
      if (queue.account_did !== sessionViewModel.subjectDid) throw new Error('safety_account_mismatch');
      board.moderation.safety = queue;
    }
    return board;
  }

  async function loadBoardConsole(sessionViewModel) {
    if (!sessionViewModel?.authenticated) {
      return {
        moderation: {
          status: 'signed_out',
          reportGroups: [],
          auditActions: [],
          error: null,
        },
      };
    }

    try {
      const [reportsResponse, actionsResponse] = await Promise.all([
        forumHostClient.fetchWebModerationReports({
          relayBaseUrl,
          storage,
          fetchImpl,
          status: 'open',
        }),
        forumHostClient.fetchWebModerationActions({
          relayBaseUrl,
          storage,
          fetchImpl,
        }),
      ]);

      return {
        moderation: {
          status: 'moderator',
          reportGroups: groupReportsByBoard(
            (reportsResponse?.reports ?? [])
              .map(normalizeReport)
              .filter((report) => report.reviewer === 'board'),
          ),
          auditActions: (actionsResponse?.actions ?? []).map(
            normalizeModerationAction,
          ),
          error: null,
        },
      };
    } catch (error) {
      const semanticError = normalizeFrontendError(error);

      if (semanticError.type === ERROR_TYPES.notBoardModerator) {
        return {
          moderation: {
            status: 'not_moderator',
            reportGroups: [],
            auditActions: [],
            error: semanticError,
          },
        };
      }

      throw error;
    }
  }

  // POST /web/moderation/actions — every action is reason-coded and lands in
  // the audit trail relay-side.
  async function submitModerationAction({
    action,
    targetRef,
    boardId,
    reasonCode,
    reportId,
  }) {
    const response = await forumHostClient.submitWebModerationAction({
      relayBaseUrl,
      storage,
      fetchImpl,
      action,
      targetRef,
      boardId,
      reasonCode,
      reportId: reportId ?? null,
    });

    return normalizeModerationAction(response?.action);
  }

  return {
    loadForumHome,
    loadDiscoveryPage,
    loadProfilePage,
    loadContentPage,
    loadBoardPage,
    loadLegacyClaims,
    privateAuthor,
    setBoardSubscription,
    loadDeliberationPage,
    loadThreadPage,
    loadNotifications,
    markNotificationRead,
    markAllNotificationsRead,
    submitThreadDraft,
    searchMentionActors,
    submitReplyDraft,
    submitReaction,
    submitPollVote,
    submitDeliberationDraft,
    submitDeliberationStatement,
    submitDeliberationVote,
    withdrawDeliberationVote,
    exportDeliberation,
    submitContentMutation,
    submitReport,
    submitCategorizedReport,
    loadModerationConsole,
    decideSafety,
    submitModerationAction,
  };
}

function normalizeDeliberation(raw) {
  if (!raw || typeof raw !== 'object') return null;
  return {
    ...raw,
    id: String(raw.id ?? ''),
    boardId: String(raw.board_id ?? raw.boardId ?? ''),
    exportMode: raw.export_mode ?? raw.exportMode ?? 'aggregates_only',
    statementCount: Number(raw.statement_count ?? raw.statementCount ?? 0),
    participantCount: Number(raw.participant_count ?? raw.participantCount ?? 0),
    statements: Array.isArray(raw.statements)
      ? raw.statements.map((statement) => ({
          ...statement,
          id: String(statement.id ?? ''),
          text: String(statement.text ?? ''),
        }))
      : [],
    report: raw.report && typeof raw.report === 'object' ? raw.report : null,
  };
}

function normalizePublicProfile(raw, fallbackDid) {
  return {
    did: String(raw?.did ?? fallbackDid ?? '').trim(),
    handle: cleanPublicText(raw?.handle),
    displayName: cleanPublicText(raw?.display_name ?? raw?.displayName),
    bio: cleanPublicText(raw?.bio),
    avatarUrl: cleanPublicText(raw?.avatar_url ?? raw?.avatarUrl),
    reputationTier: cleanPublicText(
      raw?.reputation_tier ?? raw?.reputationTier,
    ),
    trustTier: raw?.trust_tier ?? raw?.trustTier ?? null,
    publicCredentials: Array.isArray(raw?.public_credentials)
      ? raw.public_credentials.map(normalizePublicCredential).filter(Boolean)
      : [],
    missing: false,
    unavailable: false,
  };
}

function normalizePublicCredential(raw) {
  const credentialType = cleanPublicText(raw?.credential_type ?? raw?.credentialType);
  const issuerDid = cleanPublicText(raw?.issuer_did ?? raw?.issuerDid);
  const badge = cleanPublicText(raw?.badge);
  const value = cleanPublicText(raw?.value);
  const validUntil = cleanPublicText(raw?.valid_until ?? raw?.validUntil);
  if (!credentialType || !issuerDid || !badge || !value) return null;
  return { credentialType, issuerDid, badge, value, validUntil };
}

export function buildPublicProfileEntries(items = []) {
  const publicItems = items.filter((item) => {
    const visibility = String(item?.visibility ?? 'public').trim().toLowerCase();
    return visibility === '' || visibility === 'public';
  });
  const threads = new Map(
    publicItems
      .filter((item) => item?.entity_type === 'thread' || item?.entityType === 'thread')
      .map((item) => [String(item.entity_id ?? item.entityId ?? ''), item]),
  );
  const entries = new Map();

  for (const item of publicItems) {
    const type = item?.entity_type ?? item?.entityType;
    const id = String(item?.entity_id ?? item?.entityId ?? '').trim();
    if (!id) continue;
    const payload = item?.payload && typeof item.payload === 'object' ? item.payload : {};

    if (type === 'post') {
      if (cleanPublicText(payload.parentPostId ?? payload.parent_post_id)) continue;
      const threadId = cleanPublicText(
        item.thread_id ?? item.threadId ?? payload.threadId ?? payload.thread_id,
      );
      const boardId = cleanPublicText(
        item.board_id ?? item.boardId ?? payload.boardId ?? payload.board_id,
      );
      if (!threadId || !boardId) continue;
      const thread = threads.get(threadId);
      const threadPayload = thread?.payload ?? {};
      entries.set(`thread:${threadId}`, profileEntry(item, {
        id,
        type: 'discussion',
        title: cleanPublicText(
          payload.title ?? payload.threadTitle ?? threadPayload.title,
        ),
        body: cleanPublicText(
          payload.content ?? threadPayload.description,
        ) ?? '',
        boardId,
        threadId,
        createdAt: item.created_at ?? item.createdAt ?? thread?.created_at ?? thread?.createdAt,
      }));
      continue;
    }

    if (type === 'thread') {
      const threadId = id;
      if (!entries.has(`thread:${threadId}`)) {
        entries.set(`thread:${threadId}`, profileEntry(item, {
          id,
          type: 'discussion',
          title: cleanPublicText(payload.title),
          body: cleanPublicText(payload.description) ?? '',
          boardId: cleanPublicText(
            item.board_id ?? item.boardId ?? payload.boardId ?? payload.board_id,
          ),
          threadId,
          createdAt: item.created_at ?? item.createdAt,
        }));
      }
      continue;
    }

    if (type === 'note' || type === 'murmur') {
      entries.set(`${type}:${id}`, profileEntry(item, {
        id,
        type,
        title: cleanPublicText(payload.title),
        body: cleanPublicText(payload.body) ?? '',
        boardId: null,
        threadId: null,
        createdAt: item.created_at ?? item.createdAt,
      }));
    }
  }

  return [...entries.values()].sort((a, b) => {
    const aTime = Date.parse(a.createdAt ?? '') || 0;
    const bTime = Date.parse(b.createdAt ?? '') || 0;
    return bTime - aTime;
  });
}

function profileEntry(item, entry) {
  return {
    ...entry,
    trustTier: item.trust_tier ?? item.trustTier ?? null,
    sigVerified: typeof (item.sig_verified ?? item.sigVerified) === 'boolean'
      ? (item.sig_verified ?? item.sigVerified)
      : null,
    authorDid: cleanPublicText(item.author_did ?? item.authorDid),
    authorHandle: cleanPublicText(item.author_handle ?? item.authorHandle),
    authorDisplayName: cleanPublicText(
      item.author_display_name ?? item.authorDisplayName,
    ),
    reputationTier: cleanPublicText(
      item.reputation_tier ?? item.reputationTier,
    ) ?? 'basic',
  };
}

function cleanPublicText(value) {
  const text = String(value ?? '').trim();
  return text || null;
}

function signInRequiredError() {
  return {
    type: ERROR_TYPES.unauthenticated,
    message: 'sign_in_required',
    retryable: false,
    code: 'sign_in_required',
    detail: undefined,
  };
}

export function buildForumHomeViewModel({
  host,
  boards,
  sessionViewModel = {},
}) {
  const normalizedBoards = boards.map(normalizeHostedBoard);

  return {
    host: normalizeForumHost(host),
    boards: normalizedBoards,
    primaryBoardId: normalizedBoards[0]?.id ?? null,
    capabilities: {
      canCreateThread: Boolean(
        host?.capabilities?.create_threads &&
          sessionViewModel?.capabilities?.canPost,
      ),
      canReply: Boolean(sessionViewModel?.capabilities?.canReply),
    },
    trustTier: sessionViewModel?.trustTier ?? 'anonymous',
  };
}

export function normalizeForumHost(host) {
  return {
    id: host?.forum_host_id ?? '',
    displayName: host?.display_name ?? '',
    capabilities: {
      createThreads: Boolean(host?.capabilities?.create_threads),
    },
  };
}

function requiredBoardAttributes(policy) {
  const attrs = [];
  const add = (value) => {
    const attr = String(value).trim();
    if ((attr === 'twn_citizen' || attr === 'age_18_plus') && !attrs.includes(attr)) attrs.push(attr);
  };
  if (Array.isArray(policy.required_attributes)) policy.required_attributes.forEach(add);
  if (Array.isArray(policy.required_credentials)) {
    for (const c of policy.required_credentials) {
      if (c?.type === 'NationalityCredential' && c.claims?.nationality === 'TWN') add('twn_citizen');
      else if (c?.type === 'AgeOver18Credential') add('age_18_plus');
    }
  }
  return attrs.length ? { requiredAttributes: attrs } : {};
}

export function normalizeHostedBoard(board) {
  const permissions = board?.permissions ?? {};
  const postingPolicy = board?.posting_policy ?? {};
  const accessPolicy = board?.access_policy ?? {};
  const postRequirement = accessPolicy?.post?.requirement ?? 'posting_policy';
  const readRequirementName = accessPolicy?.read?.requirement ?? 'public';
  const readRequirementDef =
    readRequirementName !== 'public' &&
    readRequirementName !== 'posting_policy' &&
    readRequirementName !== 'board_moderator'
      ? accessPolicy?.requirements?.[readRequirementName] ?? null
      : null;
  const requirement =
    postRequirement !== 'public' &&
    postRequirement !== 'posting_policy' &&
    postRequirement !== 'board_moderator'
      ? accessPolicy?.requirements?.[postRequirement] ?? null
      : null;

  return {
    // `board_id` is the host-scoped canonical sequence ID. Slugs are display
    // aliases only and must never become publication or routing identities.
    id: String(board?.board_id ?? board?.hosted_board_id ?? ''),
    legacyHostedBoardId: board?.hosted_board_id ?? '',
    slug: board?.slug ?? board?.hosted_board_id ?? '',
    title: board?.title ?? '',
    description: board?.description ?? '',
    canonicalUri: board?.canonical_board_uri ?? '',
    permissions: {
      canRead: permissions.read !== false,
      canWrite: Boolean(permissions.write),
    },
    postingPolicy: {
      minPostTier: postingPolicy.min_post_tier ?? null,
      ...requiredBoardAttributes(postingPolicy),
      // 4a placed the host's external-content opt-in inside posting_policy.
      // Mutually exclusive with min_post_tier (enforced relay-side); this flag
      // is the public-web gate for surfacing curated federated content.
      externalInclusion: postingPolicy.external_inclusion === true,
    },
    accessPolicy: {
      version: accessPolicy.version ?? 1,
      readRequirement: accessPolicy?.read?.requirement ?? 'public',
      readCredentialRequirement: readRequirementDef
        ? {
            name: readRequirementName,
            credentialType: readRequirementDef.credential_type ?? '',
            claims: Array.isArray(readRequirementDef.claims)
              ? readRequirementDef.claims
                  .filter((claim) => claim && typeof claim === 'object')
                  .map((claim) => ({
                    path: claim.path ?? '',
                    op: claim.op ?? '',
                    value: claim.value ?? '',
                  }))
              : [],
          }
        : null,
      postRequirement,
      contentVisibility: accessPolicy.content_visibility ?? 'public',
      federation: accessPolicy.federation ?? 'enabled',
      credentialRequirement: requirement
        ? {
            name: postRequirement,
            credentialType: requirement.credential_type ?? '',
            credentialConfigurationId:
              requirement.credential_configuration_id ?? null,
            trustedIssuers: Array.isArray(requirement.trusted_issuers)
              ? requirement.trusted_issuers.filter((value) => typeof value === 'string')
              : [],
            claims: Array.isArray(requirement.claims)
              ? requirement.claims
                  .filter((claim) => claim && typeof claim === 'object')
                  .filter((claim) => !isProhibitedCredentialClaim(claim.path))
                  .map((claim) => ({
                    path: claim.path ?? '',
                    op: claim.op ?? '',
                    value: claim.value ?? '',
                  }))
              : [],
            holderBindingRequired: requirement.holder_binding === 'required',
            statusRequired: requirement.status?.required === true,
          }
        : null,
    },
  };
}

function isAnonymousReadableBoard(board) {
  return (
    board?.permissions?.canRead === true &&
    board?.accessPolicy?.contentVisibility === 'public' &&
    board?.accessPolicy?.readRequirement === 'public'
  );
}

function compareThreadsNewestFirst(left, right) {
  const leftTime = Date.parse(left?.lastActivityAt ?? left?.createdAt ?? left?.updatedAt ?? '') || 0;
  const rightTime = Date.parse(right?.lastActivityAt ?? right?.createdAt ?? right?.updatedAt ?? '') || 0;
  return rightTime - leftTime || String(left?.id ?? "").localeCompare(String(right?.id ?? ""));
}

function isProhibitedCredentialClaim(path) {
  const normalized = String(path ?? '').toLowerCase().replace(/[^a-z0-9]/g, '');
  return PROHIBITED_CREDENTIAL_CLAIMS.has(normalized);
}

// Normalizes an AppView external item into a UI-ready record. External content
// is NEVER verified Elix content: it carries a fixed external_unverified tier,
// a visible origin (instance + actor), and a compliance level. We coerce the
// compliance level to the known enum (compatible/unknown) and default unknown.
export function normalizeExternalItem(item) {
  const compliance = item?.compliance_level === 'compatible' ? 'compatible' : 'unknown';

  return {
    id: item?.log_id ?? item?.op_id ?? '',
    opId: item?.op_id ?? null,
    boardId: item?.board_id ?? '',
    content: item?.content ?? '',
    createdAt: item?.created_at ?? null,
    actorUri: item?.external_actor_uri ?? '',
    instance: item?.external_instance ?? '',
    complianceLevel: compliance,
    reputationTier: item?.reputation_tier ?? 'external_unverified',
    origin: item?.origin ?? 'activitypub',
    external: true,
  };
}

export function normalizeThreadSubmission(response) {
  const publication = response?.publication ?? null;
  return {
    accepted: Boolean(response?.accepted),
    subjectDid: publication?.author_did ?? response?.subject_did ?? null,
    trustTier: response?.trust_tier ?? null,
    ...(publication
      ? {
          operationId: publication.operation_id ?? null,
          operationHash: publication.operation_hash ?? null,
          authorProofScheme: publication.author_proof?.scheme ?? null,
        }
      : {}),
  };
}

export function buildThreadsFromFeed(items) {
  const threadsById = new Map();
  const postsByThread = new Map();
  const activeReactions = new Map();

  // Board feeds are newest-first, while a state projection needs to see an
  // insert before a later update/delete. Items without a log id retain their
  // incoming order for compatibility with older AppViews.
  const orderedItems = [...items].sort((left, right) => {
    const leftLogId = Number(left?.log_id);
    const rightLogId = Number(right?.log_id);
    if (Number.isFinite(leftLogId) && Number.isFinite(rightLogId)) return leftLogId - rightLogId;
    return 0;
  });

  for (const snapshot of orderedItems) {
    const item = snapshot.publication_id ? { ...snapshot, op_type: 'insert' } : snapshot;
    if (item.entity_type === 'thread' && item.op_type === 'insert') {
      const payload = item.payload ?? {};
      threadsById.set(item.entity_id, {
        id: item.entity_id,
        title: payload.title || '',
        body: payload.body || payload.content || '',
        locked: Boolean(item.locked),
        lockReasonCode: item.lock_reason_code ?? null,
        engagementLoaded: item.engagement_loaded !== false,
        reactionCount: item.reaction_count,
        myReaction: item.my_reaction,
        publicReplyCount: item.comment_count,
        poll: normalizePoll(payload.poll),
        boardId: item.board_id || payload.boardId || payload.board_id || '',
        authorDid: item.author_did,
        sigVerified: typeof item.sig_verified === 'boolean' ? item.sig_verified : null,
        trustTier: item.trust_tier,
        authorDisplayName: normalizeAuthorDisplayName(item, payload),
        authorHandle: normalizeAuthorHandle(item, payload),
        createdAt: item.created_at,
        updatedAt: item.created_at,
        replyCount: 0,
        posts: [],
        revision: item.op_id ?? String(item.log_id ?? ''),
      });
    } else if (item.entity_type === 'thread' && item.op_type === 'update') {
      const thread = threadsById.get(item.entity_id);
      if (thread) {
        const payload = item.payload ?? {};
        if (typeof payload.title === 'string') thread.title = payload.title;
        if (typeof item.sig_verified === 'boolean') thread.sigVerified = item.sig_verified;
        thread.updatedAt = item.created_at ?? thread.updatedAt;
        thread.revision = item.op_id ?? String(item.log_id ?? thread.revision);
      }
    } else if (item.entity_type === 'thread' && item.op_type === 'delete') {
      threadsById.delete(item.entity_id);
      postsByThread.delete(item.entity_id);
    } else if (item.entity_type === 'post' && item.op_type === 'insert') {
      const payload = item.payload ?? {};
      const threadId = payload.threadId || payload.thread_id;
      if (threadId) {
        if (!postsByThread.has(threadId)) {
          postsByThread.set(threadId, []);
        }
        postsByThread.get(threadId).push({
          id: item.entity_id,
          content: payload.content || '',
          reactionCount:item.reaction_count, myReaction:item.my_reaction, engagementLoaded:item.engagement_loaded !== false,
          authorDid: item.author_did,
          sigVerified: typeof item.sig_verified === 'boolean' ? item.sig_verified : null,
          trustTier: item.trust_tier,
          authorDisplayName: normalizeAuthorDisplayName(item, payload),
          authorHandle: normalizeAuthorHandle(item, payload),
          createdAt: item.created_at,
          revision: item.op_id ?? String(item.log_id ?? ''),
          mentionDids: normalizeMentionDids(payload.mentionDids ?? payload.mention_dids),
          mentions: normalizeMentionReferences(payload.mentions, {
            allowedDids: payload.mentionDids ?? payload.mention_dids,
          }),
        });
      }
    } else if (
      item.entity_type === 'post' &&
      (item.op_type === 'update' || item.op_type === 'delete')
    ) {
      for (const posts of postsByThread.values()) {
        const index = posts.findIndex((post) => post.id === item.entity_id);
        if (index < 0) continue;
        if (item.op_type === 'delete') {
          posts.splice(index, 1);
        } else {
          const payload = item.payload ?? {};
          posts[index] = {
            ...posts[index],
            content: payload.content ?? payload.newContent ?? posts[index].content,
            updatedAt: item.created_at ?? posts[index].updatedAt,
            revision: item.op_id ?? String(item.log_id ?? posts[index].revision),
          };
        }
        break;
      }
    } else if (item.entity_type === 'reaction') {
      const payload = item.payload ?? {};
      const targetType = String(payload.targetType ?? '').toLowerCase();
      const targetId = String(payload.targetId ?? '').trim();
      if (!targetId || !['thread', 'post'].includes(targetType)) continue;

      if (item.op_type === 'delete') {
        activeReactions.delete(item.entity_id);
      } else if (item.op_type === 'insert' || item.op_type === 'update') {
        // Relay enforces one active reaction per author/target and updates keep
        // the entity id stable, so replacing this entry avoids double-counting.
        const type = payload.reactionType;
        if (!['thumbsUp', 'happy', 'sad', 'angry'].includes(type)) continue;
        activeReactions.set(item.entity_id, {
          id: item.entity_id, targetType, targetId, reactionType: type,
          authorDid: item.canonical_author_did || item.author_did,
          signingAuthorDid: item.author_did,
          authorDisplayName: normalizeAuthorDisplayName(item, payload),
          authorHandle: normalizeAuthorHandle(item, payload),
          revision: item.op_id ?? String(item.log_id ?? ''),
        });
      }
    }
  }

  const threads = [...threadsById.values()];
  for (const thread of threads) {
    const posts = postsByThread.get(thread.id) ?? [];
    posts.sort((a, b) => new Date(a.createdAt) - new Date(b.createdAt));
    thread.posts = posts;
    thread.replyCount = thread.engagementLoaded === false ? undefined : thread.publicReplyCount ?? posts.length;
    thread.lastActivityAt = [thread.createdAt, ...posts.map((post) => post.createdAt)]
      .filter(Boolean).sort((a, b) => Date.parse(b) - Date.parse(a))[0];
    thread.updatedAt = thread.lastActivityAt;
  }

  const threadById = new Map(threads.map((thread) => [thread.id, thread]));
  const postById = new Map();
  for (const thread of threads) {
    for (const post of thread.posts) postById.set(post.id, post);
  }
  for (const reaction of activeReactions.values()) {
    const target = reaction.targetType === 'thread'
      ? threadById.get(reaction.targetId)
      : postById.get(reaction.targetId);
    if (target) {
      target.reactions ??= [];
      const previous = target.reactions.findIndex((r) => r.authorDid === reaction.authorDid);
      if (previous >= 0) target.reactions.splice(previous, 1);
      target.reactions.push(reaction);
      target.likeCount = target.reactions.length;
    }
  }

  threads.sort(compareThreadsNewestFirst);

  return threads;
}

function normalizePoll(poll) {
  if (!poll || !Array.isArray(poll.options) || poll.options.length < 2) return null;
  const options = poll.options
    .filter((option) => option && typeof option.id === 'string' && typeof option.label === 'string')
    .map((option) => ({ id: option.id, label: option.label, votes: Number(option.votes ?? 0) || 0 }));
  return options.length >= 2 ? { options, closesAt: poll.closes_at ?? null } : null;
}

function normalizeAuthorHandle(item, payload = {}) {
  const value =
    item?.author_handle ??
    item?.authorHandle ??
    payload?.author_handle ??
    payload?.authorHandle ??
    payload?.handle ??
    null;
  const handle = String(value ?? '').trim();
  return handle || null;
}

function normalizeAuthorDisplayName(item, payload = {}) {
  const value =
    item?.author_display_name ??
    item?.authorDisplayName ??
    payload?.author_display_name ??
    payload?.authorDisplayName ??
    payload?.display_name ??
    payload?.displayName ??
    null;
  const displayName = String(value ?? '').trim();
  return displayName || null;
}

function boardMatchesRoute(board, routeBoardId) {
  const raw = String(routeBoardId ?? '');
  const requested = /^\d+_(.+)$/.exec(raw)?.[1] ?? raw;
  return [board?.id, board?.slug, board?.legacyHostedBoardId]
    .map((value) => String(value ?? ''))
    .includes(requested);
}
