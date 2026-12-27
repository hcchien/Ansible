import { DEFAULT_LOGIN_SCOPES } from './forum_login_app.mjs';
import { normalizeFrontendError } from './error_taxonomy.mjs';
import { trimTrailingSlash } from './relay_api_client.mjs';
import {
  fetchV3CurrentAccount,
  loginV3HostedAccount,
  loginV3Passkey,
  logoutV3Session,
  registerV3HostedAccount,
  registerV3Passkey,
} from './v3_hosted_auth_client.mjs';
import {
  TRUST_TIERS,
  createWebSessionChallenge,
  fetchChallengeStatus,
  fetchCurrentWebSession,
  resolveChallengePollResult,
  revokeWebSession,
} from './web_session_client.mjs';

export const DEFAULT_SESSION_VIEW_MODEL = Object.freeze({
  mode: 'public',
  authenticated: false,
  trustTier: TRUST_TIERS.anonymous,
  subjectDid: null,
  scopes: [],
  expiresAt: null,
  challenge: null,
  error: null,
  capabilities: Object.freeze({
    canRead: true,
    canPost: false,
    canReply: false,
    canReact: false,
    canRevoke: false,
    canManageProfile: false,
  }),
});

export function createSessionLifecycle({
  relayBaseUrl,
  webOrigin,
  relayOrigin = trimTrailingSlash(relayBaseUrl),
  scopes = DEFAULT_LOGIN_SCOPES,
  storage = globalThis.localStorage,
  fetchImpl = globalThis.fetch,
  webSessionClient = {
    createWebSessionChallenge,
    fetchChallengeStatus,
    fetchCurrentWebSession,
    revokeWebSession,
  },
  v3AuthClient = null,
}) {
  const effectiveV3AuthClient = v3AuthClient ?? {
    fetchV3CurrentAccount,
    registerV3HostedAccount,
    loginV3HostedAccount,
    registerV3Passkey,
    loginV3Passkey,
    logoutV3Session,
  };
  let state = {
    status: 'signed_out',
    challenge: null,
    session: null,
    viewModel: DEFAULT_SESSION_VIEW_MODEL,
  };

  async function restore({ lookup } = {}) {
    if (lookup === 'guest') return setPublicState('signed_out');
    // 1. Try V3 cookie-backed hosted session first when using real/injected V3 auth.
    if (lookup !== 'legacy' &&
        (v3AuthClient || webSessionClient.fetchCurrentWebSession === fetchCurrentWebSession)) {
      try {
        const me = await effectiveV3AuthClient.fetchV3CurrentAccount({
          relayBaseUrl,
          fetchImpl,
        });
        const account = me?.account ?? me;
        if (account?.did) {
          return setSessionState(v3AccountToSession(account, scopes, me?.session));
        }
      } catch {
        // Fall through to legacy app-approved web session lookup.
      }
    }

    try {
      const session = await webSessionClient.fetchCurrentWebSession({
        relayBaseUrl,
        storage,
        fetchImpl,
      });

      return setSessionState(session);
    } catch (error) {
      if (mapRelayErrorToSessionError(error).type === 'unauthenticated') {
        return setPublicState('signed_out');
      }

      return setErrorState(error);
    }
  }

  async function registerV3Hosted({ handle, authMethod = 'email', authSubject, recaptchaToken, clientIntegrity }) {
    const result = await effectiveV3AuthClient.registerV3HostedAccount({
      relayBaseUrl,
      handle,
      authMethod,
      authSubject,
      recaptchaToken,
      clientIntegrity,
      fetchImpl,
    });
    const account = result?.account ?? result;
    return setSessionState(v3AccountToSession(account, scopes, result?.session));
  }

  async function loginV3Hosted({ authMethod = 'email', authSubject, recaptchaToken, clientIntegrity }) {
    const result = await effectiveV3AuthClient.loginV3HostedAccount({
      relayBaseUrl,
      authMethod,
      authSubject,
      recaptchaToken,
      clientIntegrity,
      fetchImpl,
    });
    const account = result?.account ?? result;
    return setSessionState(v3AccountToSession(account, scopes, result?.session));
  }

  async function registerV3WithPasskey({ handle, label, recaptchaToken, clientIntegrity, getClientIntegrity, credentialsApi }) {
    const result = await effectiveV3AuthClient.registerV3Passkey({
      relayBaseUrl,
      handle,
      label,
      recaptchaToken,
      clientIntegrity,
      fetchImpl,
      credentialsApi,
      getClientIntegrity,
    });
    const account = result?.account ?? result;
    return setSessionState(v3AccountToSession(account, scopes, result?.session));
  }

  async function loginV3WithPasskey({ handle, recaptchaToken, clientIntegrity, getClientIntegrity, credentialsApi } = {}) {
    const result = await effectiveV3AuthClient.loginV3Passkey({
      relayBaseUrl,
      handle,
      recaptchaToken,
      clientIntegrity,
      fetchImpl,
      credentialsApi,
      getClientIntegrity,
    });
    const account = result?.account ?? result;
    return setSessionState(v3AccountToSession(account, scopes, result?.session));
  }

  async function startAppLogin() {
    const receivedChallenge = await webSessionClient.createWebSessionChallenge({
      relayBaseUrl,
      relayOrigin,
      webOrigin,
      scopes,
      fetchImpl,
    });

    // Bind links to the configured relay, not an origin supplied inside a QR.
    const challenge = { ...receivedChallenge, expected_relay_origin: relayOrigin };
    state = {
      status: 'login_pending',
      challenge: normalizeChallenge(challenge),
      session: null,
      viewModel: pendingChallengeViewModel(challenge, scopes),
    };

    return state;
  }

  async function pollLoginChallenge() {
    if (!state.challenge) {
      throw new Error('startAppLogin must be called before polling');
    }

    const challenge = await webSessionClient.fetchChallengeStatus({
      relayBaseUrl,
      challengeId: state.challenge.challengeId,
      fetchImpl,
    });
    const result = resolveChallengePollResult(challenge, storage);

    if (result.state === 'approved') {
      const session = await webSessionClient.fetchCurrentWebSession({
        relayBaseUrl,
        storage,
        fetchImpl,
      });

      return setSessionState(session);
    }

    if (result.continuePolling) {
      state = {
        ...state,
        status: 'login_pending',
        viewModel: {
          ...state.viewModel,
          challenge: {
            ...state.viewModel.challenge,
            continuePolling: true,
          },
        },
      };

      return state;
    }

    return setErrorState(new Error(result.state), result.state);
  }

  async function revokeCurrentSession() {
    if (state.session?.auth_rail === 'v3_hosted') {
      await effectiveV3AuthClient.logoutV3Session({ relayBaseUrl, fetchImpl });
    } else {
      await webSessionClient.revokeWebSession({ relayBaseUrl, storage, fetchImpl });
    }
    return setPublicState('signed_out');
  }

  const accountListeners = new Set();
  function getState() {
    return state;
  }

  function setPublicState(status) {
    state = {
      status,
      challenge: null,
      session: null,
      viewModel: DEFAULT_SESSION_VIEW_MODEL,
    };

    for (const listener of accountListeners) listener();
    return state;
  }

  function setSessionState(session) {
    state = {
      status: 'authenticated',
      challenge: null,
      session,
      viewModel: sessionViewModel(session),
    };

    for (const listener of accountListeners) listener();
    return state;
  }

  function setErrorState(error, forcedType) {
    const semanticError = forcedType
      ? { type: forcedType, message: forcedType, retryable: true }
      : mapRelayErrorToSessionError(error);

    state = {
      status: semanticError.type === 'unauthenticated' ? 'signed_out' : 'error',
      challenge: null,
      session: null,
      viewModel: {
        ...DEFAULT_SESSION_VIEW_MODEL,
        error: semanticError,
      },
    };

    for (const listener of accountListeners) listener();
    return state;
  }

  return {
    restore,
    registerV3Hosted,
    loginV3Hosted,
    registerV3WithPasskey,
    loginV3WithPasskey,
    startAppLogin,
    pollLoginChallenge,
    revokeCurrentSession,
    onAccountChange(listener) { accountListeners.add(listener); return () => accountListeners.delete(listener); },
    getState,
  };
}

