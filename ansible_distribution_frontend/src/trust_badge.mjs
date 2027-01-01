import { escapeHtml } from './forum_shell_renderer.mjs';
import { getCurrentLocale, t } from './web_i18n.mjs';

// I1 trust badge. Semantics follow UX U1: the badge only says which check an
// account completed. It never carries signature information.

const REPUTATION_LEVELS = Object.freeze({
  verified_human: 2,
  unique_human: 2,
  sms_verified: 1,
  humanity_limited: 1,
  basic: 0,
});

function normalizeLevel(value) {
  if (value === 0 || value === 1 || value === 2) return value;
  if (typeof value === 'string') {
    const text = value.trim();
    if (text === '0' || text === '1' || text === '2') return Number(text);
    if (Object.hasOwn(REPUTATION_LEVELS, text)) return REPUTATION_LEVELS[text];
  }
  return null;
}

// Returns 0, 1, 2 or null. null means missing, unknown or external: show nothing.
// An explicit Lv.0 stays 0 so the public profile can show it.
export function trustLevel(item) {
  if (item == null) return null;
  if (typeof item !== 'object') return normalizeLevel(item);
  const tier = item.trustTier ?? item.trust_tier;
  if (tier !== undefined && tier !== null) {
    const level = normalizeLevel(tier);
    if (level !== null) return level;
  }
  return normalizeLevel(item.reputationTier ?? item.reputation_tier);
}

const LV1_ICON = '<svg class="trust-badge-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="8" r="4"/><path d="M4.5 20c0-4 3.3-6.5 7.5-6.5s7.5 2.5 7.5 6.5"/></svg>';
const LV2_ICON = '<svg class="trust-badge-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="2.5" y="5" width="19" height="14" rx="2.5"/><circle cx="8.5" cy="11" r="2.2"/><path d="M5.5 16c.5-1.8 1.6-2.6 3-2.6s2.5.8 3 2.6M14 10h4.5M14 13.5h4.5"/></svg>';

export function trustLevelLabel(level) {
  return [0, 1, 2].includes(level) ? t('trust.badge.lv' + level) : '';
}

function attr(value) {
  return escapeHtml(value).replaceAll('`', '&#96;');
}

// Author badge. Lv.0 renders only on the public profile info row (U1, I1 4.0).
export function renderTrustBadge({ level = null, surface = 'feedCard', anonymous = false } = {}) {
  if (anonymous || ![0, 1, 2].includes(level)) return '';
  if (level === 0 && surface !== 'publicProfile') return '';
  const label = trustLevelLabel(level);
  const icon = level === 1 ? LV1_ICON : level === 2 ? LV2_ICON : '';
  return '<details class="trust-badge-disclosure" data-trust-surface="' + attr(surface) + '"><summary class="trust-badge trust-badge--lv' + level + '" aria-label="' + attr(t('trust.badge.showExplanation', { label })) + '">' + icon + '<span>' + escapeHtml(label) + '</span></summary><div class="trust-badge-panel" role="note"><strong>' + escapeHtml(label) + '</strong><p>' + escapeHtml(t('trust.summary.lv' + level)) + '</p><p class="trust-badge-explain">' + escapeHtml(t('trust.explain.lv' + level)) + '</p></div></details>';
}

// Own account / settings: plain text, not interactive, includes Lv.0.
export function renderOwnTrustLevel(level) {
  if (![0, 1, 2].includes(level)) return '';
  return '<span class="trust-level-text">' + escapeHtml(trustLevelLabel(level)) + '</span>';
}

export function ownSessionLevel(session) {
  if (!session?.authenticated) return null;
  if (Number.isInteger(session.v3TrustTier) && [0, 1, 2].includes(session.v3TrustTier)) return session.v3TrustTier;
  switch (session.trustTier) {
    case 'verified_human': return 2;
    case 'sms_verified':
    case 'web_passkey': return 1;
    case 'basic_web': return 0;
    default: return null;
  }
}

