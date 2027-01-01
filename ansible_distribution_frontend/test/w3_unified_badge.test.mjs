import assert from 'node:assert/strict';
import { trustLevel, renderTrustBadge, renderOwnTrustLevel, boardRequirementLabels } from '../src/trust_badge.mjs';
import { contentInfoState, renderContentInfo } from '../src/content_info.mjs';
import { setCurrentLocale } from '../src/web_i18n.mjs';

setCurrentLocale('zh-Hant');

// Level mapping
assert.equal(trustLevel({ trust_tier: 2 }), 2);
assert.equal(trustLevel({ reputation_tier: 'verified_human' }), 2);
assert.equal(trustLevel({ reputation_tier: 'sms_verified' }), 1);
assert.equal(trustLevel({ reputation_tier: 'basic' }), 0);
assert.equal(trustLevel({ trust_tier: 0 }), 0);
assert.equal(trustLevel({}), null);
assert.equal(trustLevel({ reputation_tier: 'external_unverified' }), null);
assert.equal(trustLevel(null), null);

// Lv.0 hidden on content surfaces, shown on other people's public profile
for (const surface of ['feedCard', 'reply', 'originalPost', 'profilePost', 'deliberation']) {
  assert.equal(renderTrustBadge({ level: 0, surface }), '', surface);
}
assert.match(renderTrustBadge({ level: 0, surface: 'publicProfile' }), /Lv\.0 基本帳號/);
assert.equal(renderTrustBadge({ level: 0, surface: 'publicProfile', anonymous: true }), '');
assert.match(renderTrustBadge({ level: 1 }), /Lv\.1 帳號驗證/);
assert.match(renderTrustBadge({ level: 2 }), /Lv\.2 證件驗證/);
assert.equal(renderTrustBadge({ level: null }), '');
assert.doesNotMatch(renderTrustBadge({ level: 2 }), /PK|SIGNED|簽章/);
assert.match(renderOwnTrustLevel(0), /Lv\.0 基本帳號/);

// Content info states
assert.equal(contentInfoState({ sigVerified: true }), 'verified');
assert.equal(contentInfoState({ sigVerified: false }), null);
assert.equal(contentInfoState({ sigVerified: null }), null);
assert.equal(contentInfoState({}), null);
assert.equal(contentInfoState({ sigVerified: true, isExternal: true }), 'external');
const verified = renderContentInfo({ contentId: 'p1', sigVerified: true });
assert.match(verified, /內容自發布後未被更改（由 Elix 伺服器驗證）/);
assert.match(verified, /data-content-info="p1"/);
assert.match(verified, /data-signature-state="verified"/);
for (const sigVerified of [false, null, undefined]) {
  const missing = renderContentInfo({ contentId: 'p2', sigVerified });
  assert.match(missing, /class="content-info"/);
  assert.match(missing, /內容資訊/);
  assert.doesNotMatch(missing, /content-info-result|data-signature-state|未提供完整性|內容自發布後未被更改|來自外部來源|失敗|遭竄改|無效/);
}
const ext = renderContentInfo({ contentId: 'p3', isExternal: true });
assert.match(ext, /來自外部來源，Elix 未提供完整性檢查/);
assert.match(ext, /data-signature-state="external"/);

// Board requirements: read and post stated separately
const publicBoard = boardRequirementLabels({ accessPolicy: { readRequirement: 'public', postRequirement: 'posting_policy' } });
assert.equal(publicBoard.read, '公開閱讀');
assert.equal(publicBoard.post, '回覆與發文：登入即可');
assert.equal(boardRequirementLabels({ postingPolicy: { minPostTier: 'verified_human' } }).post, '回覆與發文需 Lv.2 證件驗證');
assert.equal(boardRequirementLabels({ postingPolicy: { minPostTier: 'sms_verified' } }).post, '回覆與發文需 Lv.1 帳號驗證');

// Credential board without min_post_tier is not described as Lv.2 and names the credential
const cred = boardRequirementLabels({
  accessPolicy: { readRequirement: 'public', postRequirement: 'credential', credentialRequirement: { claims: [{ op: 'equals', path: 'nationality', value: 'TWN' }] } },
});
assert.equal(cred.post, '回覆與發文需持有 台灣國籍');
assert.doesNotMatch(cred.post, /Lv\.2/);
const credTier = boardRequirementLabels({
  postingPolicy: { minPostTier: 'verified_human' },
  accessPolicy: { readRequirement: 'public', postRequirement: 'credential', credentialRequirement: { credentialType: 'AgeOver18Credential' } },
});
assert.equal(credTier.post, '回覆與發文需 Lv.2，且需持有 年滿 18 歲');
const credUnknown = boardRequirementLabels({ accessPolicy: { postRequirement: 'credential', credentialRequirement: { claims: [{ op: 'equals', path: 'secret_id', value: 'x' }] } } });
assert.doesNotMatch(credUnknown.post, /secret_id/);
assert.equal(boardRequirementLabels({ missing: true }).read, '暫時無法確認閱讀條件');

setCurrentLocale('en');
assert.match(renderTrustBadge({ level: 2 }), /Lv\.2 ID check/);
assert.equal(boardRequirementLabels({ postingPolicy: { minPostTier: 'verified_human' } }).post, 'Reply & post: Lv.2 ID check required');
console.log('ok - w3 unified trust badge');