function v3AccountToSession(account, scopes, session) {
  const tierLevel = Number(account?.trust_tier ?? 0);
  const trustTier = tierLevel >= 2
    ? TRUST_TIERS.verifiedHuman
    : tierLevel === 1
      ? TRUST_TIERS.webPasskey
      : TRUST_TIERS.basicWeb;
  return {
    can_review_safety: session?.can_review_safety === true,
    can_moderate: session?.can_moderate === true,
    subject_did: account?.did ?? null,
    handle: account?.handle ?? null,
    custody_class: account?.custody_class ?? 'hosted_custody',
    trust_tier: trustTier,
    v3_trust_tier: tierLevel,
    verified_attributes: Array.isArray(account?.verified_attributes) ? account.verified_attributes : [],
    auth_rail: 'v3_hosted',
    scopes: Array.isArray(scopes) ? scopes : DEFAULT_LOGIN_SCOPES,
    expires_at: account?.expires_at ?? null,
  };
}

export function sessionViewModel(session) {
  const scopes = Array.isArray(session.scopes) ? session.scopes : [];
  const tier = session.trust_tier ?? TRUST_TIERS.anonymous;

  return {
    mode: sessionModeForTrustTier(tier),
    authenticated: true,
    trustTier: tier,
    canModerate: session.can_moderate === true || session.can_review_safety === true,
    ...(session.can_review_safety ? {canReviewSafety: true} : {}),
    subjectDid: session.subject_did ?? null,
    ...(session.auth_rail ? { authRail: session.auth_rail } : {}),
    ...(session.auth_rail === 'v3_hosted' ? {
      handle: session.handle ?? null,
      v3TrustTier: session.v3_trust_tier ?? 0,
      verifiedAttributes: [...(session.verified_attributes ?? [])],
    } : {}),
    ...(Array.isArray(session.identity_aliases ?? session.legacy_dids)
      ? { identityAliases: [...(session.identity_aliases ?? session.legacy_dids)] }
      : {}),
    scopes,
    expiresAt: session.expires_at ?? null,
    challenge: null,
    error: null,
    capabilities: capabilitiesForScopes(scopes),
  };
}