function isZh() {
  return String(getCurrentLocale() ?? '').startsWith('zh');
}

function credentialName(requirement) {
  if (!requirement) return t('board.credentialName.unknown');
  const claims = Array.isArray(requirement.claims) ? requirement.claims : [];
  const names = [];
  for (const claim of claims) {
    let key = null;
    if (claim?.op === 'equals') {
      if ((claim.path === 'nationality' && claim.value === 'TWN') ||
          (claim.path === 'twn_citizen' && claim.value === true)) key = 'board.credentialName.taiwan';
      else if (claim.path === 'age_18_plus' && claim.value === true) key = 'board.credentialName.age18';
    }
    // Never show internal identifiers; an unknown condition keeps a generic name.
    if (!key) return t('board.credentialName.unknown');
    const name = t(key);
    if (!names.includes(name)) names.push(name);
  }
  if (!names.length) {
    return requirement.credentialType === 'AgeOver18Credential'
      ? t('board.credentialName.age18')
      : t('board.credentialName.unknown');
  }
  return names.join(isZh() ? '、' : ', ');
}

function minTierLevel(minPostTier) {
  if (minPostTier == null || minPostTier === '') return { known: true, level: 0, present: false };
  const map = { basic: 0, basic_web: 0, sms_verified: 1, web_passkey: 1, verified_human: 2, unique_human: 2 };
  if (typeof minPostTier === 'number' && [0, 1, 2].includes(minPostTier)) return { known: true, level: minPostTier, present: minPostTier > 0 };
  if (typeof minPostTier === 'string' && Object.hasOwn(map, minPostTier)) {
    return { known: true, level: map[minPostTier], present: map[minPostTier] > 0 };
  }
  return { known: false, level: null, present: false };
}

const BUILT_IN = ['public', 'posting_policy', 'board_moderator'];

// Board header requirements: read and reply/post stated separately (U1 2.1).
// min_post_tier and credential requirements are read independently; a credential
// board without min_post_tier is never described as Lv.2.
export function boardRequirementLabels(board) {
  const access = board?.accessPolicy ?? null;
  const readReq = access?.readRequirement ?? null;
  const visibility = access?.contentVisibility ?? null;
  let read;
  if (board?.missing) {
    read = t('board.read.unknown');
  } else if (!access || (readReq === 'public' && (visibility == null || visibility === 'public'))) {
    // Boards normalized without an access policy default to public reading.
    read = t('board.read.public');
  } else if (readReq && !BUILT_IN.includes(readReq)) {
    read = t('board.read.credential', { credential: credentialName(access?.readCredentialRequirement ?? null) });
  } else if (readReq === 'board_moderator') {
    read = t('board.moderatorsOnly');
  } else {
    read = t('board.read.unknown');
  }

  const postReq = access?.postRequirement ?? 'posting_policy';
  const tier = minTierLevel(board?.postingPolicy?.minPostTier ?? null);
  const credential = access?.credentialRequirement ?? null;
  const credentialPost = Boolean(credential) || Boolean(postReq && !BUILT_IN.includes(postReq));
  let post;
  if (board?.missing) {
    post = t('board.post.unknown');
  } else if (postReq === 'board_moderator') {
    post = t('board.moderatorsOnly');
  } else if (!tier.known) {
    post = t('board.post.unknown');
  } else if (credentialPost) {
    const name = credentialName(credential);
    post = tier.present
      ? t('board.replyPost.tierCredential.lv' + tier.level, { credential: name })
      : t('board.replyPost.credential', { credential: name });
  } else {
    post = t('board.replyPost.lv' + tier.level);
  }
  return { read, post };
}

// Board header variant of the shared badge: rectangular condition label, not an
// author badge. Always shown, including Lv.0 boards.
export function renderBoardRequirementBadge(board) {
  const { read, post } = boardRequirementLabels(board);
  return '<span class="trust-badge trust-badge--board-header" data-board-requirements>' + escapeHtml(read + ' · ' + post) + '</span>';
}

