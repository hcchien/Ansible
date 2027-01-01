import assert from 'node:assert/strict';
import { renderPageBody } from '../src/forum_page_renderers.mjs';
import { normalizeHostedBoard } from '../src/forum_data_adapter.mjs';
import { parseRoute, routeToHash } from '../src/page_routes.mjs';
import { replyGate, safeReplyReturn } from '../src/trust_badge.mjs';
import { setCurrentLocale } from '../src/web_i18n.mjs';

setCurrentLocale('zh-Hant');
const originalFetch = globalThis.fetch;
let requests = 0;
globalThis.fetch = () => { requests++; throw new Error('unexpected request'); };

const route = parseRoute('#/boards/1/threads/t');
const boardFor = (tier, extra = {}) => normalizeHostedBoard({
  board_id: '1', hosted_board_id: 'board', title: 'Board',
  posting_policy: { ...(tier == null ? {} : { min_post_tier: tier }), ...extra },
});
const user = (level, attrs = []) => ({
  authenticated: true, authRail: 'v3_hosted', subjectDid: 'did:elix:viewer',
  v3TrustTier: level, trustTier: ['basic_web', 'sms_verified', 'verified_human'][level],
  verifiedAttributes: attrs,
  capabilities: { canReply: true },
});
function render(board, session, extra = {}, ui = {}) {
  return renderPageBody({
    route, board, thread: { id: 't', authorDid: 'did:elix:a', title: 'Thread', posts: [] },
    actions: { canReply: true }, session, ...extra,
  }, ui);
}
function gated(html, kind, hint, action) {
  assert.match(html, new RegExp('data-reply-gate="' + kind + '"'));
  const box = html.match(/<textarea[^>]*thread-reply-gated-field[^>]*>/)?.[0] ?? '';
  assert.match(box, / disabled /);
  assert.match(box, /aria-disabled="true"/);
  assert.match(box, /aria-describedby="thread-reply-gate-hint"/);
  assert.ok(box.includes('placeholder="' + hint + '"'), box);
  assert.ok(html.includes('<p id="thread-reply-gate-hint" class="visually-hidden">' + hint + '</p>'));
  assert.doesNotMatch(html, /data-reply-form|data-action="open-reply-draft"/);
  if (action) assert.ok(html.includes('>' + action + '</a>'), action);
  else assert.equal(html.includes('#/sessions?verification='), false);
}
function enabled(html) {
  assert.doesNotMatch(html, /data-reply-gate/);
  assert.match(html, /<textarea class="thread-reply-textarea"[^>]*data-reply-body/);
}
function link(html) {
  const links = [...html.matchAll(/href="([^"]+)"/g)].map(x => x[1]).filter(x => x.startsWith('#/sessions?verification='));
  const m = links.length ? [links[0], links[0]] : null;
  assert.ok(m, 'verification link');
  return m[1].replaceAll('&amp;', '&');
}

