// JSON Schema draft-07. Objects are closed, including all response types.
const obj = (properties, optional = []) => ({
  type: 'object',
  properties,
  required: Object.keys(properties).filter((k) => !optional.includes(k)),
  additionalProperties: false,
});
const one = (...values) => ({ enum: values });
const str = (maxLength = 256) => ({ type: 'string', minLength: 1, maxLength });
const list = (items, minItems = 0) => ({ type: 'array', items, minItems });
const count = { type: 'integer', minimum: 0 };
const flag = { type: 'boolean' };
const nil = { type: 'null' };
const date = { type: 'string', format: 'date-time', pattern: 'Z$' };
const id = str(128),
  intent_id = id,
  mode = one('consensus_v1');
const version = count,
  supersedes = count,
  expected_version = count;
const cohort = one('verified_human', 'all_accounts');
const export_mode = one('aggregates_only', 'no_external_analysis');
const url = { type: 'string', format: 'uri', pattern: '^https://' };
const sourceReference = obj({url, title:str(300), publisher:str(120), viewpoint:str(1000)}, ['title','publisher','viewpoint']);
const sourceReferences = {...list(sourceReference), maxItems:10};
const key = { type: 'string', pattern: '^[A-Za-z0-9+/]{43}=$' };
const box = obj({
  epk: key,
  iv: { type: 'string', pattern: '^[A-Za-z0-9+/]{16}$' },
  ciphertext: { type: 'string', pattern: '^[A-Za-z0-9+/]{23}=$' },
});
const statement = obj(
  {
    id,
    kind: one('anchor', 'ordinary'),
    text: str(500),
    source_thread_id: { anyOf: [id, nil] },
    created: count,
  },
  ['created'],
);
const status = one('collecting', 'frozen', 'published', 'archived');
const reason_codes = list(
  one(
    'insufficient_n',
    'small_group',
    'low_coverage',
    'high_pass',
    'low_group_coverage',
    'high_ungrouped',
    'privacy_suppressed',
    'surge_review',
    'qualification_pending',
    'analysis_key_unavailable',
    'snapshot_invalidated',
    'pending_changes',
  ),
);
const group = (side) => obj({ side: one(side), agree: count, decisive: count });
const item = obj(
  {
    statement_id: id,
    classification: one(
      'cross_group_agree',
      'cross_group_disagree',
      'polarized',
      'overall_split',
      'other',
    ),
    agree: count,
    disagree: count,
    pass: count,
    groups: { type: 'array', items: [group('agree'), group('disagree')], minItems: 2, maxItems: 2 },
    different: { anyOf: [flag, nil] },
    denominators: { ...list(count, 2), maxItems: 2 },
    reason_codes,
  },
  ['denominators'],
);
const hidden = obj({
  statement_id: id,
  classification: nil,
  agree: nil,
  disagree: nil,
  pass: nil,
  groups: nil,
  different: nil,
  reason_codes: list(one('privacy_suppressed', 'insufficient_n'), 1),
});
const common = { mode, algorithm_version: one('1.0', '1.1'), cohort, as_of: date, reason_codes };
const report = {
  oneOf: [
    obj({
      ...common,
      status: one('ready'),
      participant_count: { type: 'integer', minimum: 30 },
      items: { ...list({ oneOf: [item, hidden] }, 1), contains: item },
    }),
    obj({ ...common, status: one('insufficient'), participant_count: nil, items: list(hidden) }),
    obj({
      ...common,
      status: one('under_review', 'recomputing', 'unavailable'),
      participant_count: nil,
      reason_codes: { ...reason_codes, minItems: 1 },
      items: { ...list(hidden), maxItems: 0 },
    }),
  ],
};
const topic = obj(
  {
    mode,
    id,
    status,
    title: str(160),
    prompt: str(2000),
    context: { type: 'string', maxLength: 8000 },
    source_urls: {...list(url), maxItems:10},
    source_references: sourceReferences,
    closes_at: date,
    export_mode,
    canonical_url: url,
    min_post_tier: one(0, 1, 2),
    witness_available: flag,
    ai_assisted: flag,
    statements: list(statement),
    version,
    report,
    board: id,
    board_title: str(160),
    scope: one('public', 'board'),
    related_threads: {...list(obj({board_id: id, thread_id: id})), maxItems:50},
    created: count,
    host: id,
    locked: flag,
    last_safe: { anyOf: [report, nil] },
    rules: obj({
      creation: one('posters', 'moderators', 'owners'),
      min_participants: count,
      min_group: count,
      attributes: list(id),
    }),
    replies: list(
      obj({ id, created: count, statement_id: id, text: str(2000), handle: id, verified: flag }),
    ),
    audit: list(
      obj(
        { id, at: count, target_id: id, action: id, reason_code: id, rule: id, original_id: id },
        ['rule', 'original_id'],
      ),
    ),
  },
  ['board', 'created', 'host', 'locked', 'last_safe', 'rules', 'replies', 'audit', 'witness_available', 'ai_assisted', 'source_references', 'board_title', 'scope', 'related_threads'],
);
export const schemas = {
  Create: obj({
    mode,
    title: str(160),
    prompt: str(2000),
    context: { type: 'string', maxLength: 8000 },
    source_urls: {...list(url), maxItems:10},
    source_references: sourceReferences,
    source_thread_id: id,
    anchor_text: str(500),
    seed_statements: list(str(500), 3),
    closes_at: date,
    export_mode,
    intent_id,
  }, ['source_references', 'source_thread_id']),
  RelatedThread: obj({board_id: id, thread_id: id}),
  RelationResult: obj({related_threads: {...list(obj({board_id:id, thread_id:id})), maxItems:50}}),
  Topic: topic,
  Topics: list(topic),
  Statement: statement,
  Propose: obj({ text: str(500), source_thread_id: id, intent_id }, ['source_thread_id']),
  Key: obj({
    key_id: count,
    peer: key,
    participant_key: { type: 'string', pattern: '^[a-f0-9]{64}$' },
    expires_at: date,
  }),
  Vote: obj({ mode, box, key_id: count, intent_id, supersedes, consent: { const: true }, witness_consent: flag }, ['witness_consent']),
  Withdraw: obj({ intent_id, supersedes }),
  WithdrawStatement: obj({ intent_id, expected_version }),
  Receipt: obj({ receipt: id, version, pending: flag, id }, ['id']),
  Reauth: obj({ receiver: key }),
  Challenge: obj({ nonce: id }),
  Reply: obj({ statement_id: id, text: str(2000), intent_id }),
  Viewer: obj({
    moderator: flag,
    can_post: flag,
    queue: { ...list(id), maxItems: 3 },
    anchor_slot: { ...count, maximum: 2 },
    queue_unavailable: flag,
    versions: { type: 'object', additionalProperties: count },
    answered: list(id),
    own: list(id),
    reconfirm: list(id),
    hidden: list(obj({ id, text: str(500), duplicate_of: { anyOf: [id, nil] } }, ['duplicate_of'])),
    cases: list(
      obj({ id, action: id, reason_code: id, target_id: id, status: one('open', 'resolved') }),
    ),
  }, ['anchor_slot']),
  Mine: obj({ receiver: key, nonce: id, reauth_proof: one('new_session') }),
  Private: obj({
    responses: list(obj({ statement_id: id, box, version, reconfirm: flag, withdraw_until: date })),
  }),
  Moderate: obj(
    {
      case_id: id,
      original_id: { anyOf: [id, nil] },
      action: one(
        'report',
        'appeal',
        'remove',
        'mute',
        'unmute',
        'uphold',
        'dismiss',
        'lock',
        'unlock',
        'review_release',
        'reject_duplicate',
        'restore',
        'freeze',
        'publish',
        'archive',
      ),
      target_id: id,
      reason_code: str(80),
      expected_version,
      intent_id,
    },
    ['case_id', 'original_id'],
  ),
  Export: obj({ kind: one('aggregates'), cohort, intent_id }),
  Report: report,
  Legacy: obj({ code: one('upgrade_required'), canonical_url: url }),
  Error: obj(
    {
      code: one(
        'login_required',
        'tier_required',
        'board_restricted',
        'stale_vote_intent',
        'stale_version',
        'deliberation_closed',
        'duplicate_statement',
        'intent_reused',
        'invalid_statement',
        'relation_limit',
        'invalid_cohort',
        'encrypted_response_required',
        'rate_limited',
        'pilot_paused',
        'analysis_key_unavailable',
        'qualification_pending',
        'reauth_required',
        'export_disabled',
        'not_found',
        'independent_review_required',
        'invalid_action',
        'not_settled',
        'statement_limit',
        'already_reported',
      ),
      retryable: flag,
      next_action: str(80),
      retry_after: count,
      current_version: count,
      statement_id: id,
    },
    ['retry_after', 'current_version', 'statement_id'],
  ),
};
