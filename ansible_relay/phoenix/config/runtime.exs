import Config

env_int = fn name, default ->
  case System.get_env(name) do
    nil -> default
    value -> String.to_integer(value)
  end
end

env_bool = fn name, default ->
  case System.get_env(name) do
    nil -> default
    value -> String.downcase(value) in ["1", "true", "yes", "on"]
  end
end

split_csv = fn value ->
  value
  |> String.split(",", trim: true)
  |> Enum.map(&String.trim/1)
  |> Enum.reject(&(&1 == ""))
end

# Sample content is opt-in, never a production/read-request default.
config :ansible_relay,
       :demo_seed_enabled,
       env_bool.("ELIX_DEMO_SEED_ENABLED", config_env() == :test)

if config_env() == :prod do
  config :ansible_relay, :maintenance_mode, env_bool.("ELIX_MAINTENANCE_MODE", false)
  config :ansible_relay, :port, env_int.("PORT", 8080)

  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      Set DATABASE_URL to the production PostgreSQL connection string.
      """

  repo_config = [
    url: database_url,
    pool_size: env_int.("POOL_SIZE", 10),
    # Query parameter logs can contain encrypted envelopes and device public
    # keys. Production emits aggregate application metrics instead.
    log: false
  ]

  repo_config =
    case System.get_env("DATABASE_SSL") do
      nil -> repo_config
      _ -> Keyword.put(repo_config, :ssl, env_bool.("DATABASE_SSL", false))
    end

  config :ansible_relay, AnsibleRelay.Repo, repo_config

  # These three drive CORS, the relay's self-advertised origin, and web-thread
  # canonical URLs. Left unset in prod they silently fall back to localhost
  # (relay_discovery_controller.ex, web_session_controller.ex, router.ex), which
  # breaks CORS/audience checks and leaks localhost URLs. Fail closed at boot.
  web_allowed_origins =
    System.get_env("WEB_ALLOWED_ORIGINS") ||
      raise """
      environment variable WEB_ALLOWED_ORIGINS is missing.
      Set WEB_ALLOWED_ORIGINS to a comma-separated list of allowed web origins.
      """

  config :ansible_relay, :web_allowed_origins, split_csv.(web_allowed_origins)

  relay_origin =
    System.get_env("RELAY_ORIGIN") ||
      raise """
      environment variable RELAY_ORIGIN is missing.
      Set RELAY_ORIGIN to this relay's public origin (e.g. https://relay.elix.cool).
      """

  config :ansible_relay, :relay_origin, relay_origin

  apns_enabled = env_bool.("APNS_ENABLED", false)

  if apns_enabled do
    apns_required = fn name ->
      System.get_env(name) ||
        raise "environment variable #{name} is required when APNS_ENABLED=true"
    end

    apns_environment = System.get_env("APNS_ENVIRONMENT") || "production"

    unless apns_environment in ["production", "sandbox"] do
      raise "APNS_ENVIRONMENT must be production or sandbox"
    end

    apns_topic = apns_required.("APNS_TOPIC")

    if apns_environment == "production" and apns_topic != "com.reviz.elix" do
      raise "production APNS_TOPIC must be com.reviz.elix"
    end

    config :ansible_relay, :apns,
      key_id: apns_required.("APNS_KEY_ID"),
      team_id: apns_required.("APNS_TEAM_ID"),
      key_p8: apns_required.("APNS_KEY_P8"),
      topic: apns_topic,
      environment: apns_environment

    config :ansible_relay, :push_sender, AnsibleRelay.Push.ApnsSender
  end

  # Optional public external lane. This is an explicit operator allowlist,
  # independent of Viewer storage and of outbound federation targets.
  external_sources =
    System.get_env("PUBLIC_EXTERNAL_SOURCES_JSON", "[]")
    |> Jason.decode!()
    |> Enum.map(fn source ->
      actor = source["actor_uri"]
      board = source["board_id"]

      unless is_binary(actor) and is_binary(board) and board != "" and
               URI.parse(actor).scheme == "https" and is_binary(URI.parse(actor).host),
             do: raise("PUBLIC_EXTERNAL_SOURCES_JSON requires https actor_uri and board_id")

      %{
        actor_uri: actor,
        board_id: board,
        enabled: source["enabled"] != false,
        compliance_level: source["compliance_level"] || "unknown"
      }
    end)

  config :ansible_relay, :external_sources, external_sources

  activity_pub_delivery_enabled =
    env_bool.("ACTIVITY_PUB_DELIVERY_ENABLED", false)

  config :ansible_relay, :activity_pub_delivery_enabled, activity_pub_delivery_enabled

  activity_pub_blocked_domains =
    System.get_env("ACTIVITY_PUB_BLOCKED_DOMAINS", "")
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))

  config :ansible_relay, :activity_pub_blocked_domains, activity_pub_blocked_domains

  if activity_pub_delivery_enabled do
    activity_pub_public_key_pem =
      System.get_env("ACTIVITY_PUB_PUBLIC_KEY_PEM") ||
        raise """
        ACTIVITY_PUB_PUBLIC_KEY_PEM is required when ActivityPub delivery is enabled.
        """

    activity_pub_private_key_pem =
      System.get_env("ACTIVITY_PUB_PRIVATE_KEY_PEM") ||
        raise """
        ACTIVITY_PUB_PRIVATE_KEY_PEM is required when ActivityPub delivery is enabled.
        """

    config :ansible_relay, :activity_pub_public_key_pem, activity_pub_public_key_pem
    config :ansible_relay, :activity_pub_private_key_pem, activity_pub_private_key_pem
  end

  sync_capability_secret =
    System.get_env("SYNC_CAPABILITY_SECRET") ||
      raise """
      environment variable SYNC_CAPABILITY_SECRET is missing.
      Set it to a high-entropy secret used only for short-lived sync capabilities.
      """

  if byte_size(sync_capability_secret) < 32 do
    raise "SYNC_CAPABILITY_SECRET must contain at least 32 bytes"
  end

  config :ansible_relay, :sync_capability_secret, sync_capability_secret

  community_notes_rater_hmac_secret =
    System.get_env("COMMUNITY_NOTES_RATER_HMAC_SECRET") ||
      raise """
      environment variable COMMUNITY_NOTES_RATER_HMAC_SECRET is missing.
      Set it to a high-entropy secret used only for host-scoped Community Notes rater keys.
      """

  if byte_size(community_notes_rater_hmac_secret) < 32 do
    raise "COMMUNITY_NOTES_RATER_HMAC_SECRET must contain at least 32 bytes"
  end

  config :ansible_relay,
         :community_notes_rater_hmac_secret,
         community_notes_rater_hmac_secret

  config :ansible_relay, :webauthn_rp_id, System.get_env("WEBAUTHN_RP_ID") || "elix.cool"

  config :ansible_relay,
         :webauthn_origin,
         System.get_env("WEBAUTHN_ORIGIN") || "https://elix.cool"

  # Human-readable handles belong to this Relay space only. A user keeps the
  # same DID when moving between spaces and may choose a different handle.
  config :ansible_relay,
         :identity_handle_domain,
         System.get_env("IDENTITY_HANDLE_DOMAIN") || "elix.cool"

  config :ansible_relay,
         :webauthn_sync_capability_required,
         env_bool.("WEBAUTHN_SYNC_CAPABILITY_REQUIRED", false)

  # Remains off in production until the private-board protocol has completed
  # its independent cryptographic review. Dev/test can opt in explicitly.
  config :ansible_relay,
         :encrypted_boards_enabled,
         env_bool.("ENCRYPTED_BOARDS_ENABLED", false)

  forum_host_base_url =
    System.get_env("FORUM_HOST_BASE_URL") ||
      raise """
      environment variable FORUM_HOST_BASE_URL is missing.
      Set FORUM_HOST_BASE_URL to the public base URL for hosted forum content.
      """

  config :ansible_relay, :forum_host_base_url, forum_host_base_url

  issuer_did =
    System.get_env("ISSUER_DID") ||
      raise """
      environment variable ISSUER_DID is missing.
      Set ISSUER_DID to the trusted production VC issuer DID.
      """

  issuer_public_key_hex =
    System.get_env("ISSUER_PUBLIC_KEY_HEX") ||
      raise """
      environment variable ISSUER_PUBLIC_KEY_HEX is missing.
      Set ISSUER_PUBLIC_KEY_HEX to the trusted production VC issuer Ed25519 public key.
      """

  unless Regex.match?(~r/\A[0-9a-fA-F]{64}\z/, issuer_public_key_hex) do
    raise """
    environment variable ISSUER_PUBLIC_KEY_HEX must be a 64-character Ed25519 hex public key.
    """
  end

  normalized_issuer_key = String.downcase(issuer_public_key_hex)

  # Reject known dev/placeholder sentinels: an all-zeros or all-ones key passes
  # the hex format check but is never a real trust anchor. Also decode-validate
  # it as a 32-byte Ed25519 public key (OTP has no cheap curve-point check
  # without a NIF; rejecting the sentinels + confirming a 32-byte decode is the
  # least we can do to stop a release trusting a dev key).
  all_zeros = String.duplicate("0", 64)
  all_ones = String.duplicate("f", 64)

  if normalized_issuer_key in [all_zeros, all_ones] do
    raise """
    environment variable ISSUER_PUBLIC_KEY_HEX is a known dev/placeholder sentinel
    (all-zeros or all-ones). Set it to the real production VC issuer public key.
    """
  end

  case Base.decode16(normalized_issuer_key, case: :lower) do
    {:ok, raw} when byte_size(raw) == 32 ->
      :ok

    _ ->
      raise """
      environment variable ISSUER_PUBLIC_KEY_HEX must decode to a 32-byte Ed25519 public key.
      """
  end

  config :ansible_relay, :trusted_vc_issuers, [
    %{did: issuer_did, public_key_hex: String.downcase(issuer_public_key_hex)}
  ]

  # Phase 2.3 — op snapshot signing key (32-byte Ed25519 seed, 64 hex chars).
  # Required in prod: if unset the relay would derive a per-node dev key (see
  # SnapshotSigner.derived_dev_keypair/0) that is neither stable nor operator-
  # controlled, so published snapshots could not be verified across nodes or a
  # redeploy. Raise at boot rather than warn.
  snapshot_signing_key_hex =
    System.get_env("ANSIBLE_RELAY_SNAPSHOT_SIGNING_KEY_HEX") ||
      raise """
      environment variable ANSIBLE_RELAY_SNAPSHOT_SIGNING_KEY_HEX is missing.
      Set it to a 32-byte Ed25519 snapshot signing seed in hex (64 chars) so
      snapshots are signed by a stable, operator-controlled key.
      """

  unless Regex.match?(~r/\A[0-9a-fA-F]{64}\z/, snapshot_signing_key_hex) do
    raise """
    environment variable ANSIBLE_RELAY_SNAPSHOT_SIGNING_KEY_HEX must be a
    64-character Ed25519 seed in hex (32 bytes).
    """
  end

  config :ansible_relay, :snapshot_signing_key_hex, String.downcase(snapshot_signing_key_hex)

  # Finding 4 — dev-signature bypass must never be reachable in prod. These
  # flags are false in config.exs and true in dev.exs; a config regression that
  # left either true would let "dev-signature-"/dev identity signatures through.
  # Fail loudly at boot rather than run with the bypass latent.
  if Application.get_env(:ansible_relay, :allow_dev_publication_signatures, false) do
    raise "allow_dev_publication_signatures must be false in production"
  end

  if Application.get_env(:ansible_relay, :allow_dev_identity_signatures, false) do
    raise "allow_dev_identity_signatures must be false in production"
  end

  if Application.get_env(:ansible_relay, :allow_dev_zkp_proofs, false) do
    raise "allow_dev_zkp_proofs must be false in production"
  end

  if Application.get_env(:ansible_relay, :allow_unverified_hosted_auth, false) do
    raise "allow_unverified_hosted_auth must be false in production"
  end

  # P0 — the dev ZKP verification-key placeholders in config.exs
  # ("sha256:dev-vk-hash-placeholder", "sha256:dev-passport-v1-placeholder")
  # must never be active trust anchors in a production release. The Phase 1 ZKP
  # challenge/anchor flow is retired (no code consumes :zkp_verification_keys
  # today), so prod boots with NO active keys — overriding config.exs — unless
  # the operator explicitly supplies audited entries via
  # ANSIBLE_RELAY_ZKP_VERIFICATION_KEYS (JSON array of
  # {"version","hash":"sha256:<64 hex>","status":"active"|"retired"}).
  # Placeholder or malformed entries raise at boot (fail closed); see
  # AnsibleRelay.Config.ZkpVerificationKeys.
  config :ansible_relay,
         :zkp_verification_keys,
         AnsibleRelay.Config.ZkpVerificationKeys.load_prod!(
           System.get_env("ANSIBLE_RELAY_ZKP_VERIFICATION_KEYS")
         )

  # Phase 2.3 — op retention window in days. Unset = :infinity (never prune).
  case System.get_env("ANSIBLE_RELAY_SNAPSHOT_RETENTION_DAYS") do
    nil -> :ok
    value -> config :ansible_relay, :snapshot_retention_days, String.to_integer(value)
  end

  # Shared cross-instance abuse limiter (Redis). Without it, rate limits are
  # per-instance (looser behind a load balancer).
  case System.get_env("REDIS_URL") do
    nil ->
      :ok

    redis_url ->
      config :ansible_relay, :abuse_limiter_redis_url, redis_url
      config :ansible_relay, :abuse_limiter_adapter, AnsibleRelay.AbuseDetector.Redis
  end

  # V3 Phase 1 — hosted_custody AES-256-GCM master key (fail-closed if enabled
  # or unset in prod; must be >= 32 bytes).
  case System.get_env("HOSTED_CUSTODY_MASTER_KEY") do
    key when is_binary(key) and byte_size(key) >= 32 ->
      config :ansible_relay, :hosted_custody_master_key, key

    nil ->
      config :ansible_relay, :hosted_custody_master_key, nil

    _ ->
      raise "HOSTED_CUSTODY_MASTER_KEY must contain at least 32 bytes"
  end

  config :ansible_relay, :community_authorization_key, System.get_env("ELIX_CV_AUTH_KEY")

  # V3 Phase 1 — P0 ClientIntegrityVerifier production settings.
  # allow_dev_bypass is hard-forced to false in prod.
  app_attest_root_ca_der =
    case System.get_env("APPLE_APP_ATTEST_ROOT_CA_DER_B64") do
      nil -> nil
      "" -> nil
      b64 -> Base.decode64!(String.trim(b64))
    end

  config :ansible_relay, :client_integrity,
    enabled: env_bool.("CLIENT_INTEGRITY_ENABLED", true),
    allow_dev_bypass: false,
    challenge_ttl_seconds: env_int.("CLIENT_INTEGRITY_CHALLENGE_TTL_SECONDS", 300),
    ios_app_attest: [
      app_id: System.get_env("APPLE_APP_ATTEST_APP_ID"),
      root_ca_der: app_attest_root_ca_der,
      allow_dev_environment: false
    ],
    android_play_integrity: [
      package_name: System.get_env("ANDROID_PLAY_INTEGRITY_PACKAGE"),
      allowed_cert_digests: split_csv.(System.get_env("ANDROID_PLAY_INTEGRITY_CERT_DIGESTS", "")),
      access_token: System.get_env("ANDROID_PLAY_INTEGRITY_ACCESS_TOKEN")
    ],
    web_recaptcha: [
      project_id: System.get_env("RECAPTCHA_PROJECT_ID"),
      site_key: System.get_env("RECAPTCHA_SITE_KEY"),
      min_score:
        case Float.parse(System.get_env("RECAPTCHA_MIN_SCORE", "0.5")) do
          {score, ""} when score > 0 and score <= 1 -> score
          _ -> raise "RECAPTCHA_MIN_SCORE must be greater than 0 and at most 1"
        end,
      allowed_hostnames: split_csv.(System.get_env("RECAPTCHA_ALLOWED_HOSTNAMES", ""))
    ]

  config :ansible_relay, :verification_service,
    base_url: System.get_env("VERIFICATION_SERVICE_URL"),
    service_token: System.get_env("VERIFICATION_SERVICE_TOKEN"),
    sms_enabled: env_bool.("SMS_VERIFICATION_ENABLED", true)

  config :ansible_relay, :verification_events_token, System.get_env("VERIFICATION_EVENTS_TOKEN")

  # Multi-node Erlang clustering (e.g. GKE). Set LIBCLUSTER_HOSTS to a
  # comma-separated list of full node names to connect via epmd. Unset = single
  # node (Cloud Run scales statelessly over shared PostgreSQL).
  case System.get_env("LIBCLUSTER_HOSTS") do
    nil ->
      :ok

    hosts ->
      nodes =
        hosts
        |> String.split(",", trim: true)
        |> Enum.map(&(&1 |> String.trim() |> String.to_atom()))

      config :libcluster,
        topologies: [
          relay: [
            strategy: Cluster.Strategy.Epmd,
            config: [hosts: nodes]
          ]
        ]
  end
end

# Hourly overdue report check. Defaults: enabled in prod/dev, disabled in test.
# Invalid values disable only this background check, not the whole Relay.
overdue_names = [
  "ELIX_SAFETY_OVERDUE_CHECK_ENABLED",
  "ELIX_SAFETY_OVERDUE_CHECK_INTERVAL_MS",
  "ELIX_SAFETY_OVERDUE_CHECK_JITTER_MS"
]

if Enum.any?(overdue_names, fn name -> System.get_env(name) != nil end) do
  overdue_base =
    [enabled: config_env() != :test, interval_ms: 3_600_000, jitter_ms: 0]

  overdue_int = fn name, default ->
    case System.get_env(name) do
      nil ->
        default

      value ->
        case Integer.parse(String.trim(value)) do
          {n, ""} -> n
          _ -> :invalid
        end
    end
  end

  overdue_enabled =
    case System.get_env("ELIX_SAFETY_OVERDUE_CHECK_ENABLED") do
      nil ->
        overdue_base[:enabled]

      value ->
        case String.downcase(String.trim(value)) do
          v when v in ["1", "true", "yes", "on"] -> true
          v when v in ["0", "false", "no", "off"] -> false
          _ -> :invalid
        end
    end

  config :ansible_relay, :safety_overdue_check,
    enabled: overdue_enabled,
    interval_ms:
      overdue_int.("ELIX_SAFETY_OVERDUE_CHECK_INTERVAL_MS", overdue_base[:interval_ms]),
    jitter_ms: overdue_int.("ELIX_SAFETY_OVERDUE_CHECK_JITTER_MS", overdue_base[:jitter_ms])
end
