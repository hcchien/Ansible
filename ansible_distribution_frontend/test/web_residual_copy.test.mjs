import assert from 'node:assert/strict';
import { CONTRACT_FIXTURES } from '../src/contract_fixtures.mjs';
import { getCurrentLocale, setCurrentLocale, t } from '../src/web_i18n.mjs';
import { boardPostingGate, trustTierLabel } from '../src/forum_ui_text.mjs';
import { V3_BOARD_TIER_PRESETS, formatV3TrustBadge } from '../src/v3_verification_client.mjs';

const previous = getCurrentLocale();
const credential = (claims) => ({
  name: 'internal_requirement',
  credentialType: 'MembershipCredential',
  claims,
});
const taiwan = { path: 'nationality', op: 'equals', value: 'TWN' };
const age = { path: 'age_18_plus', op: 'equals', value: true };
const session = { authenticated: true, trustTier: 'basic_web' };
const gate = (minPostTier, credentialRequirement = null, who = session) =>
  boardPostingGate({ postingPolicy: { minPostTier }, accessPolicy: { credentialRequirement } }, who);

try {
  for (const [locale, expected] of [
    ['zh-Hant', {
      lv2: '回覆與發文需 Lv.2 證件驗證',
      label: 'Lv.2 證件驗證',
      blocked: '你目前是 Lv.0 基本帳號。這裡需要：Lv.2 證件驗證。',
      lv1Blocked: '你目前是 Lv.0 基本帳號。這裡需要：Lv.1 帳號驗證。',
      taiwan: '發文需持有台灣國籍',
      both: '發文需持有台灣國籍、年滿 18 歲',
      unknown: '發文需持有此看板指定的憑證',
      combined1: '發文需 Lv.1 帳號驗證，且需持有台灣國籍',
      combined2: '發文需 Lv.2 證件驗證，且需持有台灣國籍',
      unknownBlocked: '發文需持有此看板指定的憑證。你已寫的內容會保留。',
    }],
    ['en', {
      lv2: 'Reply & post: Lv.2 ID check required',
      label: 'Lv.2 ID check',
      blocked: 'You currently have Lv.0 Basic account. This board requires: Lv.2 ID check.',
      lv1Blocked: 'You currently have Lv.0 Basic account. This board requires: Lv.1 Account check.',
      taiwan: 'Posting requires Taiwanese nationality',
      both: 'Posting requires Taiwanese nationality, 18 or older',
      unknown: 'Posting requires the credential specified by this board',
      combined1: 'Posting requires Lv.1 account check and Taiwanese nationality',
      combined2: 'Posting requires Lv.2 ID check and Taiwanese nationality',
      unknownBlocked: 'Posting requires the credential specified by this board. What you wrote will be kept.',
    }],
  ]) {
    setCurrentLocale(locale);
    assert.equal(t('board.gateBadge'), expected.lv2);
    assert.equal(gate('verified_human').description, expected.lv2);
    assert.equal(gate('verified_human').blockedMessage, expected.blocked);
    assert.equal(gate('sms_verified').blockedMessage, expected.lv1Blocked);
    for (const key of ['account.tier2', 'thread.tier2', 'trust.verifiedHuman', 'board.credentialFallback']) {
      assert.equal(t(key), expected.label, locale + ' ' + key);
    }
    assert.equal(trustTierLabel('verified_human'), expected.label);
    assert.equal(t('board.credentialGateBadge', { credential: t('board.credentialName.taiwan') }), expected.taiwan);

    const credentialOnly = gate(null, credential([taiwan]));
    assert.equal(credentialOnly.description, expected.taiwan);
    assert.equal(credentialOnly.credentialMessage, expected.taiwan);
    assert.equal(gate(null, credential([taiwan, age])).description, expected.both);
    assert.equal(gate('sms_verified', credential([taiwan])).description, expected.combined1);
    assert.equal(gate('verified_human', credential([taiwan])).description, expected.combined2);

    for (const claims of [[], [{ path: 'membership', op: 'equals', value: 'member' }],
      [taiwan, { path: 'membership', op: 'equals', value: 'member' }]]) {
      const unknown = gate(null, credential(claims));
      assert.equal(unknown.description, expected.unknown);
      assert.equal(unknown.blockedMessage, expected.unknownBlocked);
      assert.doesNotMatch(unknown.description + unknown.blockedMessage,
        /internal_requirement|MembershipCredential|membership|Lv\.2|\{credential\}/);
    }
  }
} finally {
  setCurrentLocale(previous);
}

assert.equal(V3_BOARD_TIER_PRESETS[2].labelZh, '回覆與發文需 Lv.2 證件驗證');
assert.equal(V3_BOARD_TIER_PRESETS[2].labelEn, 'Reply & post: Lv.2 ID check required');
assert.equal(V3_BOARD_TIER_PRESETS[2].minPostTier, 'verified_human');
assert.equal(formatV3TrustBadge(2).labelZh, 'Lv.2 證件驗證');
assert.equal(formatV3TrustBadge(2).labelEn, 'Lv.2 ID check');
assert.equal(V3_BOARD_TIER_PRESETS[1].labelZh, '一般討論版（預設）・回覆與發文需 Lv.1 帳號驗證');
assert.equal(V3_BOARD_TIER_PRESETS[1].labelEn, 'General discussion (default) · Replying and posting require Lv.1 Account check');
assert.equal(V3_BOARD_TIER_PRESETS[2].descriptionZh, '證件驗證專區（回覆與發文需 Lv.2 證件驗證）');
assert.equal(V3_BOARD_TIER_PRESETS[2].descriptionEn, 'ID-verified board (Lv.2 ID check required to reply and post)');
assert.equal(CONTRACT_FIXTURES.forum.gatedBoard.title, 'ID-verified board');
assert.equal(CONTRACT_FIXTURES.forum.gatedBoard.description, 'Lv.2 ID check required to post');
assert.equal(t('board.lv1GateRequirement', {}, 'zh-Hant'), '一般討論版：回覆與發文需 Lv.1 帳號驗證，可用 Google 或 GitHub 完成。');
assert.equal(t('board.lv1GateRequirement', {}, 'en'), 'General discussion: Replying and posting require Lv.1 Account check, available with Google or GitHub.');
assert.equal(gate('sms_verified').description,
  getCurrentLocale() === 'en'
    ? 'General discussion: Replying and posting require Lv.1 Account check, available with Google or GitHub.'
    : '一般討論版：回覆與發文需 Lv.1 帳號驗證，可用 Google 或 GitHub 完成。');
assert.equal(V3_BOARD_TIER_PRESETS[1].descriptionZh, '回覆與發文需 Lv.1 帳號驗證');
assert.equal(V3_BOARD_TIER_PRESETS[1].descriptionEn, 'Replying and posting require Lv.1 Account check');
console.log('ok - residual verification and board requirement copy');
