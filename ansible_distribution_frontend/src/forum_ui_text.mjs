import { REPORT_REASON_CODES } from './moderation_model.mjs';
import { TRUST_TIERS, meetsMinPostTier } from './web_session_client.mjs';
import { ERROR_TYPES } from './error_taxonomy.mjs';
import { getCurrentLocale, resolveLocale, t } from './web_i18n.mjs';

const SCOPE_LABEL_KEYS = Object.freeze({
  'forum:read': 'scope.forum.read',
  'forum:post': 'scope.forum.post',
  'forum:reply': 'scope.forum.reply',
  'forum:edit': 'scope.forum.edit',
  'forum:delete': 'scope.forum.delete',
  'forum:react': 'scope.forum.react',
  'forum:moderate': 'scope.forum.moderate',
  'identity:display': 'scope.identity.display',
  'session:revoke': 'scope.session.revoke',
});

const TRUST_TIER_LABELS = Object.freeze({
  anonymous: 'trust.anonymous',
  basic_web: 'trust.basicWeb',
  sms_verified: 'trust.smsVerified',
  web_passkey: 'trust.webPasskey',
  self_custody_did: 'trust.selfCustodyDid',
  verified_human: 'trust.verifiedHuman',
});

// Localized labels for the relay report-reason enum. The codes themselves are
// the relay contract; only the labels are frontend concerns.
const REASON_CODE_LABELS = Object.freeze({
  spam: 'reason.spam',
  harassment: 'reason.harassment',
  illegal_content: 'reason.illegalContent',
  off_topic: 'reason.offTopic',
  impersonation: 'reason.impersonation',
  suspected_misinformation: 'reason.suspectedMisinformation',
  suspected_automated_or_ai_account: 'reason.suspectedAutomatedOrAiAccount',
  other: 'reason.other',
});

const MODERATION_ACTION_LABELS = Object.freeze({
  dismiss_report: 'moderation.action.dismissReport',
  remove_post_from_board: 'moderation.action.removePostFromBoard',
  lock_thread: 'moderation.action.lockThread',
  unlock_thread: 'moderation.action.unlockThread',
  hide_context_note: 'moderation.action.hideContextNote',
});

const TARGET_KIND_LABELS = Object.freeze({
  post: 'moderation.target.post',
  thread: 'moderation.target.thread',
  context_note: 'moderation.target.contextNote',
});

export function shortIdentity(value) {
  if (!value) return t('common.anonymous');
  if (value.length <= 16) return value;
  return `${value.slice(0, 7)}...${value.slice(-6)}`;
}

export function trustTierLabel(value) {
  const key = TRUST_TIER_LABELS[value];
  return key ? t(key) : value ?? t('common.anonymous');
}

export function formatScope(scope) {
  const key = SCOPE_LABEL_KEYS[scope];
  return key ? t(key) : scope;
}

export function reasonCodeLabel(reasonCode) {
  const key = Object.hasOwn(REASON_CODE_LABELS, reasonCode) ? REASON_CODE_LABELS[reasonCode] : null;
  if (key) return t(key);
  return reasonCode ? t('report.u3.moderation.unknown') : '';
}

export function publicReasonLabel(code) {
  return reasonCodeLabel(!code || REPORT_REASON_CODES.includes(code) ? code : 'other');
}

export function moderationActionLabel(action) {
  const key = MODERATION_ACTION_LABELS[action];
  return key ? t(key) : action ?? '';
}

export function targetKindLabel(targetKind) {
  const key = TARGET_KIND_LABELS[targetKind];
  return key ? t(key) : targetKind ?? '';
}

export function formatExpiry(value) {
  if (!value) return t('common.noExpiry');
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return date.toISOString().replace('T', ' ').slice(0, 16) + ' UTC';
}

