# GCP reCAPTCHA Web authentication

Replace the unconfigured Cloudflare dependency with Google Cloud reCAPTCHA
Enterprise while repairing registration/login interaction on elix.cool.

## Implementation

1. Emit the public `RECAPTCHA_SITE_KEY` in frontend runtime configuration and
   permit only Google's required reCAPTCHA script/frame/connect paths in CSP.
2. Load the SDK on a protected user action, use `grecaptcha.enterprise.ready`
   and `execute`, and send a fresh proof immediately before Passkey verification
   so time spent in the system authenticator does not expire the bot token.
3. Core accepts `web_recaptcha` and creates assessments using its attached
   Cloud Run service account via the fixed Google metadata token endpoint.
   Require configured project, site key, explicit hostnames and score threshold;
   validate `tokenProperties.valid`, exact action/hostname, age <= 120 seconds
   (5 seconds future clock tolerance) and risk score >= 0.5 by default.
   Never trust a client-supplied score or accept invalid/missing response fields.
4. Display pending/cancel/failure states, preserve the submitted handle and
   disclose Google's security processing. Retain anonymous public browsing.
5. Provision a production SCORE key for elix.cool and www.elix.cool, enable the
   API, and verify the existing Core service account has assessment permission.
   Configure Core and frontend, build/test both, deploy Core before frontend,
   and validate the live page and real authentication ceremony.

## Constitution Review

The user explicitly selected GCP reCAPTCHA on 2026-12-10; update the constitution
provider decision before implementation. This preserves the existing hosted
custody and Lv.0 account model. It does not change qualifications, nullifiers,
ranking, moderation, federation, private-data storage, or self-custody authority.
Browser security signals go to Google with visible notice; only the opaque token,
site key and action are forwarded by Core. Raw legal identity, private content,
credentials, user identifiers and fingerprints constructed by Elix are excluded.
Do not log tokens, Google access tokens or assessment response bodies. Provider
errors and low scores produce explicit reason codes, permit retry and do not
create permanent bans. Existing compliance gaps remain independently tracked.

## Validation

Test browser readiness/loading failures, retries, per-action tokens, mode and
pending-state rendering, fresh proof timing after WebAuthn, backend action/host/
score/age rejection, malformed/unavailable provider responses, and runtime config.
Run existing frontend and affected Core tests. Deployment must preserve current
identity secrets and database state; no schema change is required by this repair.