const ATTRIBUTE_CLAIMS = {
  twn_citizen: { op: 'equals', path: 'twn_citizen', value: true },
  age_18_plus: { op: 'equals', path: 'age_18_plus', value: true },
};

function claimAttribute(claim) {
  if (claim?.op !== 'equals') return null;
  if ((claim.path === 'nationality' && claim.value === 'TWN') ||
      (claim.path === 'twn_citizen' && claim.value === true)) return 'twn_citizen';
  if (claim.path === 'age_18_plus' && claim.value === true) return 'age_18_plus';
  return null;
}

// U1 2.3. Display hint only; the Backend remains authoritative when submitting.
export function replyGate(board, session) {
  if (!board || board.missing || !session?.authenticated) return null;
  const access = board.accessPolicy ?? null;
  const tier = minTierLevel(board.postingPolicy?.minPostTier ?? null);
  const required = tier.known ? tier.level : 0;
  const viewer = ownSessionLevel(session);
  const tierMissing = required > 0 && viewer !== null && viewer < required;
  const held = Array.isArray(session.verifiedAttributes) ? session.verifiedAttributes : [];
  const attributes = Array.isArray(board.postingPolicy?.requiredAttributes)
    ? board.postingPolicy.requiredAttributes.filter(a => Object.hasOwn(ATTRIBUTE_CLAIMS, a))
    : [];
  const wallet = access?.credentialRequirement ?? null;
  const postReq = access?.postRequirement ?? 'posting_policy';
  const walletRequired = Boolean(wallet) || Boolean(postReq && !BUILT_IN.includes(postReq));

  let claims = [];
  if (walletRequired) {
    claims = Array.isArray(wallet?.claims) ? [...wallet.claims] : [];
    if (!claims.length && wallet?.credentialType === 'AgeOver18Credential') claims.push(ATTRIBUTE_CLAIMS.age_18_plus);
  }
  for (const a of attributes) {
    if (!claims.some(c => claimAttribute(c) === a)) claims.push(ATTRIBUTE_CLAIMS[a]);
  }
  const attrs = claims.map(claimAttribute);
  const hasCredentialRequirement = walletRequired || attributes.length > 0;
  const publicCredential = hasCredentialRequirement && attrs.length > 0 && attrs.every(Boolean);
  // Wallet credential boards always require replying in the Elix app.
  const credentialMissing = walletRequired || (hasCredentialRequirement &&
    (!publicCredential || attrs.some(a => !held.includes(a))));
  if (!tierMissing && !credentialMissing) return null;

  const credential = !credentialMissing ? ''
    : publicCredential ? credentialName({ claims })
    : credentialName(wallet);
  const key = !credentialMissing ? 'thread.replyGate.tier'
    : tierMissing ? 'thread.replyGate.tierCredential' : 'thread.replyGate.credential';
  const requirement = t(key, { level: required ? t('trust.badge.lv' + required) : '', credential });
  const separator = String(getCurrentLocale() ?? '').startsWith('zh') ? '。' : '. ';
  const hint = walletRequired
    ? requirement + separator + t('thread.replyGate.appOnly')
    : requirement;
  let action = null;
  if (tierMissing) {
    action = required === 1
      ? { type: 'account', label: t('thread.replyGate.verifyAccount') }
      : { type: 'id', label: t('thread.replyGate.aboutId') };
  } else if (publicCredential) {
    action = { type: 'credential', label: t('thread.replyGate.howToGet') };
  }
  const kind = !credentialMissing ? 'lv' + required : tierMissing ? 'lv' + required + '-credential' : 'credential';
  return { kind, hint, action };
}

export function safeReplyReturn(value) {
  if (typeof value !== 'string') return '';
  return /^#\/(?:boards\/[^\/?#]+\/threads\/[^\/?#]+|content\/(?:thread|post|comment|murmur|note)\/[^\/?#]+)(?:\?\S*)?$/.test(value) ? value : '';
}