export function describeError(error) {
  if (!error) return null;

  const authCode = error.detail?.reason_code ?? error.code ?? error.message;
  const oauthMessages = {
    oauth_provider_unconfigured: 'account.oauthUnavailable',
    oauth_cancelled: 'account.oauthCancelled',
    oauth_state_invalid: 'account.oauthRetry',
    oauth_state_expired: 'account.oauthRetry',
    oauth_account_changed: 'account.oauthAccountChanged',
    oauth_storage_unavailable: 'account.oauthRetry',
    oauth_invalid_response: 'account.oauthRetry',
    oauth_exchange_failed: 'account.oauthRetry',
    oauth_email_not_verified: 'account.oauthEmailUnverified',
    oauth_account_too_new: 'account.oauthAccountTooNew',
    nullifier_already_bound: 'account.oauthAlreadyBound',
  };
  if (oauthMessages[authCode]) {
    return { tone: 'warning', title: t('account.oauthError'), message: t(oauthMessages[authCode]) };
  }
  if (authCode === 'recaptcha_site_key_unconfigured' || authCode === 'integrity_verifier_unavailable') {
    return { tone: 'warning', title: t('error.forum.title'), message: t('login.v3.unconfigured') };
  }
  if (String(authCode).startsWith('recaptcha_')) {
    return { tone: 'warning', title: t('error.forum.title'), message: t('login.v3.verificationFailed') };
  }
  if (['passkey_creation_cancelled', 'passkey_assertion_cancelled', 'NotAllowedError'].includes(authCode)) {
    return { tone: 'warning', title: t('error.forum.title'), message: t('login.v3.passkeyCancelled') };
  }

  if (['passkey_not_enrolled', 'credential_reenrollment_required'].includes(error.code)) {
    return {tone: 'warning', title: t('error.passkeyRenewal.title'), message: t('error.passkeyRenewal.message')};
  }

  if (error.type === ERROR_TYPES.missingScope) {
    const requiredScope = error.detail?.requiredScope;
    const message = requiredScope
      ? t('error.signInRequired.scopeMessage', { scope: formatScope(requiredScope) })
      : t('error.signInRequired.genericMessage');

    return {
      tone: 'warning',
      title: t('error.signInRequired.title'),
      message,
    };
  }

  if (error.type === ERROR_TYPES.postingRequiresTier) {
    const requiredTier = error.detail?.requiredTier ?? 'verified_human';

    return {
      tone: 'warning',
      title: t('error.postingRequiresTier.title'),
      message: t('error.postingRequiresTier.message', {
        tier: trustTierLabel(requiredTier),
      }),
    };
  }

  if (error.type === ERROR_TYPES.passkeyUnknown) {
    return { tone: 'warning', title: t('error.passkeyUnknown.title'), message: t('error.passkeyUnknown.message') };
  }
  if (error.type === ERROR_TYPES.passkeyRejected) {
    return { tone: 'warning', title: t('error.passkeyRejected.title'), message: t('error.passkeyRejected.message') };
  }
  if (error.type === ERROR_TYPES.challengeExpired) {
    return { tone: 'warning', title: t('error.challengeExpired.title'), message: t('error.challengeExpired.message') };
  }
  if ([ERROR_TYPES.unauthenticated, ERROR_TYPES.sessionExpired].includes(error.type)) {
    return {
      tone: 'danger',
      title: t('error.sessionUnavailable.title'),
      message: t('error.sessionUnavailable.message'),
    };
  }

  if (error.type === ERROR_TYPES.notFound) {
    return {
      tone: 'danger',
      title: t('error.notFound.title'),
      message: t('error.notFound.message'),
    };
  }

  if (error.type === ERROR_TYPES.rateLimited) {
    return {
      tone: 'warning',
      title: t('error.rateLimited.title'),
      message: t('error.rateLimited.message'),
    };
  }

  if (error.type === ERROR_TYPES.notBoardModerator) {
    return {
      tone: 'warning',
      title: t('error.notBoardModerator.title'),
      message: t('error.notBoardModerator.message'),
    };
  }

  if (error.type === ERROR_TYPES.threadLocked) {
    return {
      tone: 'warning',
      title: t('error.threadLocked.title'),
      message: t('error.threadLocked.message', {
        reason: publicReasonLabel(error.detail?.reasonCode ?? ''),
      }),
    };
  }

  if (
    error.type === ERROR_TYPES.invalidRequest &&
    ['invalid_reason_code', 'note_required', 'unknown_target'].includes(error.code)
  ) {
    return {
      tone: 'warning',
      title: t('error.invalidReport.title'),
      message:
        error.code === 'note_required'
          ? t('error.noteRequired.message')
          : error.code === 'unknown_target'
            ? t('error.unknownTarget.message')
            : t('error.invalidReport.message'),
    };
  }

  return {
    tone: 'danger',
    title: t('error.forum.title'),
    message: error.message || t('error.forum.message'),
  };
}

