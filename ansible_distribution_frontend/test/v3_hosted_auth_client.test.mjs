import assert from 'node:assert/strict';

import {
  V3_TRUST_TIERS,
  WEB_TURNSTILE_PLATFORM,
  buildTurnstileProof,
  createTurnstileIntegrityProvider,
  createV3Board,
  fetchV3BoardAuditLog,
  fetchV3BoardFeed,
  fetchV3CurrentAccount,
  fetchV3Explore,
  fetchV3Thread,
  loginV3HostedAccount,
  logoutV3Session,
  meetsV3BoardTier,
  registerV3HostedAccount,
  submitV3HostedOp,
} from '../src/api.mjs';

function makeMockFetch(responder) {
  const calls = [];
  const fetchImpl = async (url, init) => {
    calls.push({ url: String(url), init });
    const body = init?.body ? JSON.parse(init.body) : null;
    const result = responder({ url: String(url), method: init?.method ?? 'GET', body, init });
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
  return { fetchImpl, calls };
}

{
  assert.deepEqual(buildTurnstileProof(' tok-123 '), {
    platform: WEB_TURNSTILE_PLATFORM,
    token: 'tok-123',
  });
  assert.throws(() => buildTurnstileProof('   '), /turnstile_missing_token/);

  const provider = createTurnstileIntegrityProvider({
    siteKey: 'site-key-abc',
    container: {},
    turnstileApi: {
      render(_target, opts) {
        assert.equal(opts.sitekey, 'site-key-abc');
        assert.equal(opts.action, 'auth_register');
        opts.callback('turnstile-rendered-token');
      },
    },
  });
  assert.equal(provider.isAvailable(), true);
  const proof = await provider.execute('auth_register');
  assert.deepEqual(proof, {
    platform: 'web_turnstile',
    token: 'turnstile-rendered-token',
  });
}

{
  assert.equal(meetsV3BoardTier(V3_TRUST_TIERS.lv0Guest, V3_TRUST_TIERS.lv0Guest), true);
  assert.equal(meetsV3BoardTier(V3_TRUST_TIERS.lv0Guest, V3_TRUST_TIERS.lv1SmsHuman), false);
  assert.equal(meetsV3BoardTier(V3_TRUST_TIERS.lv2StrongHuman, V3_TRUST_TIERS.lv1SmsHuman), true);
}

{
  const { fetchImpl, calls } = makeMockFetch(({ url, body }) => {
    if (url.endsWith('/api/v3/auth/register')) {
      assert.equal(body.client_type, 'web');
      assert.equal(body.client_integrity.platform, 'web_turnstile');
      return {
        status: 201,
        json: {
          account: { did: 'did:elix:zabc', handle: body.handle, custody_class: 'hosted_custody', trust_tier: 0 },
          session: { session_id: 'sess-1' },
        },
      };
    }
    if (url.endsWith('/api/v3/auth/login')) {
      return { status: 200, json: { account: { did: 'did:elix:zabc', trust_tier: 1 } } };
    }
    if (url.endsWith('/api/v3/auth/me')) {
      return { status: 200, json: { account: { did: 'did:elix:zabc', trust_tier: 1 } } };
    }
    if (url.endsWith('/api/v3/ops')) {
      assert.equal(body.entity_type, 'thread');
      return { status: 202, json: { accepted: true, op_id: 'op_1', log_id: 42 } };
    }
    if (url.endsWith('/api/v3/boards')) {
      assert.equal(body.min_post_tier, 1);
      assert.equal(body.client_integrity.platform, 'web_turnstile');
      return { status: 201, json: { board: { hosted_board_id: 'b_1' }, min_trust_tier: 1 } };
    }
    if (url.endsWith('/api/v3/auth/logout')) {
      return { status: 200, json: { revoked: true } };
    }
    return { status: 404, json: { error: 'not_found' } };
  });

  const reg = await registerV3HostedAccount({
    relayBaseUrl: 'https://relay.elix.cool',
    handle: 'webuser',
    authMethod: 'passkey',
    authSubject: 'pk-1',
    turnstileToken: 'turnstile-tok',
    fetchImpl,
  });
  assert.equal(reg.account.custody_class, 'hosted_custody');
  assert.equal(calls[0].init.credentials, 'same-origin');

  await loginV3HostedAccount({
    relayBaseUrl: 'https://relay.elix.cool',
    authMethod: 'passkey',
    authSubject: 'pk-1',
    turnstileToken: 'turnstile-tok',
    fetchImpl,
  });

  const me = await fetchV3CurrentAccount({ relayBaseUrl: 'https://relay.elix.cool', fetchImpl });
  assert.equal(me.account.trust_tier, 1);

  await assert.rejects(
    () =>
      submitV3HostedOp({
        relayBaseUrl: 'https://relay.elix.cool',
        entityType: 'note',
        payload: { visibility: 'private', content: 'secret' },
        fetchImpl,
      }),
    /private_content_not_relayable/,
  );

  const op = await submitV3HostedOp({
    relayBaseUrl: 'https://relay.elix.cool',
    entityType: 'thread',
    payload: { boardId: 'b_1', title: 'Hi', content: 'World' },
    fetchImpl,
  });
  assert.equal(op.accepted, true);

  const board = await createV3Board({
    relayBaseUrl: 'https://relay.elix.cool',
    title: '台灣時事',
    turnstileToken: 'turnstile-tok',
    fetchImpl,
  });
  assert.equal(board.min_trust_tier, 1);

  const out = await logoutV3Session({ relayBaseUrl: 'https://relay.elix.cool', fetchImpl });
  assert.equal(out.revoked, true);
}

{
  const { fetchImpl } = makeMockFetch(({ url }) => {
    if (url.includes('/api/v1/explore?')) {
      assert.match(url, /sort=human_weighted/);
      assert.match(url, /min_trust_tier=1/);
      return { status: 200, json: { items: [{ entity_id: 'thr_1' }], has_more: false } };
    }
    if (url.includes('/api/v1/board-feed?')) {
      assert.match(url, /board_id=b_1/);
      return { status: 200, json: { items: [], has_more: false } };
    }
    if (url.includes('/api/v1/thread/thr_1?')) {
      assert.match(url, /min_trust_tier=2/);
      return { status: 200, json: { items: [{ entity_id: 'p_1' }], has_more: false } };
    }
    if (url.includes('/api/v1/boards/b_1/audit-log?')) {
      return { status: 200, json: { board_id: 'b_1', actions: [{ action: 'lock_thread' }] } };
    }
    return { status: 404, json: { error: 'not_found' } };
  });

  const exp = await fetchV3Explore({
    apiBaseUrl: 'https://api.elix.cool',
    sort: 'human_weighted',
    minTrustTier: 1,
    fetchImpl,
  });
  assert.equal(exp.items.length, 1);

  const bf = await fetchV3BoardFeed({
    apiBaseUrl: 'https://api.elix.cool',
    boardId: 'b_1',
    fetchImpl,
  });
  assert.deepEqual(bf.items, []);

  const th = await fetchV3Thread({
    apiBaseUrl: 'https://api.elix.cool',
    threadId: 'thr_1',
    minTrustTier: 2,
    fetchImpl,
  });
  assert.equal(th.items[0].entity_id, 'p_1');

  const audit = await fetchV3BoardAuditLog({
    apiBaseUrl: 'https://api.elix.cool',
    boardId: 'b_1',
    fetchImpl,
  });
  assert.equal(audit.actions[0].action, 'lock_thread');
}

console.log('ok - V3 hosted auth, Turnstile integrity, and server-signed ops web client');