export function capabilitiesForScopes(scopes) {
  return {
    canRead: true,
    canPost: scopes.includes('forum:post'),
    canReply: scopes.includes('forum:reply'),
    canReact: scopes.includes('forum:react'),
    canEdit: scopes.includes('forum:edit'),
    canDelete: scopes.includes('forum:delete'),
    canRevoke: scopes.includes('session:revoke') || scopes.length > 0,
    canManageProfile: scopes.includes('profile:write'),
  };
}

export function mapRelayErrorToSessionError(error) {
  return compactSessionError(normalizeFrontendError(error));
}

function pendingChallengeViewModel(challenge, scopes = []) {
  return {
    ...DEFAULT_SESSION_VIEW_MODEL,
    mode: 'login_pending',
    scopes,
    challenge: {
      ...normalizeChallenge(challenge),
      continuePolling: true,
    },
  };
}

function normalizeChallenge(challenge) {
  return {
    challengeId: challenge.challenge_id,
    expiresAt: challenge.expires_at,
    expectedRelayOrigin: challenge.expected_relay_origin,
    deepLink: challenge.deep_link,
    qrPayload: challenge.qr_payload,
  };
}

function sessionModeForTrustTier(trustTier) {
  if (trustTier === TRUST_TIERS.selfCustodyDid) {
    return 'app_approved_did';
  }

  if (trustTier === TRUST_TIERS.basicWeb || trustTier === TRUST_TIERS.webPasskey) {
    return 'hosted_web';
  }

  if (trustTier === TRUST_TIERS.verifiedHuman) {
    return 'verified_human';
  }

  return 'public';
}

function compactSessionError(error) {
  return {
    type: error.type,
    message: error.message,
    retryable: error.retryable,
  };
}
