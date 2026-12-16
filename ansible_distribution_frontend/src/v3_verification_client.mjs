import { createRelayApiClient } from './relay_api_client.mjs';
import { buildRecaptchaProof } from './v3_client_integrity.mjs';

/**
 * V3 Phase 2 Web Verification Funnel,
 * Board Defense Presets, and Anonymous Human Trust Badges.
 */

export const V3_BOARD_TIER_PRESETS = Object.freeze([
  Object.freeze({
    tier: 0,
    minPostTier: 'basic',
    labelZh: '完全開放（Lv.0）',
    labelEn: 'Open (Lv.0)',
    descriptionZh: '訪客與所有已登入帳號皆可發言',
  }),
  Object.freeze({
    tier: 1,
    minPostTier: 'sms_verified',
    labelZh: '一般討論版（Lv.1 預設・防機器人）',
    labelEn: 'Verified Accounts (Lv.1 Default)',
    descriptionZh: '需完成 Google / GitHub 帳號匿名去重驗證（$0、10 秒，亦支援門號驗證）',
    isDefault: true,
  }),
  Object.freeze({
    tier: 2,
    minPostTier: 'verified_human',
    labelZh: '強驗證真人專區（Lv.2）',
    labelEn: 'High-Assurance Humans (Lv.2)',
    descriptionZh: '需完成晶片護照 NFC 匿名去重驗證（一證一號，支援台灣公民／18+ 屬性）',
  }),
]);

export function formatV3TrustBadge(trustTier) {
  const tier = Number.isInteger(trustTier) ? trustTier : 0;
  if (tier >= 2) {
    return {
      tier: 2,
      kind: 'lv2_strong_human',
      labelZh: 'Lv.2 強驗證真人',
      labelEn: 'Lv.2 Verified Human',
      verified: true,
    };
  }
  if (tier === 1) {
    return {
      tier: 1,
      kind: 'lv1_sms_human',
      labelZh: 'Lv.1 已驗證帳號',
      labelEn: 'Lv.1 Verified Account',
      verified: true,
    };
  }
  return {
    tier: 0,
    kind: 'lv0_guest',
    labelZh: 'Lv.0 訪客',
    labelEn: 'Lv.0 Guest',
    verified: false,
  };
}

export async function startV3OAuthVerification({
  apiBaseUrl,
  provider = 'google',
  redirectUri,
  recaptchaToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildRecaptchaProof(recaptchaToken);
  return createRelayApiClient({ relayBaseUrl: apiBaseUrl, fetchImpl }).postJson(
    '/api/v3/verify/oauth/start',
    {
      provider,
      redirect_uri: redirectUri,
      client_integrity: integrity,
    },
    { authenticated: true },
  );
}

export async function completeV3OAuthVerification({
  apiBaseUrl,
  provider = 'google',
  code,
  state,
  redirectUri,
  allowTransfer = false,
  fetchImpl = globalThis.fetch,
}) {
  return createRelayApiClient({ relayBaseUrl: apiBaseUrl, fetchImpl }).postJson(
    '/api/v3/verify/oauth/complete',
    {
      provider,
      code,
      state,
      ...(redirectUri ? { redirect_uri: redirectUri } : {}),
      allow_transfer: allowTransfer,
    },
    { authenticated: true },
  );
}

export async function startV3SmsVerification({
  apiBaseUrl,
  phone,
  recaptchaToken,
  clientIntegrity,
  fetchImpl = globalThis.fetch,
}) {
  const integrity = clientIntegrity ?? buildRecaptchaProof(recaptchaToken);
  return createRelayApiClient({ relayBaseUrl: apiBaseUrl, fetchImpl }).postJson(
    '/api/v3/verify/sms/start',
    {
      phone,
      client_integrity: integrity,
    },
    { authenticated: true },
  );
}

export async function completeV3SmsVerification({
  apiBaseUrl,
  challengeId,
  code,
  allowTransfer = false,
  fetchImpl = globalThis.fetch,
}) {
  return createRelayApiClient({ relayBaseUrl: apiBaseUrl, fetchImpl }).postJson(
    '/api/v3/verify/sms/complete',
    {
      challenge_id: challengeId,
      code,
      allow_transfer: allowTransfer,
    },
    { authenticated: true },
  );
}
