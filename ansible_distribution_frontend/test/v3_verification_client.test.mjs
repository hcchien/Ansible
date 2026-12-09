import assert from 'node:assert/strict';

import {
  V3_BOARD_TIER_PRESETS,
  cancelV3DraftHandoff,
  completeV3OAuthVerification,
  completeV3SmsVerification,
  createV3DraftHandoff,
  formatV3TrustBadge,
  pollV3DraftHandoff,
  startV3OAuthVerification,
  startV3SmsVerification,
} from '../src/api.mjs';

function makeMockFetch(responder) {
  return async (url, init) => {
    const body = init?.body ? JSON.parse(init.body) : null;
    const result = responder({ url: String(url), method: init?.method ?? 'GET', body });
    return {
      ok: result.status >= 200 && result.status < 300,
      status: result.status,
      async json() {
        return result.json;
      },
      async text() {
        return JSON.stringify(result.json);
      },
    };
  };
}

{
  assert.equal(V3_BOARD_TIER_PRESETS.length, 3);
  assert.equal(V3_BOARD_TIER_PRESETS[1].isDefault, true);
  assert.equal(V3_BOARD_TIER_PRESETS[1].tier, 1);

  assert.equal(formatV3TrustBadge(0).verified, false);
  assert.equal(formatV3TrustBadge(1).kind, 'lv1_sms_human');
  assert.equal(formatV3TrustBadge(2).kind, 'lv2_strong_human');
}

{
  const fetchImpl = makeMockFetch(({ url, method, body }) => {
    if (url.endsWith('/api/v3/verify/oauth/start')) {
      assert.equal(body.provider, 'google');
      assert.equal(body.redirect_uri, 'https://elix.cool/oauth/callback');
      return {
        status: 201,
        json: {
          provider: 'google',
          state: 'st_oauth_1',
          authorize_url: 'https://accounts.google.com/o/oauth2/v2/auth?state=st_oauth_1',
        },
      };
    }
    if (url.endsWith('/api/v3/verify/oauth/complete')) {
      assert.equal(body.provider, 'google');
      assert.equal(body.code, 'code_abc');
      assert.equal(body.state, 'st_oauth_1');
      return { status: 200, json: { verified: true, source: 'oauth_google', account: { trust_tier: 1 } } };
    }
    if (url.endsWith('/api/v3/verify/sms/start')) {
      assert.equal(body.phone, '0912345678');
      assert.equal(body.client_integrity.platform, 'web_turnstile');
      return { status: 201, json: { challenge_id: 'sms_1', expires_at: '2026-12-09T13:00:00Z' } };
    }
    if (url.endsWith('/api/v3/verify/sms/complete')) {
      assert.equal(body.challenge_id, 'sms_1');
      assert.equal(body.code, '654321');
      return { status: 200, json: { verified: true, account: { trust_tier: 1 } } };
    }
    if (url.endsWith('/api/v3/drafts/handoff') && method === 'POST') {
      assert.equal(body.staging_disclosed, true);
      return {
        status: 201,
        json: {
          handoff_id: 'dh_1',
          status: 'pending_verification',
          qr_payload: 'elix://verify-handoff?handoff_id=dh_1&tier=2',
        },
      };
    }
    if (url.endsWith('/api/v3/drafts/handoff/dh_1') && method === 'GET') {
      return { status: 200, json: { handoff_id: 'dh_1', status: 'published', published_op_id: 'op_99' } };
    }
    if (url.endsWith('/api/v3/drafts/handoff/dh_1') && method === 'DELETE') {
      return { status: 200, json: { deleted: true } };
    }
    return { status: 404, json: { error: 'not_found' } };
  });

  const oauthStart = await startV3OAuthVerification({
    apiBaseUrl: 'https://api.elix.cool',
    provider: 'google',
    redirectUri: 'https://elix.cool/oauth/callback',
    turnstileToken: 'tok-oauth',
    fetchImpl,
  });
  assert.equal(oauthStart.state, 'st_oauth_1');

  const oauthDone = await completeV3OAuthVerification({
    apiBaseUrl: 'https://api.elix.cool',
    provider: 'google',
    code: 'code_abc',
    state: 'st_oauth_1',
    redirectUri: 'https://elix.cool/oauth/callback',
    fetchImpl,
  });
  assert.equal(oauthDone.source, 'oauth_google');
  assert.equal(oauthDone.account.trust_tier, 1);

  const start = await startV3SmsVerification({
    apiBaseUrl: 'https://api.elix.cool',
    phone: '0912345678',
    turnstileToken: 'tok-sms',
    fetchImpl,
  });
  assert.equal(start.challenge_id, 'sms_1');

  const done = await completeV3SmsVerification({
    apiBaseUrl: 'https://api.elix.cool',
    challengeId: 'sms_1',
    code: '654321',
    fetchImpl,
  });
  assert.equal(done.account.trust_tier, 1);

  await assert.rejects(
    () =>
      createV3DraftHandoff({
        apiBaseUrl: 'https://api.elix.cool',
        boardId: 'b_1',
        payload: { title: 'Draft' },
        stagingDisclosed: false,
        fetchImpl,
      }),
    /staging_disclosure_required/,
  );

  const handoff = await createV3DraftHandoff({
    apiBaseUrl: 'https://api.elix.cool',
    boardId: 'b_1',
    requiredTier: 2,
    payload: { title: 'Draft', content: 'Hello' },
    stagingDisclosed: true,
    fetchImpl,
  });
  assert.equal(handoff.handoff_id, 'dh_1');

  const polled = await pollV3DraftHandoff({
    apiBaseUrl: 'https://api.elix.cool',
    handoffId: 'dh_1',
    fetchImpl,
  });
  assert.equal(polled.status, 'published');

  const del = await cancelV3DraftHandoff({
    apiBaseUrl: 'https://api.elix.cool',
    handoffId: 'dh_1',
    fetchImpl,
  });
  assert.equal(del.deleted, true);
}

console.log('ok - V3 Phase 2 verification funnel, board presets, and cross-device QR handoff');
