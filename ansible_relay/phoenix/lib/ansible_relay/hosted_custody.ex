defmodule AnsibleRelay.HostedCustody do
  @moduledoc """
  Server-assisted `hosted_custody` identity, session, and `did:elix` op-signing
  service for Ansible / Elix V3 (Constitution V2.0 Base Rule 1).

  Key invariants:
    * Generates a genuine Ed25519 keypair and derives a canonical,
      self-certifying v1 `did:elix:z...` via `AnsibleRelay.DidElix.derive_v1/1`.
    * Seals the 32-byte Ed25519 private key at rest with AES-256-GCM using the
      configured `HOSTED_CUSTODY_MASTER_KEY`.
    * Never silently downgrades an existing `self_custody` (`software` /
      `hardware`) DID or handle.
    * Anchors the hosted DID into `IdentityCache` and `DidAccountCache` so
      AppView's existing Ed25519 ingest re-verification validates Relay-signed
      Ops seamlessly and preserves full Credible Exit portability.
  """

  import Ecto.Query

  alias AnsibleRelay.{
    DidAccountCache,
    DidElix,
    IdentityCache,
    HostedQualifications,
    Repo,
    ReputationTier
  }

  alias AnsibleRelay.Db.{DidAccount, HostedAccount, HostedSession, IdentityAnchor}

  @default_session_ttl_seconds 30 * 24 * 3_600
  @default_scopes ~w(forum:read forum:post forum:reply forum:edit forum:delete forum:react board:create identity:display)
  @aes_iv_bytes 12
  @aes_tag_bytes 16
  @handle_regex ~r/\A[a-z0-9](?:[a-z0-9._-]{1,61}[a-z0-9])\z/

  @doc """
  Registers a new V3 `hosted_custody` account with a freshly minted canonical
  `did:elix:z...` identity.
  """
  def register(attrs) when is_map(attrs) do
    with {:ok, handle} <- normalize_handle(attrs["handle"] || attrs[:handle]),
         {:ok, auth_method} <- normalize_auth_method(attrs["auth_method"] || attrs[:auth_method]),
         {:ok, auth_subject} <-
           normalize_auth_subject(attrs["auth_subject"] || attrs[:auth_subject]),
         :ok <- ensure_handle_not_self_custody(handle),
         subject_hash <- hash_auth_subject(auth_method, auth_subject),
         {:ok, master_key} <- fetch_master_key() do
      {pub_key, priv_key} = :crypto.generate_key(:eddsa, :ed25519)
      pub_hex = Base.encode16(pub_key, case: :lower)
      nonce_hex = :crypto.strong_rand_bytes(32) |> Base.encode16(case: :lower)

      commitment = %{
        "method" => "did:elix",
        "method_version" => 1,
        "genesis_key" => pub_hex,
        "genesis_nonce" => nonce_hex
      }

      {:ok, did} = DidElix.derive_v1(commitment)
      encrypted_priv = encrypt_private_key(priv_key, did, master_key)

      account_attrs = %{
        did: did,
        handle: handle,
        auth_method: auth_method,
        auth_subject_hash: subject_hash,
        custody_class: "hosted_custody",
        trust_tier: 0,
        public_key_hex: pub_hex,
        encrypted_private_key: encrypted_priv,
        key_version: 1,
        genesis_commitment: commitment
      }

      case %HostedAccount{} |> HostedAccount.changeset(account_attrs) |> Repo.insert() do
        {:ok, %HostedAccount{} = account} ->
          account = HostedQualifications.effective(account)
          anchor_hosted_identity(account)
          {:ok, account}

        {:error, %Ecto.Changeset{errors: errors}} ->
          cond do
            Keyword.has_key?(errors, :handle) -> {:error, :handle_taken}
            Keyword.has_key?(errors, :auth_subject_hash) -> {:error, :account_already_exists}
            Keyword.has_key?(errors, :did) -> {:error, :duplicate_did}
            true -> {:error, :invalid_registration}
          end
      end
    end
  end

  @doc "Looks up an existing `hosted_custody` account by `(auth_method, auth_subject)`."
  def authenticate(attrs) when is_map(attrs) do
    with {:ok, auth_method} <- normalize_auth_method(attrs["auth_method"] || attrs[:auth_method]),
         {:ok, auth_subject} <-
           normalize_auth_subject(attrs["auth_subject"] || attrs[:auth_subject]) do
      subject_hash = hash_auth_subject(auth_method, auth_subject)

      case Repo.get_by(HostedAccount,
             auth_method: auth_method,
             auth_subject_hash: subject_hash
           ) do
        %HostedAccount{} = account ->
          account = HostedQualifications.effective(account)
          anchor_hosted_identity(account)
          {:ok, account}

        nil ->
          {:error, :account_not_found}
      end
    end
  end

  @doc "Issues a durable opaque session token for `account`."
  def create_session(%HostedAccount{} = account, client_type, integrity_platform, opts \\ []) do
    now = DateTime.utc_now()
    ttl = Keyword.get(opts, :ttl_seconds, @default_session_ttl_seconds)
    scopes = Keyword.get(opts, :scopes, @default_scopes)
    token = "elix_v3_" <> (:crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false))
    token_hash = hash_token(token)

    attrs = %{
      token_hash: token_hash,
      account_id: account.id,
      did: account.did,
      client_type: client_type || "web",
      integrity_platform: integrity_platform || "unknown",
      scopes: scopes,
      expires_at: DateTime.add(now, ttl, :second)
    }

    case %HostedSession{} |> HostedSession.changeset(attrs) |> Repo.insert() do
      {:ok, session} ->
        {:ok, %{session: session, token: token, session_id: short_session_id(token_hash)}}

      {:error, _changeset} ->
        {:error, :session_creation_failed}
    end
  end

  @doc "Resolves an active, non-expired, non-revoked session and its hosted account."
  def get_session(token), do: lookup_session(token, :anchor)

  # Home only consumes session identity. Signing paths retain key anchoring.
  def read_session(token), do: lookup_session(token, :read)

  defp lookup_session(token, mode) when is_binary(token) and byte_size(token) > 0 do
    token_hash = hash_token(token)
    now = DateTime.utc_now()

    query =
      from(s in HostedSession,
        join: a in HostedAccount,
        on: a.id == s.account_id,
        where:
          s.token_hash == ^token_hash and
            is_nil(s.revoked_at) and
            s.expires_at > ^now,
        select: {s, a}
      )

    case Repo.one(query) do
      {session, account} ->
        account = HostedQualifications.effective(account)
        if mode == :anchor, do: anchor_hosted_identity(account)
        {:ok, %{session: session, account: account, session_id: short_session_id(token_hash)}}

      nil ->
        {:error, :invalid_session}
    end
  end

  defp lookup_session(_, _), do: {:error, :invalid_session}

  @doc "Revokes an active session token."
  def revoke_session(token) when is_binary(token) and byte_size(token) > 0 do
    token_hash = hash_token(token)
    now = DateTime.utc_now()

    case Repo.get(HostedSession, token_hash) do
      nil ->
        {:error, :not_found}

      session ->
        session
        |> HostedSession.changeset(%{revoked_at: now})
        |> Repo.update()
    end
  end

  def revoke_session(_), do: {:error, :not_found}

  @doc """
  Trusted internal compatibility setter for explicit full qualification replacement.
  Verification callbacks use source-specific grants instead. Login never calls
  this function and never changes qualification lifetime.
  """
  def set_trust_tier(did, tier, opts \\ []) when is_binary(did) and tier in [0, 1, 2] do
    if tier == 0 do
      HostedQualifications.clear(did)
    else
      attrs = if tier == 2, do: Keyword.get(opts, :verified_attributes, []), else: []

      HostedQualifications.grant(
        did,
        "legacy",
        tier,
        Keyword.put(opts, :verified_attributes, attrs)
      )
    end
  end

  @doc """
  Signs a canonical op map (`author_did`, `entity_id`, `entity_type`, `op_id`,
  `op_type`, `payload`) on behalf of a `hosted_custody` account.

  Fails closed if the account has migrated to `self_custody` (`exported_at` set
  or private key absent).
  """
  def sign_op(%HostedAccount{} = account, op_params) when is_map(op_params) do
    sign_message(account, canonical_op_signing_payload(op_params))
  end

  @doc "Signs the domain-separated current publication document, without constructing an Op."
  def sign_publication(%HostedAccount{} = account, %{"type" => "elix.publication.v1"} = document) do
    sign_message(account, canonical_publication(document))
  end

  def canonical_publication(document), do: canonical_json(document)

  defp sign_message(account, message) do
    cond do
      account.custody_class != "hosted_custody" or not is_nil(account.exported_at) ->
        {:error, :self_custody_required}

      not is_binary(account.encrypted_private_key) ->
        {:error, :hosted_key_unavailable}

      true ->
        with {:ok, master_key} <- fetch_master_key(),
             {:ok, priv_key} <-
               decrypt_private_key(account.encrypted_private_key, account.did, master_key) do
          sig_bytes = :crypto.sign(:eddsa, :none, message, [priv_key, :ed25519])
          {:ok, Base.encode16(sig_bytes, case: :lower)}
        end
    end
  end

  @doc "Canonical op signing payload — byte-for-byte identical to `OpsController.signing_payload/1`."
  def canonical_op_signing_payload(params) do
    %{
      "author_did" => params["author_did"] || params[:author_did],
      "entity_id" => params["entity_id"] || params[:entity_id],
      "entity_type" => params["entity_type"] || params[:entity_type],
      "op_id" => params["op_id"] || params[:op_id],
      "op_type" => params["op_type"] || params[:op_type],
      "payload" => params["payload"] || params[:payload]
    }
    |> canonical_json()
  end

  @doc "Validates a handle and ensures it is available and not reserved by a self-custody identity."
  def validate_available_handle(handle) do
    with {:ok, normalized} <- normalize_handle(handle),
         :ok <- ensure_handle_not_self_custody(normalized) do
      {:ok, normalized}
    end
  end

  @doc "Normalizes a handle string without checking DB availability."
  def normalize_handle_value(handle), do: normalize_handle(handle)

  @doc "Public account summary returned to Thin Clients (never contains secrets)."
  def public_account_view(%HostedAccount{} = account) do
    account = HostedQualifications.refresh(account)

    %{
      id: account.id,
      did: account.did,
      handle: account.handle,
      custody_class: account.custody_class,
      trust_tier: account.trust_tier,
      verified_attributes: account.verified_attributes || [],
      qualification_failures:
        HostedQualifications.failure_details(account).qualification_failures,
      reputation_tier: ReputationTier.from_trust_tier(account.trust_tier),
      public_key_hex: account.public_key_hex,
      signing_algorithm: "ed25519",
      exported: not is_nil(account.exported_at)
    }
  end

  # --- Internal Helpers ---

  # Anchors the hosted DID in IdentityCache & DidAccountCache so OpStore,
  # PostingGate, and AppView Ed25519 re-verification work seamlessly.
  defp anchor_hosted_identity(%HostedAccount{} = account) do
    rep_tier = ReputationTier.from_trust_tier(account.trust_tier)

    IdentityCache.put(
      account.did,
      account.public_key_hex,
      "hosted:" <> account.did,
      nil,
      "ed25519"
    )

    DidAccountCache.put(account.did, account.public_key_hex, account.handle,
      reputation_tier: rep_tier,
      signing_algorithm: "ed25519",
      key_version: account.key_version
    )

    :ok
  end

  # Base Rule 1 non-downgrade guard: never allow registering a hosted_custody
  # account over a handle already claimed by a self_custody account.
  defp ensure_handle_not_self_custody(handle) do
    existing_hosted = Repo.exists?(from(a in HostedAccount, where: a.handle == ^handle))

    existing_self_custody =
      Repo.exists?(from(d in DidAccount, where: d.handle == ^handle)) or
        Repo.exists?(
          from(a in IdentityAnchor,
            where: a.handle == ^handle and a.custody_class != "hosted_custody"
          )
        )

    cond do
      existing_hosted -> {:error, :handle_taken}
      existing_self_custody -> {:error, :self_custody_handle_protected}
      true -> :ok
    end
  end

  defp normalize_handle(handle) when is_binary(handle) do
    normalized = handle |> String.trim() |> String.downcase()

    if Regex.match?(@handle_regex, normalized) do
      {:ok, normalized}
    else
      {:error, :invalid_handle}
    end
  end

  defp normalize_handle(_), do: {:error, :invalid_handle}

  defp normalize_auth_method(method) when method in ~w(passkey email oauth), do: {:ok, method}
  defp normalize_auth_method(_), do: {:error, :invalid_auth_method}

  defp normalize_auth_subject(subject) when is_binary(subject) do
    trimmed = String.trim(subject)

    if byte_size(trimmed) >= 3 and byte_size(trimmed) <= 256 do
      {:ok, String.downcase(trimmed)}
    else
      {:error, :invalid_auth_subject}
    end
  end

  defp normalize_auth_subject(_), do: {:error, :invalid_auth_subject}

  @allowed_verified_attributes ~w(twn_citizen age_18_plus)

  def normalize_verified_attributes(attrs) when is_list(attrs) do
    attrs
    |> Enum.map(&to_string/1)
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&(&1 in @allowed_verified_attributes))
    |> Enum.uniq()
    |> Enum.sort()
  end

  def normalize_verified_attributes(_), do: []

  defp hash_auth_subject(auth_method, subject) do
    secret = auth_subject_hmac_secret()

    :crypto.mac(:hmac, :sha256, secret, "elix:hosted_auth:v1:" <> auth_method <> ":" <> subject)
    |> Base.encode16(case: :lower)
  end

  defp hash_token(token) do
    :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)
  end

  defp short_session_id(token_hash), do: String.slice(token_hash, 0, 16)

  defp encrypt_private_key(priv_key, did, master_key) do
    iv = :crypto.strong_rand_bytes(@aes_iv_bytes)
    aad = "elix:hosted_custody:v1:" <> did

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(
        :aes_256_gcm,
        master_key,
        iv,
        priv_key,
        aad,
        @aes_tag_bytes,
        true
      )

    <<1, iv::binary-size(@aes_iv_bytes), tag::binary-size(@aes_tag_bytes), ciphertext::binary>>
  end

  defp decrypt_private_key(
         <<1, iv::binary-size(@aes_iv_bytes), tag::binary-size(@aes_tag_bytes),
           ciphertext::binary>>,
         did,
         master_key
       ) do
    aad = "elix:hosted_custody:v1:" <> did

    case :crypto.crypto_one_time_aead(
           :aes_256_gcm,
           master_key,
           iv,
           ciphertext,
           aad,
           tag,
           false
         ) do
      plaintext when is_binary(plaintext) and byte_size(plaintext) == 32 ->
        {:ok, plaintext}

      _ ->
        {:error, :hosted_key_decrypt_failed}
    end
  end

  defp decrypt_private_key(_, _, _), do: {:error, :hosted_key_decrypt_failed}

  defp fetch_master_key do
    case Application.get_env(:ansible_relay, :hosted_custody_master_key) do
      secret when is_binary(secret) and byte_size(secret) >= 32 ->
        {:ok, :crypto.hash(:sha256, secret)}

      _ ->
        {:error, :hosted_custody_unconfigured}
    end
  end

  defp auth_subject_hmac_secret do
    Application.get_env(:ansible_relay, :hosted_custody_master_key) ||
      "dev-only-hosted-custody-master-key-change-in-production"
  end

  defp canonical_json(value) when is_map(value) do
    entries =
      value
      |> Enum.map(fn {key, entry_value} -> {to_string(key), entry_value} end)
      |> Enum.sort_by(fn {key, _entry_value} -> key end)
      |> Enum.map(fn {key, entry_value} ->
        Jason.encode!(key) <> ":" <> canonical_json(entry_value)
      end)

    "{" <> Enum.join(entries, ",") <> "}"
  end

  defp canonical_json(value) when is_list(value) do
    "[" <> Enum.map_join(value, ",", &canonical_json/1) <> "]"
  end

  defp canonical_json(value), do: Jason.encode!(value)
end
