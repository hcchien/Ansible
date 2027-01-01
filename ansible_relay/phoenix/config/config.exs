import Config

config :ansible_relay,
       :community_notes_rater_hmac_secret,
       "dev-only-community-notes-rater-hmac-secret-change-in-production"

config :ansible_relay, ecto_repos: [AnsibleRelay.Repo]

# Erlang clustering topologies. Empty = single node (default). runtime.exs builds
# a topology from env for multi-node (GKE) deployments; Cloud Run scales
# statelessly over shared PostgreSQL and does not require this.
config :libcluster, topologies: []

config :ansible_relay, AnsibleRelay.Repo,
  adapter: Ecto.Adapters.Postgres,
  pool_size: 10

# 90 days
config :ansible_relay, :did_cache_ttl_seconds, 7_776_000
# 10 minutes
config :ansible_relay, :identity_challenge_ttl_seconds, 600
# Recovery re-anchor grace window (hijack resistance). 72h default — a
# recovery anchor is held `pending` for this long and any previously-enrolled
# key may veto-to-freeze before it promotes to active.
config :ansible_relay, :identity_recovery_grace_seconds, 259_200
config :ansible_relay, :port, 4000

# Phase 2.3 — op snapshot lifecycle.
# Snapshot signing key: a 32-byte Ed25519 seed in lowercase hex (64 chars).
# Unset here so dev/test derive a deterministic local key; production sets it
# from ANSIBLE_RELAY_SNAPSHOT_SIGNING_KEY_HEX (see runtime.exs).
config :ansible_relay, :snapshot_signing_key_hex, nil
# Op retention window in days. `:infinity` (default) NEVER prunes anything;
# set to an integer N to enable the guarded prune (snapshot-covered, non-
# tombstone ops older than N days). Tombstones/moderation rows are never pruned.
config :ansible_relay, :snapshot_retention_days, :infinity
config :ansible_relay, :allow_dev_identity_signatures, false
config :ansible_relay, :allow_dev_publication_signatures, false
config :ansible_relay, :allow_dev_zkp_proofs, false
config :ansible_relay, :allow_unverified_hosted_auth, false
config :ansible_relay, :activity_pub_delivery_enabled, false
config :ansible_relay, :activity_pub_blocked_domains, []
config :ansible_relay, :activity_pub_public_key_pem, nil
config :ansible_relay, :activity_pub_private_key_pem, nil
config :ansible_relay, :identity_write_algorithms, ["p256-sha256"]
config :ansible_relay, :webauthn_rp_id, "elix.cool"
config :ansible_relay, :webauthn_origin, "https://elix.cool"
config :ansible_relay, :identity_handle_domain, "elix.cool"
config :ansible_relay, :webauthn_sync_capability_required, false
# Overridden by an operator-controlled secret in production.
config :ansible_relay, :sync_capability_secret, "dev-only-sync-capability-secret"

config :ansible_relay, :zkp_verification_keys, [
  %{
    version: "passport_v1_groth16_bn254",
    hash: "sha256:dev-vk-hash-placeholder",
    status: :active
  },
  %{version: "passport_v1_dev", hash: "sha256:dev-passport-v1-placeholder", status: :active}
]

# SOSP abuse detector defaults. A DID posting more than 5 Ops/second is
# temporarily suspended from local relay ingestion.
config :ansible_relay, :abuse_detector, %{
  did: %{
    capacity: 5,
    refill_per_second: 5,
    suspension_ms: 60_000
  },
  peer: %{
    capacity: 20,
    refill_per_second: 20,
    suspension_ms: 60_000
  }
}

# Local ETS only: ordinary post/comment (thread/post/comment) limits per effective
# trust tier. Token bucket per DID; exceeding it suspends for suspension_ms.
# Lv.1 defaults to the :abuse_detector DID policy above and shares that bucket,
# so it is exactly the current behaviour. Lv.0 is stricter, Lv.2 looser.
# Override per tier, e.g. %{0 => %{capacity: 3, refill_per_second: 3}}.
config :ansible_relay, :content_rate_limits, %{
  0 => %{capacity: 3, refill_per_second: 3, suspension_ms: 60_000},
  2 => %{capacity: 8, refill_per_second: 8, suspension_ms: 60_000}
}

# B2b: long-window caps on ordinary content INSERTS (thread/post/comment), per
# account and effective trust tier, in addition to the burst buckets above.
# Sliding-window log over the last 60 s / 3600 s. Applies to both the local ETS
# backend and the shared Redis backend (REDIS_URL). Updates and deletes are not
# counted. Override per tier, e.g. %{0 => %{per_minute: 5, per_hour: 30}}.
config :ansible_relay, :content_window_limits, %{
  0 => %{per_minute: 5, per_hour: 30},
  1 => %{per_minute: 10, per_hour: 120},
  2 => %{per_minute: 20, per_hour: 300}
}

# Issuer Trust Registry for VP verification (layered identity Phase B).
# Each entry: %{
#   did: string,                # issuer did:web (never did:key — must be nameable)
#   public_key_hex: string,     # issuer assertion key
#   credential_types: [string]  # OPTIONAL — restrict which VC types this issuer
#                               # is trusted to issue; omit = any recognised type
# }
# A valid issuer signature is necessary but NOT sufficient: an issuer absent
# from this list (or not registered for the presented credential type) is
# rejected with `:untrusted_issuer`, distinct from a bad-signature
# `:invalid_vc_proof`. Dev/test fixtures live in their environment files;
# production issuers are required in runtime.exs so a release cannot silently
# trust a public test-vector key.
config :ansible_relay, :trusted_vc_issuers, []

# V3 Phase 1 — hosted_custody master key & P0 ClientIntegrityVerifier defaults.
# Production overrides both in runtime.exs and fails closed if secrets are unset.
config :ansible_relay,
       :hosted_custody_master_key,
       "dev-only-hosted-custody-master-key-change-in-production-32b"

config :ansible_relay, :client_integrity,
  enabled: true,
  allow_dev_bypass: false,
  challenge_ttl_seconds: 300,
  ios_app_attest: [
    app_id: nil,
    root_ca_der: nil,
    allow_dev_environment: false
  ],
  android_play_integrity: [
    package_name: nil,
    allowed_cert_digests: [],
    access_token: nil
  ],
  web_recaptcha: [
    project_id: nil,
    site_key: nil,
    min_score: 0.5,
    allowed_hostnames: []
  ]

# V3 Phase 2 — Isolated Verification & Nullifier Service boundary (Go Issuer).
config :ansible_relay, :verification_service,
  base_url: "http://localhost:4002",
  service_token: "dev-verification-service-token"

import_config "#{config_env()}.exs"
