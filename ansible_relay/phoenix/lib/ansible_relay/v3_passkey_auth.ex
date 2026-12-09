defmodule AnsibleRelay.V3PasskeyAuth do
  @moduledoc """
  V3.1 WebAuthn Passkey authentication for `hosted_custody` accounts.

  Supports:
    * On-device biometrics (FaceID / TouchID / Windows Hello / Android Biometrics)
    * Native WebAuthn Hybrid Transport (caBLE) cross-device QR Code login and
      registration — `authenticatorAttachment` is deliberately omitted from
      `authenticatorSelection` so desktop browsers natively offer "Use a phone
      or tablet" QR Code without custom pairing protocols.
    * Discoverable credentials (`residentKey: "preferred"`) so users can sign
      in on any device without typing a handle first.
  """

  import Ecto.Query

  alias AnsibleRelay.{HostedCustody, Repo}
  alias AnsibleRelay.Db.{HostedAccount, HostedPasskeyCredential, HostedWebauthnChallenge}

  @challenge_ttl 120
  @default_transports ["hybrid", "internal"]

  @doc """
  Starts a V3 Passkey registration ceremony for a new `handle`.

  Validates handle format and availability (including Base Rule 1
  `self_custody` protection) before creating a single-use WebAuthn challenge.
  """
  def register_options(handle) do
    with {:ok, normalized_handle} <- HostedCustody.validate_available_handle(handle) do
      challenge =
        Wax.new_registration_challenge(
          origin: allowed_origins(),
          rp_id: rp_id(),
          timeout: @challenge_ttl,
          user_verification: "preferred",
          verify_trust_root: false
        )

      row = persist_challenge("register", normalized_handle, challenge)

      {:ok,
       %{
         "challenge_id" => row.challenge_id,
         "rp_id" => rp_id(),
         "expires_at" => DateTime.to_iso8601(row.expires_at),
         "publicKey" => %{
           "challenge" => b64(challenge.bytes),
           "rp" => %{"id" => rp_id(), "name" => "Elix"},
           "user" => %{
             "id" => b64(:crypto.hash(:sha256, "elix:v3_passkey_user:" <> normalized_handle)),
             "name" => normalized_handle,
             "displayName" => normalized_handle
           },
           "pubKeyCredParams" => [
             %{"type" => "public-key", "alg" => -7},
             %{"type" => "public-key", "alg" => -257}
           ],
           "timeout" => @challenge_ttl * 1000,
           "attestation" => "none",
           # Deliberately omit `authenticatorAttachment` so OS/browsers offer
           # both FaceID/TouchID AND native Hybrid Transport cross-device QR!
           "authenticatorSelection" => %{
             "residentKey" => "preferred",
             "userVerification" => "preferred"
           },
           "excludeCredentials" => []
         }
       }}
    end
  end

  @doc """
  Verifies a WebAuthn registration attestation, creates the `hosted_custody`
  `did:elix` account, and binds the Passkey public key.
  """
  def verify_register(challenge_id, credential, opts \\ [])

  def verify_register(challenge_id, credential, opts)
      when is_binary(challenge_id) and is_map(credential) do
    with {:ok, challenge_row, challenge} <- take_challenge(challenge_id, "register"),
         {:ok, raw_id} <- decode64(credential["rawId"] || credential["id"]),
         {:ok, client_data} <- decode64(get_in(credential, ["response", "clientDataJSON"])),
         {:ok, attestation} <- decode64(get_in(credential, ["response", "attestationObject"])),
         {:ok, {auth_data, _att_result}} <- Wax.register(attestation, client_data, challenge),
         attested when not is_nil(attested) <- auth_data.attested_credential_data,
         true <- attested.credential_id == raw_id,
         nil <- Repo.get(HostedPasskeyCredential, raw_id) do
      transports = normalize_transports(credential)
      label = Keyword.get(opts, :label) || credential["label"] || "Passkey"
      initial_sign_count = auth_data.sign_count || 0

      Repo.transaction(fn ->
        case HostedCustody.register(%{
               handle: challenge_row.handle,
               auth_method: "passkey",
               auth_subject: "pk:" <> b64(raw_id)
             }) do
          {:ok, %HostedAccount{} = account} ->
            cred_attrs = %{
              credential_id: raw_id,
              account_id: account.id,
              account_did: account.did,
              cose_key: :erlang.term_to_binary(attested.credential_public_key),
              sign_count: initial_sign_count,
              transports: transports,
              label: to_string(label),
              last_used_at: DateTime.utc_now()
            }

            case %HostedPasskeyCredential{}
                 |> HostedPasskeyCredential.changeset(cred_attrs)
                 |> Repo.insert() do
              {:ok, saved_cred} -> {account, saved_cred}
              {:error, _} -> Repo.rollback(:credential_save_failed)
            end

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)
      |> case do
        {:ok, {account, saved_cred}} -> {:ok, account, saved_cred}
        {:error, reason} -> {:error, reason}
      end
    else
      %HostedPasskeyCredential{} -> {:error, :credential_already_bound}
      false -> {:error, :credential_id_mismatch}
      nil -> {:error, :invalid_registration}
      {:error, _} = error -> error
      _ -> {:error, :invalid_registration}
    end
  end

  def verify_register(_, _, _), do: {:error, :invalid_registration}

  @doc """
  Starts a V3 Passkey login ceremony.

  When `handle` is omitted or blank, returns empty `allowCredentials` to trigger
  discoverable Passkey selection (FaceID / TouchID or cross-device Hybrid QR).
  When `handle` is provided, scopes `allowCredentials` to that account's
  registered Passkeys.
  """
  def login_options(handle \\ nil) do
    case resolve_login_target(handle) do
      {:ok, normalized_handle, credentials} ->
        allow_wax =
          Enum.map(credentials, fn cred ->
            {Base.encode64(cred.credential_id), decode_term(cred.cose_key)}
          end)

        challenge =
          Wax.new_authentication_challenge(
            origin: allowed_origins(),
            rp_id: rp_id(),
            timeout: @challenge_ttl,
            user_verification: "preferred",
            verify_trust_root: false,
            allow_credentials: allow_wax
          )

        row = persist_challenge("login", normalized_handle, challenge)

        {:ok,
         %{
           "challenge_id" => row.challenge_id,
           "rp_id" => rp_id(),
           "expires_at" => DateTime.to_iso8601(row.expires_at),
           "publicKey" => %{
             "challenge" => b64(challenge.bytes),
             "rpId" => rp_id(),
             "timeout" => @challenge_ttl * 1000,
             "userVerification" => "preferred",
             "allowCredentials" => credential_descriptors(credentials)
           }
         }}

      {:error, _} = error ->
        error
    end
  end

  @doc """
  Verifies a WebAuthn authentication assertion, enforces monotonic `sign_count`,
  and resolves the owning `HostedAccount`.
  """
  def verify_login(challenge_id, credential)
      when is_binary(challenge_id) and is_map(credential) do
    with {:ok, challenge_row, challenge} <- take_challenge(challenge_id, "login"),
         {:ok, credential_id} <- decode64(credential["rawId"] || credential["id"]),
         %HostedPasskeyCredential{} = stored <- Repo.get(HostedPasskeyCredential, credential_id),
         %HostedAccount{} = account <- Repo.get(HostedAccount, stored.account_id),
         :ok <- verify_handle_hint(challenge_row.handle, account.handle),
         {:ok, client_data} <- decode64(get_in(credential, ["response", "clientDataJSON"])),
         {:ok, auth_data} <- decode64(get_in(credential, ["response", "authenticatorData"])),
         {:ok, signature} <- decode64(get_in(credential, ["response", "signature"])),
         {:ok, verified} <-
           Wax.authenticate(
             Base.encode64(credential_id),
             auth_data,
             signature,
             client_data,
             challenge,
             [{Base.encode64(credential_id), decode_term(stored.cose_key)}]
           ),
         :ok <- validate_sign_count(stored.sign_count, verified.sign_count),
         {:ok, updated_cred} <- update_sign_count(stored, verified.sign_count) do
      {:ok, account, updated_cred}
    else
      nil -> {:error, :unknown_credential}
      {:error, _} = error -> error
      _ -> {:error, :invalid_assertion}
    end
  end

  def verify_login(_, _), do: {:error, :invalid_assertion}

  # --- Internal Helpers ---

  defp resolve_login_target(nil), do: {:ok, nil, []}

  defp resolve_login_target(handle) when is_binary(handle) do
    case String.trim(handle) do
      "" ->
        {:ok, nil, []}

      trimmed ->
        with {:ok, normalized} <- HostedCustody.normalize_handle_value(trimmed),
             %HostedAccount{} = account <- Repo.get_by(HostedAccount, handle: normalized) do
          creds =
            Repo.all(
              from(c in HostedPasskeyCredential, where: c.account_id == ^account.id)
            )

          if creds == [] do
            {:error, :passkey_not_enrolled}
          else
            {:ok, normalized, creds}
          end
        else
          nil -> {:error, :account_not_found}
          {:error, _} = error -> error
        end
    end
  end

  defp resolve_login_target(_), do: {:error, :invalid_handle}

  defp verify_handle_hint(nil, _actual), do: :ok
  defp verify_handle_hint(expected, expected), do: :ok
  defp verify_handle_hint(_, _), do: {:error, :credential_account_mismatch}

  defp persist_challenge(kind, handle, challenge) do
    attrs = %{
      challenge_id: "v3pk_" <> (:crypto.strong_rand_bytes(24) |> b64()),
      kind: kind,
      handle: handle,
      wax_challenge: :erlang.term_to_binary(challenge),
      expires_at: DateTime.add(DateTime.utc_now(), @challenge_ttl, :second)
    }

    %HostedWebauthnChallenge{}
    |> HostedWebauthnChallenge.changeset(attrs)
    |> Repo.insert!()
  end

  defp take_challenge(id, expected_kind) do
    Repo.transaction(fn ->
      row =
        Repo.one(
          from(c in HostedWebauthnChallenge,
            where: c.challenge_id == ^id,
            lock: "FOR UPDATE"
          )
        )

      case row do
        %HostedWebauthnChallenge{kind: ^expected_kind, consumed_at: nil} = challenge_row ->
          if DateTime.compare(challenge_row.expires_at, DateTime.utc_now()) == :gt do
            challenge_row
            |> Ecto.Changeset.change(consumed_at: DateTime.utc_now())
            |> Repo.update!()

            {challenge_row, decode_term(challenge_row.wax_challenge)}
          else
            Repo.rollback(:expired_challenge)
          end

        %HostedWebauthnChallenge{consumed_at: consumed_at} when not is_nil(consumed_at) ->
          Repo.rollback(:consumed_challenge)

        _ ->
          Repo.rollback(:invalid_challenge)
      end
    end)
    |> case do
      {:ok, {row, challenge}} -> {:ok, row, challenge}
      {:error, reason} -> {:error, reason}
    end
  end

  defp credential_descriptors(credentials) do
    Enum.map(credentials, fn cred ->
      transports =
        case cred.transports do
          list when is_list(list) and list != [] -> list
          _ -> @default_transports
        end

      %{
        "type" => "public-key",
        "id" => b64(cred.credential_id),
        "transports" => transports
      }
    end)
  end

  defp normalize_transports(credential) do
    raw =
      get_in(credential, ["response", "transports"]) ||
        credential["transports"] ||
        @default_transports

    allowed = ~w(internal hybrid usb nfc ble)

    cleaned =
      raw
      |> List.wrap()
      |> Enum.map(&to_string/1)
      |> Enum.filter(&(&1 in allowed))
      |> Enum.uniq()

    if cleaned == [], do: @default_transports, else: cleaned
  end

  defp validate_sign_count(old, new) when old > 0 and new > 0 and new <= old,
    do: {:error, :sign_count_replay}

  defp validate_sign_count(_old, _new), do: :ok

  defp update_sign_count(cred, count) do
    cred
    |> Ecto.Changeset.change(sign_count: count, last_used_at: DateTime.utc_now())
    |> Repo.update()
  end

  defp rp_id, do: Application.get_env(:ansible_relay, :webauthn_rp_id, "elix.cool")

  defp allowed_origins do
    primary = Application.get_env(:ansible_relay, :webauthn_origin, "https://elix.cool")
    web_origins = Application.get_env(:ansible_relay, :web_allowed_origins, [])
    extra = Application.get_env(:ansible_relay, :webauthn_allowed_origins, [])

    ([primary] ++ List.wrap(web_origins) ++ List.wrap(extra))
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
  end

  defp b64(binary), do: Base.url_encode64(binary, padding: false)
  defp decode64(value) when is_binary(value), do: Base.url_decode64(value, padding: false)
  defp decode64(_), do: {:error, :invalid_base64}
  defp decode_term(binary), do: :erlang.binary_to_term(binary, [:safe])
end
