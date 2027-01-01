import { createRelayApiClient } from './relay_api_client.mjs';

// The AppView is a separate read service from the relay. External (federated)
// content is curated, never-verified, and surfaced ONLY through this explicit
// query path — it never rides the relay's verified read contract.
//
// The browser reaches the AppView through the frontend server's same-origin
// `/appview/*` proxy (see server.mjs APPVIEW_URL). Anonymous + public: no
// session cookie is sent. A failure here must NEVER take a board page down,
// so callers wrap this in failure-tolerant code (see forum_data_adapter).
//
// Contract (committed in the AppView):
//   GET /appview/api/v1/boards/:board_id/external?cursor=&limit=
//   -> { items: [{ log_id, op_id, board_id, content, created_at,
//                  external_actor_uri, external_instance, compliance_level,
//                  reputation_tier: "external_unverified", external: true,
//                  origin: "activitypub" }],
//        next_cursor, has_more }
export async function fetchBoardExternalContent({
  appViewBaseUrl,
  fetchImpl,
  boardId,
  cursor = null,
  limit = null,
}) {
  const query = new URLSearchParams();
  if (cursor != null && cursor !== '') {
    query.set('cursor', String(cursor));
  }
  if (limit != null && limit !== '') {
    query.set('limit', String(limit));
  }
  const suffix = query.toString() ? `?${query.toString()}` : '';

  return createRelayApiClient({ relayBaseUrl: appViewBaseUrl, fetchImpl }).getJson(
    `/api/v1/boards/${encodeURIComponent(boardId)}/external${suffix}`,
  );
}

export async function fetchBoardFeed({
  appViewBaseUrl,
  fetchImpl = globalThis.fetch,
  boardId,
  viewerDid = null,
  includeEngagement = true,
  contentOnly = false,
  rootsOnly = false,
  cursor = null,
  limit = null,
}) {
  const query = new URLSearchParams();
  if (!includeEngagement) query.set('include_engagement', 'false');
  if (contentOnly) query.set('content_only', 'true');
  if (rootsOnly) query.set('roots_only', 'true');
  query.set('board_id', String(boardId));
  if (viewerDid) query.set('viewer', viewerDid);
  if (cursor != null && cursor !== '') {
    query.set('cursor', String(cursor));
  }
  if (limit != null && limit !== '') {
    query.set('limit', String(limit));
  }
  const suffix = query.toString() ? `?${query.toString()}` : '';

  return createRelayApiClient({ relayBaseUrl: appViewBaseUrl, fetchImpl }).getJson(
    `/api/v1/board-feed${suffix}`,
  );
}

export async function fetchThreadFeed({
  appViewBaseUrl,
  fetchImpl = globalThis.fetch,
  threadId,
  minTrustTier = 0,
  includeEngagement = true,
  contentOnly = false,
  cursor = null,
  limit = null,
}) {
  const query = new URLSearchParams();
  if (minTrustTier === 2) query.set('min_trust_tier', '2');
  if (!includeEngagement) query.set('include_engagement', 'false');
  if (contentOnly) query.set('content_only', 'true');
  if (cursor != null && cursor !== '') {
    query.set('cursor', String(cursor));
  }
  if (limit != null && limit !== '') {
    query.set('limit', String(limit));
  }
  const suffix = query.toString() ? `?${query.toString()}` : '';

  return createRelayApiClient({ relayBaseUrl: appViewBaseUrl, fetchImpl }).getJson(
    `/api/v1/thread/${encodeURIComponent(threadId)}${suffix}`,
  );
}

export async function fetchCommunityNotes({
  appViewBaseUrl,
  fetchImpl = globalThis.fetch,
  targetRef,
  limit = 20,
}) {
  const query = new URLSearchParams({
    target_ref: String(targetRef),
    limit: String(limit),
  });
  return createRelayApiClient({ relayBaseUrl: appViewBaseUrl, fetchImpl }).getJson(
    `/api/v1/context-notes?${query.toString()}`,
  );
}

