import assert from 'node:assert/strict';

import {
  describeError,
  formatExpiry,
  formatScope,
  shortIdentity,
  trustTierLabel,
} from '../src/forum_ui_text.mjs';
import { ERROR_TYPES, normalizeFrontendError } from '../src/error_taxonomy.mjs';
import { RelayApiError } from '../src/relay_api_client.mjs';

assert.equal(shortIdentity(null), '匿名');
assert.equal(shortIdentity('did:plc:fixtureabcdef'), 'did:plc...abcdef');
assert.equal(trustTierLabel('self_custody_did'), '自持有 DID');
assert.equal(trustTierLabel('anonymous'), '匿名訪客');
assert.equal(trustTierLabel('sms_verified'), 'Lv.1 帳號驗證');
assert.equal(trustTierLabel('verified_human'), 'Lv.2 證件驗證');
assert.equal(formatScope('forum:post'), '發布討論串');
assert.equal(formatScope('identity:display'), '顯示身分');
assert.equal(formatExpiry('2026-05-12T01:00:00Z'), '2026-05-12 01:00 UTC');

assert.deepEqual(
  describeError({
    type: ERROR_TYPES.missingScope,
    detail: { requiredScope: 'forum:post' },
  }),
  {
    tone: 'warning',
    title: '需要登入',
    message: '這個動作需要「發布討論串」權限。',
  },
);

assert.deepEqual(
  describeError({ type: ERROR_TYPES.missingScope }),
  {
    tone: 'warning',
    title: '需要登入',
    message: '這個動作需要登入帳號權限。',
  },
);

assert.deepEqual(
  describeError({
    type: ERROR_TYPES.postingRequiresTier,
    detail: { requiredTier: 'verified_human', currentTier: 'basic' },
  }),
  {
    tone: 'warning',
    title: '需要符合看板的發言條件',
    message: '這個看板需要「Lv.2 證件驗證」資格才能發文；請先完成匿名真人驗證後再試一次。',
  },
);

assert.deepEqual(
  describeError({ type: ERROR_TYPES.postingRequiresTier }),
  {
    tone: 'warning',
    title: '需要符合看板的發言條件',
    message: '這個看板需要「Lv.2 證件驗證」資格才能發文；請先完成匿名真人驗證後再試一次。',
  },
);

assert.deepEqual(
  describeError({ type: ERROR_TYPES.unauthenticated }),
  {
    tone: 'danger',
    title: '工作階段已失效',
    message: '目前登入狀態已過期，請重新登入後再繼續。',
  },
);

console.log('ok - forum UI text helpers');

for (const reason of ['integrity_verifier_unavailable', 'recaptcha_verification_failed']) {
  const error = normalizeFrontendError(new RelayApiError('client_integrity_failed', {
    code: 'client_integrity_failed', status: reason === 'integrity_verifier_unavailable' ? 503 : 403,
    body: { reason_code: reason },
  }));
  assert.equal(error.detail.reason_code, reason);
  assert.match(describeError(error).message, reason === 'integrity_verifier_unavailable' ? /尚未設定安全驗證/ : /安全驗證未完成/);
}
