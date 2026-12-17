// JSON Schema draft-07. Inner messages after authenticated decryption.
const integer = { type: 'integer', minimum: 0 };
const bool = { type: 'boolean' };
const token = (n) => ({ type: 'string', pattern: '^[A-Za-z0-9_-]{' + n + '}$' });
const opaque = token(43);
const did = { type: 'string', pattern: '^did:example:.+' };
const code = { type: 'string', pattern: '^[0-9]{6}$' };
const object = (properties, required = Object.keys(properties)) => ({
  type: 'object',
  additionalProperties: false,
  properties,
  required,
});
const common = {
  at: integer,
  intent_id: { type: 'string', pattern: '^[A-Za-z0-9_-]{16,128}$' },
  version: integer,
  signature: token(86),
};
const target = { target: opaque };
const fields = {
  apply: { accept: bool },
  challenge: target,
  scan: target,
  confirm: { ...target, code, accept: bool },
  cancel: target,
  withdraw: target,
  revoke: {},
  lost: {},
  transfer: { ...target, accept: bool },
  visibility: { public: bool },
};
export const command = {
  oneOf: [
    object({ action: { const: 'me' } }),
    ...Object.entries(fields).map(([action, extra]) =>
      object({ action: { const: action }, ...common, ...extra }),
    ),
  ],
};
export const credential = object({
  type: { const: 'CommunityAttestationCredential' },
  issuer: { const: 'did:example:isolated-issuer' },
  subject: did,
  valid_from: integer,
  valid_until: integer,
  status: opaque,
  proof: token(86),
});
export const response = object(
  {
    version: integer,
    progress: { ...integer, maximum: 2 },
    used: { ...integer, maximum: 10 },
    public: bool,
    application: opaque,
    challenge: opaque,
    challenge_until: integer,
    scanned: bool,
    code,
    handle: { type: 'string' },
    phase: { enum: ['none', 'pending', 'active', 'review', 'cooldown'] },
    receipts: { type: 'array', items: opaque, uniqueItems: true },
    credential,
    until: integer,
    error: {
      enum: [
        'cannot_complete',
        'verification_pending',
        'quota_exhausted',
        'device_unavailable',
        'cooldown',
        'challenge_expired',
      ],
    },
  },
  ['version', 'progress', 'used', 'public'],
);
export const status = {
  type: 'array',
  items: [{ const: 'elix:cv:status:v1' }, did, opaque, integer, bool, integer],
  minItems: 6,
  maxItems: 6,
  additionalItems: false,
};
export const badge = object({ community_verified: { const: true } }, []);