// V3 public account with optional signed, public profile presentation fields.
// The DID remains the stable identifier;
// these presentation fields never participate in browser authorization.
export async function fetchPublicProfile({
  appViewBaseUrl,
  fetchImpl = globalThis.fetch,
  did,
}) {
  return createRelayApiClient({ relayBaseUrl: appViewBaseUrl, fetchImpl }).getJson(
    `/api/v1/profiles/${encodeURIComponent(did)}`,
  );
}

// V3 account search for Discover and mention pickers. The DID is the
// routing identity; handle and display_name remain presentation fields.
export async function searchActors({
  appViewBaseUrl,
  fetchImpl = globalThis.fetch,
  query,
  limit = 10,
}) {
  const normalized = String(query ?? '').trim().replace(/^@/, '');
  if (!normalized) return { items: [] };
  const params = new URLSearchParams({ q: normalized, limit: String(limit) });
  return createRelayApiClient({ relayBaseUrl: appViewBaseUrl, fetchImpl }).getJson(
    `/api/v1/search/actors?${params.toString()}`,
  );
}

export async function fetchAuthorTimeline({
  appViewBaseUrl,
  fetchImpl = globalThis.fetch,
  did,
  includeEngagement = true,
  cursor = null,
  limit = 100,
}) {
  return createRelayApiClient({ relayBaseUrl: appViewBaseUrl, fetchImpl }).postJson(
    '/api/v1/timeline',
    {
      dids: [did],
      ...(!includeEngagement ? {include_engagement:false} : {}),
      ...(cursor == null || cursor === '' ? {} : { cursor }),
      limit,
    },
  );
}

export async function searchPublicContent({ appViewBaseUrl, fetchImpl = globalThis.fetch, query = '', limit = 30, viewerDid = null, includeEngagement = true }) {
  const params = new URLSearchParams({ limit: String(limit) });
  if (!includeEngagement) params.set('include_engagement', 'false');
  if (viewerDid) params.set('viewer', viewerDid);
  if (query) params.set('q', query);
  const result = await createRelayApiClient({relayBaseUrl: appViewBaseUrl, fetchImpl}).getJson(`/api/v1/${query ? 'search' : 'explore'}?${params}`);
  return { ...result, items: query ? result.posts ?? [] : result.items ?? [] };
}

// Same public read contract and defaults as the native V3 timeline client.
export async function fetchTimelineFeed({ appViewBaseUrl, fetchImpl = globalThis.fetch,
  readerDid = null, guestHome = false, authenticatedHome = false, viewerDid = null, includeEngagement = true, cursor = null, sort = 'chronological', minTrustTier = 0, limit = 50, signal }) {
  const params = new URLSearchParams({limit: String(limit)});
  if (!includeEngagement) params.set('include_engagement', 'false');
  if (guestHome && !readerDid && !authenticatedHome) params.set('scope', 'boards');
  if (readerDid) params.set('reader', readerDid);
  if (viewerDid && !readerDid) params.set('viewer', viewerDid);
  if (cursor != null && cursor !== '') params.set('cursor', String(cursor));
  if (sort === 'human_weighted') params.set('sort', sort);
  if (minTrustTier === 2) params.set('min_trust_tier', '2');
  return createRelayApiClient({relayBaseUrl: appViewBaseUrl, fetchImpl}).getJson(
    `/api/${authenticatedHome ? 'v3/home' : `v1/${readerDid ? 'home' : 'explore'}`}?${params}`, {authenticated: authenticatedHome, ...(signal ? {signal} : {})});
}

export async function fetchEngagement({appViewBaseUrl, fetchImpl = globalThis.fetch, targets, viewerDid = null}) {
  if (!targets.length) return {items: []};
  if (targets.length > 100) throw new RangeError('engagement_batch_too_large');
  return createRelayApiClient({relayBaseUrl: appViewBaseUrl, fetchImpl}).postJson(
    '/api/v1/engagement', {targets, ...(viewerDid ? {viewer: viewerDid} : {})},
    {signal: AbortSignal.timeout(15000)});
}