try {
  for (const tier of ['sms_verified', 1]) {
    const html = render(boardFor(tier), user(0));
    gated(html, 'lv1', '此看板需 Lv.1 帳號驗證才能回覆', '用 Google 或 GitHub 驗證');
    assert.doesNotMatch(html, /data-local-draft/);
    const dest = parseRoute(link(html));
    assert.equal(dest.params.verification, 'account');
    assert.equal(dest.params.returnTo, '#/boards/1/threads/t');
    assert.equal(routeToHash(dest), link(html));
    const account = renderPageBody({ route: dest, session: user(0) });
    assert.ok(account.includes('href="#/boards/1/threads/t">返回討論'));
    assert.match(account, /data-action="verify-oauth"/);
    // Returning with the updated session enables replies without a reload.
    enabled(render(boardFor(tier), user(1)));
    enabled(render(boardFor(tier), user(2)));
  }

  for (const level of [0, 1]) {
    const html = render(boardFor('verified_human'), user(level));
    gated(html, 'lv2', '此看板需 Lv.2 證件驗證才能回覆', '了解證件驗證');
    const dest = parseRoute(link(html));
    assert.equal(dest.params.verification, 'id');
    const explanation = renderPageBody({ route: dest, session: user(level) });
    assert.match(explanation, /data-verification-explanation="id"/);
    assert.match(explanation, /使用支援 NFC 的手機，在 Elix App 讀取晶片護照/);
    assert.equal(explanation.includes('elix://') || explanation.includes('data-action="verify-oauth"') || /data-action="[^"]*nfc/i.test(explanation), false);
    assert.match(explanation, /返回討論/);
  }
  enabled(render(boardFor('verified_human'), user(2)));
  enabled(render(boardFor(null), user(0)));
  enabled(render(boardFor('basic'), user(0)));

  const attrBoard = boardFor(null, { required_attributes: ['twn_citizen'] });
  const attrHtml = render(attrBoard, user(2));
  gated(attrHtml, 'credential', '此看板需持有 台灣國籍 才能回覆', '了解取得方式');
  assert.equal(parseRoute(link(attrHtml)).params.verification, 'credential');
  enabled(render(attrBoard, user(2, ['twn_citizen'])));

  const both = boardFor('verified_human', { required_attributes: ['age_18_plus'] });
  const bothHtml = render(both, user(1));
  gated(bothHtml, 'lv2-credential', '此看板需 Lv.2 證件驗證並持有 年滿 18 歲 才能回覆', '了解證件驗證');
  gated(render(both, user(2)), 'credential', '此看板需持有 年滿 18 歲 才能回覆', '了解取得方式');
  gated(render(both, user(1, ['age_18_plus'])), 'lv2', '此看板需 Lv.2 證件驗證才能回覆', '了解證件驗證');
  enabled(render(both, user(2, ['age_18_plus'])));

  const wallet = normalizeHostedBoard({
    board_id: '1', hosted_board_id: 'board', title: 'Members',
    access_policy: {
      version: 1, read: { requirement: 'public' }, post: { requirement: 'member' },
      requirements: { member: { credential_type: 'MembershipCredential', claims: [{ path: 'membership', op: 'equals', value: 'member' }] } },
    },
  });
  const walletHtml = render(wallet, user(2));
  gated(walletHtml, 'credential', '此看板需持有 此看板指定的憑證 才能回覆。請在 Elix App 回覆', null);
  assert.doesNotMatch(walletHtml, /MembershipCredential/);
  const walletComposer = walletHtml.slice(walletHtml.indexOf('<div class="thread-reply-composer'), walletHtml.indexOf('<section class="thread-replies"'));
  assert.ok(walletComposer.includes('data-reply-gate="credential"'));
  assert.doesNotMatch(walletComposer, /<a\s/);

  const walletLv2 = { ...wallet, postingPolicy: { minPostTier: 'verified_human' } };
  gated(render(walletLv2, user(1)), 'lv2-credential',
    '此看板需 Lv.2 證件驗證並持有 此看板指定的憑證 才能回覆。請在 Elix App 回覆', '了解證件驗證');

  const walletBoardFor = (claim) => normalizeHostedBoard({
    board_id: '1', hosted_board_id: 'board', title: 'Wallet',
    access_policy: {
      version: 1, read: { requirement: 'public' }, post: { requirement: 'member' },
      requirements: { member: { credential_type: 'Credential', claims: [claim] } },
    },
  });
  for (const [claim, attr, name] of [
    [{ path: 'nationality', op: 'equals', value: 'TWN' }, 'twn_citizen', '台灣國籍'],
    [{ path: 'age_18_plus', op: 'equals', value: true }, 'age_18_plus', '年滿 18 歲'],
  ]) {
    const b = walletBoardFor(claim);
    for (const attrs of [[], [attr]]) {
      const html = render(b, user(2, attrs));
      gated(html, 'credential', '此看板需持有 ' + name + ' 才能回覆。請在 Elix App 回覆', '了解取得方式');
      assert.equal(parseRoute(link(html)).params.verification, 'credential');
    }
  }
  // Attribute-only boards are checked against the loaded account and stay usable when held.
  enabled(render(attrBoard, user(2, ['twn_citizen'])));
  assert.doesNotMatch(render(attrBoard, user(2)), /請在 Elix App 回覆/);

  // Anonymous viewers keep the existing login link, even on gated boards.
  for (const b of [boardFor('verified_human'), boardFor('sms_verified'), both, wallet]) {
    const html = render(b, { authenticated: false });
    assert.doesNotMatch(html, /data-reply-gate/);
    assert.ok(html.includes('<a class="thread-composer-field" href="#/login">'));
    assert.match(html, /登入後回覆/);
  }

  const locked = render(boardFor('verified_human'), user(0), { thread: { id: 't', title: 'Thread', locked: true, posts: [] } });
  assert.doesNotMatch(locked, /data-reply-gate/);

  const draft = render(boardFor('sms_verified'), user(0), {}, { replyDraft: { threadId: 't', body: '<保留草稿>' } });
  assert.ok(draft.includes('&lt;保留草稿&gt;</textarea>'));
  const error = render(boardFor('sms_verified'), user(1), { error: { code: 'posting_requires_tier', message: 'Backend rejected reply' } });
  assert.match(error, /data-reply-form/);

  const content = renderPageBody({
    route: parseRoute('#/content/thread/t'), boards: [boardFor('verified_human')],
    content: { entity_type: 'thread', entity_id: 't', board_id: '1', author_did: 'did:elix:a', payload: { title: 'T', body: 'B' } },
    contentReplies: [], session: user(0),
  });
  gated(content, 'lv2', '此看板需 Lv.2 證件驗證才能回覆', '了解證件驗證');
  assert.equal(parseRoute(link(content)).params.returnTo, '#/content/thread/t');

  for (const bad of ['https://evil.example', '//evil.example', '#/login', 'javascript:alert(1)', '#/sessions']) {
    assert.equal(safeReplyReturn(bad), '');
  }
  const unsafe = renderPageBody({
    route: parseRoute('#/sessions?verification=id&return=' + encodeURIComponent('https://evil.example')),
    session: user(0),
  });
  assert.doesNotMatch(unsafe, /evil.example/);

  setCurrentLocale('en');
  gated(render(boardFor('sms_verified'), user(0)), 'lv1', 'Replying on this board requires Lv.1 Account check', 'Verify with Google or GitHub');
  gated(render(boardFor('verified_human'), user(1)), 'lv2', 'Replying on this board requires Lv.2 ID check', 'About ID check');
  gated(render(attrBoard, user(2)), 'credential', 'Replying on this board requires Taiwanese nationality', 'How to get it');
  gated(render(both, user(0)), 'lv2-credential', 'Replying on this board requires Lv.2 ID check and 18 or older', 'About ID check');
  gated(render(wallet, user(2)), 'credential',
    'Replying on this board requires the credential specified by this board. Reply in the Elix app', null);
  gated(render(walletLv2, user(0)), 'lv2-credential',
    'Replying on this board requires Lv.2 ID check and the credential specified by this board. Reply in the Elix app', 'About ID check');
  assert.equal(replyGate(both, { authenticated: false }), null);
  assert.equal(requests, 0);
} finally {
  globalThis.fetch = originalFetch;
}
console.log('ok - reply gate before typing, verification links and anonymous login');
