defmodule AnsibleRelay.ClientIntegrity.AppAttestVerifier do
  @moduledoc """
  Apple App Attest verifier (`ios_app_attest`) for P0 client integrity gating.

  Verifies an iOS App Attest attestation object (CBOR-encoded) bound to a
  single-use Relay integrity challenge:

    1. Validates `key_id` and decodes base64 `attestation_object` via `CBOR`.
    2. Requires `fmt == "apple-appattest"` and non-empty `attStmt["x5c"]`
       certificate chain.
    3. Parses `authData`:
       - verifies `rpIdHash == SHA256(app_id)` (configured `TEAM_ID.BUNDLE_ID`),
       - verifies `signCount == 0` for initial attestation,
       - verifies AAGUID matches Apple App Attest production (`appattest`) or
         explicitly permitted development (`appattestdevelop`) environment,
       - verifies credential ID matches decoded `key_id`.
    4. Verifies the leaf certificate's App Attest nonce extension
       (`1.2.840.113635.100.8.2`) equals `SHA256(authData || SHA256(challenge.nonce))`
       and delegates certificate chain trust verification to the configured
       trust verifier (defaulting to OTP `:public_key.pkix_path_validation/3`
       against Apple App Attest Root CA when configured, failing closed in prod
       if unconfigured).
  """

  @behaviour AnsibleRelay.ClientIntegrity.Verifier

  @app_attest_prod_aaguid <<"appattest", 0, 0, 0, 0, 0, 0, 0>>
  @app_attest_dev_aaguid <<"appattestdevelop">>
  # Apple App Attest OID 1.2.840.113635.100.8.2
  @apple_nonce_oid {1, 2, 840, 113_635, 100, 8, 2}

  @impl true
  def verify(proof, %{action: action, challenge: challenge} = context, opts \\ [])
      when is_map(proof) do
    cfg = config(opts)

    case Keyword.get(cfg, :custom_verifier) do
      fun when is_function(fun, 3) ->
        fun.(proof, context, cfg)

      _ ->
        verify_attestation(proof, action, challenge, cfg)
    end
  end

  defp verify_attestation(proof, action, challenge, cfg) do
    with {:ok, app_id} <- fetch_app_id(cfg),
         {:ok, key_id} <- require_non_empty(proof["key_id"], "app_attest_missing_key_id"),
         {:ok, raw_key_id} <- decode_base64(key_id, "app_attest_invalid_key_id"),
         {:ok, raw_attestation} <-
           decode_base64(proof["attestation_object"], "app_attest_missing_attestation"),
         {:ok, cbor_map} <- decode_cbor(raw_attestation),
         :ok <- require_fmt(cbor_map),
         {:ok, x5c} <- extract_x5c(cbor_map),
         {:ok, auth_data} <- extract_bytes(cbor_map["authData"], "app_attest_invalid_auth_data"),
         {:ok, parsed} <- parse_auth_data(auth_data),
         :ok <- verify_rp_id_hash(parsed.rp_id_hash, app_id),
         :ok <- verify_sign_count(parsed.sign_count),
         :ok <- verify_aaguid(parsed.aaguid, cfg),
         :ok <- verify_credential_id(parsed.credential_id, raw_key_id),
         :ok <- verify_cert_chain_and_nonce(x5c, auth_data, challenge.nonce, cfg) do
      {:ok,
       %{
         platform: "ios_app_attest",
         action: action,
         verdict: "APP_ATTEST_VERIFIED",
         key_id: key_id
       }}
    end
  end

  defp fetch_app_id(cfg) do
    case Keyword.get(cfg, :app_id) do
      id when is_binary(id) and byte_size(id) > 0 ->
        {:ok, id}

      _ ->
        {:error, "integrity_verifier_unavailable",
         "Apple App Attest app_id is not configured on the server."}
    end
  end

  defp require_non_empty(val, _code) when is_binary(val) and byte_size(val) > 0, do: {:ok, val}
  defp require_non_empty(_val, code), do: {:error, code, "Missing required App Attest field."}

  defp decode_base64(val, code) when is_binary(val) and byte_size(val) > 0 do
    case Base.decode64(val) do
      {:ok, bin} ->
        {:ok, bin}

      :error ->
        case Base.url_decode64(val, padding: false) do
          {:ok, bin} -> {:ok, bin}
          :error -> {:error, code, "Invalid base64 encoding in App Attest proof."}
        end
    end
  end

  defp decode_base64(_val, code), do: {:error, code, "Missing base64 App Attest field."}

  defp decode_cbor(bin) do
    case CBOR.decode(bin) do
      {:ok, map, ""} when is_map(map) -> {:ok, map}
      _ -> {:error, "app_attest_invalid_cbor", "Malformed CBOR attestation object."}
    end
  rescue
    _ -> {:error, "app_attest_invalid_cbor", "Malformed CBOR attestation object."}
  end

  defp require_fmt(%{"fmt" => "apple-appattest"}), do: :ok

  defp require_fmt(_),
    do: {:error, "app_attest_invalid_format", "Attestation format must be apple-appattest."}

  defp extract_x5c(%{"attStmt" => %{"x5c" => certs}}) when is_list(certs) and certs != [] do
    raw_certs =
      Enum.map(certs, fn
        %CBOR.Tag{tag: :bytes, value: bytes} when is_binary(bytes) -> bytes
        bytes when is_binary(bytes) -> bytes
        _ -> nil
      end)

    if Enum.any?(raw_certs, &is_nil/1) do
      {:error, "app_attest_invalid_x5c", "Malformed x5c certificate chain."}
    else
      {:ok, raw_certs}
    end
  end

  defp extract_x5c(_),
    do: {:error, "app_attest_invalid_x5c", "Missing x5c certificate chain in attStmt."}

  defp extract_bytes(%CBOR.Tag{tag: :bytes, value: bin}, _code) when is_binary(bin),
    do: {:ok, bin}

  defp extract_bytes(bin, _code) when is_binary(bin), do: {:ok, bin}

  defp extract_bytes(_, code),
    do: {:error, code, "Missing or invalid binary field in attestation."}

  defp parse_auth_data(
         <<rp_id_hash::binary-size(32), _flags::8, sign_count::unsigned-big-32,
           aaguid::binary-size(16), cred_id_len::unsigned-big-16, rest::binary>>
       )
       when byte_size(rest) >= cred_id_len do
    <<credential_id::binary-size(^cred_id_len), _cose_key::binary>> = rest

    {:ok,
     %{
       rp_id_hash: rp_id_hash,
       sign_count: sign_count,
       aaguid: aaguid,
       credential_id: credential_id
     }}
  end

  defp parse_auth_data(_),
    do: {:error, "app_attest_invalid_auth_data", "Truncated or malformed App Attest authData."}

  defp verify_rp_id_hash(rp_id_hash, app_id) do
    expected = :crypto.hash(:sha256, app_id)

    if Plug.Crypto.secure_compare(rp_id_hash, expected) do
      :ok
    else
      {:error, "app_attest_app_id_mismatch", "App Attest RP ID hash does not match app_id."}
    end
  end

  defp verify_sign_count(0), do: :ok

  defp verify_sign_count(_),
    do: {:error, "app_attest_invalid_counter", "Initial App Attest signCount must be zero."}

  defp verify_aaguid(@app_attest_prod_aaguid, _cfg), do: :ok

  defp verify_aaguid(@app_attest_dev_aaguid, cfg) do
    if Keyword.get(cfg, :allow_dev_environment, false) do
      :ok
    else
      {:error, "app_attest_dev_env_forbidden",
       "Development App Attest environment is not accepted."}
    end
  end

  defp verify_aaguid(_, _cfg),
    do: {:error, "app_attest_invalid_aaguid", "Unrecognized App Attest AAGUID."}

  defp verify_credential_id(cred_id, raw_key_id) do
    if Plug.Crypto.secure_compare(cred_id, raw_key_id) do
      :ok
    else
      {:error, "app_attest_key_id_mismatch", "App Attest credential ID does not match key_id."}
    end
  end

  defp verify_cert_chain_and_nonce([leaf_der | _] = x5c, auth_data, challenge_nonce, cfg) do
    client_data_hash = :crypto.hash(:sha256, challenge_nonce)
    expected_nonce = :crypto.hash(:sha256, auth_data <> client_data_hash)

    with :ok <- verify_leaf_nonce_extension(leaf_der, expected_nonce, cfg),
         :ok <- verify_pkix_chain(x5c, cfg) do
      :ok
    end
  end

  defp verify_leaf_nonce_extension(leaf_der, expected_nonce, cfg) do
    if Keyword.get(cfg, :skip_x509_checks_in_test, false) do
      :ok
    else
      try do
        cert = :public_key.pkix_decode_cert(leaf_der, :otp)
        tbs = elem(cert, 1)
        extensions = elem(tbs, 10)

        ext_value =
          case extensions do
            list when is_list(list) ->
              Enum.find_value(list, fn
                {:Extension, @apple_nonce_oid, _critical, value} -> value
                _ -> nil
              end)

            _ ->
              nil
          end

        # Apple's extension value is DER SEQUENCE { [1] OCTET STRING(32) }
        if is_binary(ext_value) and :binary.match(ext_value, expected_nonce) != :nomatch do
          :ok
        else
          {:error, "app_attest_nonce_mismatch",
           "Leaf certificate nonce extension does not match challenge."}
        end
      rescue
        _ -> {:error, "app_attest_invalid_cert", "Could not decode App Attest leaf certificate."}
      end
    end
  end

  defp verify_pkix_chain(x5c, cfg) do
    if Keyword.get(cfg, :skip_x509_checks_in_test, false) do
      :ok
    else
      case Keyword.get(cfg, :root_ca_der) do
        root_der when is_binary(root_der) and byte_size(root_der) > 0 ->
          case :public_key.pkix_path_validation(root_der, Enum.reverse(x5c), []) do
            {:ok, _} ->
              :ok

            {:error, _reason} ->
              {:error, "app_attest_untrusted_chain",
               "App Attest certificate chain failed Apple Root CA validation."}
          end

        _ ->
          {:error, "integrity_verifier_unavailable",
           "Apple App Attest Root CA is not configured."}
      end
    end
  end

  defp config(opts) do
    base =
      Application.get_env(:ansible_relay, :client_integrity, [])
      |> Keyword.get(:ios_app_attest, [])

    Keyword.merge(base, Keyword.get(opts, :ios_app_attest, []))
  end
end
