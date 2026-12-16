defmodule AnsibleRelay.DidAccountCache do
  @moduledoc """
  ETS-backed cache for V2.0 Passkeys/did:plc accounts.

  Three ETS tables:
    :did_account_cache   — DID → entry map (read_concurrency: true)
    :handle_index        — handle → DID (for handle-based lookups)
    :registration_nonces — public_key_hex → {nonce, expires_at} (TTL: 5 minutes)
    :pending_handles     — handle → public_key_hex while registration is pending
    :nostr_binding_cache — Nostr pubkey → short-lived holder DID trust binding
  """

  use GenServer
  import Ecto.Query
  require Logger

  alias AnsibleRelay.{Repo, Db.DidAccount, Db.DidElixMigration, Db.IdentityAnchor, Db.VerifiedDid}

  @table :did_account_cache
  @handle_table :handle_index
  @nonce_table :registration_nonces
  @pending_handle_table :pending_handles
  @nostr_binding_table :nostr_binding_cache
  @nonce_ttl_seconds 300

  # --- Public API ---

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Store a DID account entry, indexed by handle. Write-through to PostgreSQL."
  def put(did, public_key_hex, handle, opts \\ []) do
    ttl_seconds =
      Keyword.get(
        opts,
        :ttl_seconds,
        Application.get_env(:ansible_relay, :did_account_cache_ttl_seconds, 7_776_000)
      )

    now = DateTime.utc_now()
    expiry = Keyword.get(opts, :expires_at) || DateTime.add(now, ttl_seconds, :second)
    pds_endpoint = Keyword.get(opts, :pds_endpoint, "https://elix.cool")
    reputation_tier = Keyword.get(opts, :reputation_tier, "basic")
    signing_algorithm = Keyword.get(opts, :signing_algorithm, "ed25519")
    key_version = Keyword.get(opts, :key_version, 1)
    persist_accounts? = Application.get_env(:ansible_relay, :persist_did_accounts, true)

    entry = %{
      public_key_hex: public_key_hex,
      signing_algorithm: signing_algorithm,
      key_version: key_version,
      handle: handle,
      pds_endpoint: pds_endpoint,
      reputation_tier: reputation_tier,
      registered_at: now,
      expires_at: expiry
    }

    :ets.insert(@table, {did, entry})

    # A completed did:elix migration makes the v1 DID authoritative for
    # routing. Older clients can still refresh the retained legacy account;
    # never let that refresh move the shared handle index back to the legacy
    # alias or a later v1 re-anchor will be misclassified as duplicate_did.
    handle_did = if persist_accounts?, do: canonical_did_for_account(did), else: did
    :ets.insert(@handle_table, {handle, handle_did})

    if persist_accounts? do
      Repo.insert(
        %DidAccount{
          did: did,
          public_key_hex: public_key_hex,
          signing_algorithm: signing_algorithm,
          key_version: key_version,
          handle: handle,
          pds_endpoint: pds_endpoint,
          reputation_tier: reputation_tier,
          registered_at: now,
          expires_at: expiry
        },
        on_conflict:
          {:replace,
           [
             :public_key_hex,
             :signing_algorithm,
             :key_version,
             :handle,
             :pds_endpoint,
             :reputation_tier,
             :expires_at
           ]},
        conflict_target: :did
      )
    end

    :ok
  end

  @doc """
  Look up a DID. Returns `{:ok, entry}`, `:not_found`, or `{:error, :unavailable}`.

  A genuine "no such DID" is `:not_found`. A DB/infrastructure outage is
  `{:error, :unavailable}` — distinct so request paths that would otherwise 401
  an authenticated write (e.g. XRPC createRecord) can return a retryable 503
  instead of prompting a destructive client re-anchor during a Postgres blip.
  """
  def get(did) do
    case :ets.lookup(@table, did) do
      [{^did, entry}] -> {:ok, entry}
      [] -> get_from_db(did)
    end
  end

  # ETS is in-memory and empty after a restart/redeploy, but `put/4` writes the
  # account through to `did_accounts`. Rehydrate from that row on an ETS miss
  # (and repopulate ETS) so anchored DIDs survive a redeploy — otherwise every
  # createRecord/op would 401 unregistered_did until the client re-anchors.
  # Mirrors IdentityCache's DB fallback.
  defp get_from_db(did) do
    case Repo.get(DidAccount, did) do
      nil ->
        get_from_migration(did)

      %DidAccount{} = account ->
        entry = %{
          public_key_hex: account.public_key_hex,
          signing_algorithm: account.signing_algorithm || "ed25519",
          key_version: account.key_version || 1,
          handle: account.handle,
          pds_endpoint: account.pds_endpoint,
          reputation_tier: account.reputation_tier,
          registered_at: account.registered_at,
          expires_at: account.expires_at
        }

        :ets.insert(@table, {did, entry})

        if is_binary(account.handle) do
          :ets.insert(
            @handle_table,
            {account.handle, canonical_did_for_account(did)}
          )
        end

        {:ok, entry}
    end
  rescue
    # A cache lookup must never crash request handling, but a DB error is an
    # outage — not a missing row. Surface it as :unavailable so callers on a
    # destructive write path can 503 rather than falsely 401 "unregistered_did".
    _ -> {:error, :unavailable}
  end

  # The durable legacy account row is retained for provenance. Once a
  # dual-signed migration exists, project its handle/trust metadata through the
  # active v1 anchor so new writes and routing use the canonical v1 DID without
  # rewriting historical account state.
  defp get_from_migration(v1_did) do
    query =
      from(m in DidElixMigration,
        join: legacy in DidAccount,
        on: legacy.did == m.legacy_did,
        join: anchor in IdentityAnchor,
        on: anchor.did == m.v1_did and anchor.state == "active",
        where: m.state == "completed" and m.v1_did == ^v1_did,
        select: {legacy, anchor}
      )

    case Repo.one(query) do
      nil ->
        :not_found

      {%DidAccount{} = legacy, %IdentityAnchor{} = anchor} ->
        entry = %{
          public_key_hex: anchor.identity_key,
          signing_algorithm: anchor.identity_key_algorithm || "ed25519",
          key_version: legacy.key_version || 1,
          handle: legacy.handle,
          pds_endpoint: legacy.pds_endpoint,
          reputation_tier: legacy.reputation_tier,
          registered_at: legacy.registered_at,
          expires_at: legacy.expires_at
        }

        :ets.insert(@table, {v1_did, entry})
        :ets.insert(@handle_table, {legacy.handle, v1_did})
        {:ok, entry}
    end
  end

  @doc "Returns true if the DID is registered and not expired."
  def active?(did) do
    case get(did) do
      {:ok, %{expires_at: expires_at}} ->
        DateTime.compare(DateTime.utc_now(), expires_at) == :lt

      _ ->
        false
    end
  end

  @doc "Look up a DID by handle. Returns {:ok, did} or :not_found."
  def get_by_handle(handle) do
    case :ets.lookup(@handle_table, handle) do
      [{^handle, did}] ->
        {:ok, did}

      [] ->
        # Same redeploy rehydration as get/1: fall back to the persisted row.
        try do
          case Repo.get_by(DidAccount, handle: handle) do
            nil ->
              :not_found

            %DidAccount{did: did} ->
              canonical_did = canonical_did_for_account(did)

              case get_from_db(canonical_did) do
                {:ok, _entry} -> {:ok, canonical_did}
                other -> other
              end
          end
        rescue
          _ -> :not_found
        end
    end
  end

  defp canonical_did_for_account(did) do
    Repo.one(
      from(m in DidElixMigration,
        where: m.state == "completed" and m.legacy_did == ^did,
        select: m.v1_did
      )
    ) ||
      did
  end

  @doc "Return the public key hex for a DID, or nil."
  def public_key_hex(did) do
    case get(did) do
      {:ok, %{public_key_hex: pkh}} -> pkh
      _ -> nil
    end
  end

  @doc "Verify a signature with the algorithm recorded for the DID account."
  def verify_signature(did, message, signature_hex) do
    case get(did) do
      {:ok, entry} ->
        AnsibleRelay.SigVerifier.verify_identity(
          Map.get(entry, :signing_algorithm, "ed25519"),
          entry.public_key_hex,
          message,
          signature_hex
        )

      _ ->
        false
    end
  end

  @doc "Atomically rotate the verification key in both durable identity rows."
  def rotate_key(did, expected_version, public_key_hex, signing_algorithm) do
    result =
      Repo.transaction(fn ->
        {account_count, _} =
          Repo.update_all(
            from(a in DidAccount,
              where: a.did == ^did and a.key_version == ^expected_version
            ),
            set: [
              public_key_hex: public_key_hex,
              signing_algorithm: signing_algorithm,
              key_version: expected_version + 1
            ]
          )

        if account_count != 1, do: Repo.rollback(:stale_key_version)

        {verified_count, _} =
          Repo.update_all(
            from(v in VerifiedDid,
              where: v.did == ^did and v.key_version == ^expected_version
            ),
            set: [
              public_key_hex: public_key_hex,
              signing_algorithm: signing_algorithm,
              key_version: expected_version + 1
            ]
          )

        if verified_count != 1, do: Repo.rollback(:identity_cache_missing)
        :ok
      end)

    case result do
      {:ok, :ok} ->
        :ets.delete(@table, did)
        :ets.delete(:verified_did_cache, did)
        get(did)

      {:error, reason} ->
        {:error, reason}
    end
  rescue
    _ -> {:error, :unavailable}
  end

  @doc "Return the reputation tier for a DID, defaulting to \"basic\"."
  def reputation_tier(did) do
    case get(did) do
      {:ok, %{reputation_tier: tier}} when is_binary(tier) -> tier
      _ -> "basic"
    end
  end

  @doc false
  def reputation_tiers(dids) do
    {hits, missing} =
      Enum.reduce(dids, {%{}, []}, fn did, {hits, missing} ->
        case :ets.lookup(@table, did) do
          [{^did, entry}] -> {Map.put(hits, did, entry[:reputation_tier] || "basic"), missing}
          [] -> {hits, [did | missing]}
        end
      end)

    direct =
      Repo.all(
        from(d in DidAccount,
          where: d.did in ^missing,
          select: {d.did, d.reputation_tier}
        )
      )
      |> Map.new()

    remaining = Enum.reject(missing, &Map.has_key?(direct, &1))

    migrated =
      Repo.all(
        from(m in DidElixMigration,
          join: legacy in DidAccount,
          on: legacy.did == m.legacy_did,
          join: a in IdentityAnchor,
          on: a.did == m.v1_did and a.state == "active",
          where: m.state == "completed" and m.v1_did in ^remaining,
          select: {m.v1_did, legacy.reputation_tier}
        )
      )
      |> Map.new()

    Map.merge(hits, Map.merge(migrated, direct))
  end

  @doc "Clear all in-memory DID account state. Intended for tests."
  def reset do
    :ets.delete_all_objects(@table)
    :ets.delete_all_objects(@handle_table)
    :ets.delete_all_objects(@nonce_table)
    :ets.delete_all_objects(@pending_handle_table)
    :ets.delete_all_objects(@nostr_binding_table)
    :ok
  end

  @doc "Evict a DID and any known handle from the process-local read cache."
  def invalidate(did, handle \\ nil) when is_binary(did) do
    :ets.delete(@table, did)

    if is_binary(handle) do
      :ets.delete(@handle_table, handle)
    end

    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc "Store a short-lived relay-local Nostr pubkey trust binding."
  def put_nostr_binding(nostr_pubkey, holder_did, reputation_tier, opts \\ [])
      when is_binary(nostr_pubkey) and is_binary(holder_did) and is_binary(reputation_tier) do
    ttl_seconds =
      Keyword.get(
        opts,
        :ttl_seconds,
        Application.get_env(:ansible_relay, :nostr_binding_ttl_seconds, 300)
      )

    now = DateTime.utc_now()
    expires_at = Keyword.get(opts, :expires_at) || DateTime.add(now, ttl_seconds, :second)

    :ets.insert(
      @nostr_binding_table,
      {String.downcase(nostr_pubkey),
       %{
         holder_did: holder_did,
         reputation_tier: reputation_tier,
         bound_at: now,
         expires_at: expires_at
       }}
    )

    :ok
  end

  @doc "Look up an active relay-local Nostr pubkey trust binding."
  def get_nostr_binding(nostr_pubkey) when is_binary(nostr_pubkey) do
    key = String.downcase(nostr_pubkey)

    case :ets.lookup(@nostr_binding_table, key) do
      [{^key, %{expires_at: expires_at} = entry}] ->
        if DateTime.compare(DateTime.utc_now(), expires_at) == :lt do
          {:ok, entry}
        else
          :ets.delete(@nostr_binding_table, key)
          :not_found
        end

      [] ->
        :not_found
    end
  end

  def get_nostr_binding(_nostr_pubkey), do: :not_found

  @doc "Issue a registration nonce for a public key (TTL: 5 minutes)."
  def issue_nonce(public_key_hex, handle) when is_binary(public_key_hex) and is_binary(handle) do
    now = DateTime.utc_now()

    case pending_nonce(public_key_hex, handle, now) do
      {:ok, existing} ->
        {:ok, existing}

      :available ->
        expires_at = DateTime.add(now, @nonce_ttl_seconds, :second)
        nonce = random_nonce()
        entry = %{nonce: nonce, expires_at: expires_at, handle: handle}

        :ets.insert(@nonce_table, {public_key_hex, entry})

        :ets.insert(
          @pending_handle_table,
          {handle, %{public_key_hex: public_key_hex, expires_at: expires_at}}
        )

        {:ok, entry}

      {:error, :handle_pending} = error ->
        error
    end
  end

  @doc "Consume a registration nonce exactly once. Returns :ok or {:error, reason}."
  def consume_nonce(public_key_hex, nonce, handle)
      when is_binary(public_key_hex) and is_binary(nonce) and is_binary(handle) do
    case :ets.lookup(@nonce_table, public_key_hex) do
      [{^public_key_hex, %{nonce: ^nonce, expires_at: expires_at, handle: ^handle}}] ->
        :ets.delete(@nonce_table, public_key_hex)
        :ets.delete(@pending_handle_table, handle)

        if DateTime.compare(DateTime.utc_now(), expires_at) == :lt do
          :ok
        else
          {:error, :expired_nonce}
        end

      [{^public_key_hex, %{nonce: ^nonce}}] ->
        {:error, :handle_mismatch}

      [{^public_key_hex, _entry}] ->
        {:error, :invalid_nonce}

      [] ->
        {:error, :invalid_nonce}
    end
  end

  def consume_nonce(public_key_hex, nonce) do
    case :ets.lookup(@nonce_table, public_key_hex) do
      [{^public_key_hex, %{handle: handle}}] -> consume_nonce(public_key_hex, nonce, handle)
      _ -> {:error, :invalid_nonce}
    end
  end

  # --- GenServer callbacks ---

  @impl true
  def init(_opts) do
    :ets.new(@table, [:set, :public, :named_table, read_concurrency: true])
    :ets.new(@handle_table, [:set, :public, :named_table])
    :ets.new(@nonce_table, [:set, :public, :named_table])
    :ets.new(@pending_handle_table, [:set, :public, :named_table])
    :ets.new(@nostr_binding_table, [:set, :public, :named_table, read_concurrency: true])
    Logger.info("DidAccountCache ETS tables created")
    {:ok, %{}}
  end

  defp pending_nonce(public_key_hex, handle, now) do
    case :ets.lookup(@pending_handle_table, handle) do
      [{^handle, %{public_key_hex: ^public_key_hex, expires_at: expires_at}}] ->
        if DateTime.compare(now, expires_at) == :lt do
          case :ets.lookup(@nonce_table, public_key_hex) do
            [
              {^public_key_hex, %{nonce: nonce, expires_at: ^expires_at, handle: ^handle}}
            ] ->
              {:ok, %{nonce: nonce, expires_at: expires_at, handle: handle}}

            _ ->
              {:error, :handle_pending}
          end
        else
          :ets.delete(@pending_handle_table, handle)
          :available
        end

      [{^handle, %{expires_at: expires_at}}] ->
        if DateTime.compare(now, expires_at) == :lt do
          {:error, :handle_pending}
        else
          :ets.delete(@pending_handle_table, handle)
          :available
        end

      [] ->
        :available
    end
  end

  defp random_nonce do
    32
    |> :crypto.strong_rand_bytes()
    |> Base.url_encode64(padding: false)
  end
end