function boardCredentialName(credential) {
  const claims = Array.isArray(credential?.claims) ? credential.claims : [];
  const names = [];
  for (const claim of claims) {
    let key = null;
    if (claim?.op === 'equals') {
      if ((claim.path === 'nationality' && claim.value === 'TWN') ||
          (claim.path === 'twn_citizen' && claim.value === true)) {
        key = 'board.credentialName.taiwan';
      } else if (claim.path === 'age_18_plus' && claim.value === true) {
        key = 'board.credentialName.age18';
      }
    }
    // Never expose internal credential identifiers or omit an unknown condition.
    if (!key) return t('board.credentialName.unknown');
    const name = t(key);
    if (!names.includes(name)) names.push(name);
  }
  if (names.length === 0) {
    return credential?.credentialType === 'AgeOver18Credential'
      ? t('board.credentialName.age18')
      : t('board.credentialName.unknown');
  }
  return names.join(resolveLocale(getCurrentLocale()) === 'zh-Hant' ? '、' : ', ');
}

function postingConditionTierLabel(value, current = false) {
  if (value === TRUST_TIERS.verifiedHuman) return t('account.tier2');
  if (current && value === TRUST_TIERS.basicWeb) return t('account.tier0');
  return trustTierLabel(value);
}

// Both the page and the shell must apply board policy in addition to session scopes.
export function boardPostingGate(board, session) {
  const minPostTier = board?.postingPolicy?.minPostTier ?? null;
  const credential = board?.accessPolicy?.credentialRequirement ?? null;
  const credentialGated = Boolean(credential);
  const lv1Gated = minPostTier === TRUST_TIERS.smsVerified;
  const lv2Gated = minPostTier === TRUST_TIERS.verifiedHuman || credentialGated;
  const gated = lv1Gated || lv2Gated;
  const trustTier = session?.trustTier ?? TRUST_TIERS.anonymous;
  const effectiveMinTier = lv2Gated
    ? TRUST_TIERS.verifiedHuman
    : lv1Gated
      ? TRUST_TIERS.smsVerified
      : minPostTier;

  const credentialName = credentialGated ? boardCredentialName(credential) : null;
  const suffix = lv1Gated
    ? 'Lv1'
    : minPostTier === TRUST_TIERS.verifiedHuman
      ? 'Lv2'
      : '';
  const credentialText = (key) => t(key, { credential: credentialName });
  const credentialMessage = credentialGated
    ? credentialText(suffix ? 'board.credential' + suffix : 'board.credentialRequirement')
    : null;

  return {
    gated,
    kind: credentialGated ? 'credential' : lv1Gated ? 'lv1' : 'tier',
    tierLevel: lv2Gated ? 2 : lv1Gated ? 1 : 0,
    requiredTier: effectiveMinTier,
    credential,
    credentialMessage,
    blockedMessage: credentialGated
      ? credentialText('board.credentialBlocked' + (suffix || 'Message'))
      : t('board.gateBlockedMessage', {
          current: postingConditionTierLabel(trustTier, true),
          required: postingConditionTierLabel(effectiveMinTier),
        }),
    description: credentialGated
      ? credentialMessage
      : lv1Gated
        ? t('board.lv1GateRequirement')
        : t('board.gateRequirement', { tier: trustTierLabel(effectiveMinTier) }),
    blocked:
      Boolean(session?.authenticated) &&
      (credentialGated || (gated && !meetsMinPostTier(trustTier, effectiveMinTier))),
  };
}
