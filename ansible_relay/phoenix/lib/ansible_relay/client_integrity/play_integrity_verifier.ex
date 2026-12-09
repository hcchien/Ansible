defmodule AnsibleRelay.ClientIntegrity.PlayIntegrityVerifier do
  @moduledoc """
  Google Play Integrity API verifier (`android_play_integrity`) for P0 client
  integrity gating.

  Decodes a Play Integrity token via Google's `decodeIntegrityToken` endpoint
  (or an injected decoder adapter for tests) and enforces V3 Phase 1 policy:

    * `requestDetails.nonce` matches the single-use challenge nonce.
    * `appIntegrity.packageName` matches configured Android package name.
    * `appIntegrity.appRecognitionVerdict == "PLAY_RECOGNIZED"`.
    * `appIntegrity.certificateSha256Digest` intersects configured release
      signing certificate digests.
    * `deviceIntegrity.deviceRecognitionVerdict` includes
      `"MEETS_DEVICE_INTEGRITY"` (balances anti-emulator/bot protection with
      real-device compatibility).
  """

  @behaviour AnsibleRelay.ClientIntegrity.Verifier

  @required_device_verdict "MEETS_DEVICE_INTEGRITY"
  @required_app_verdict "PLAY_RECOGNIZED"

  @impl true
  def verify(proof, %{action: action, challenge: challenge}, opts \\ []) when is_map(proof) do
    cfg = config(opts)

    with {:ok, token} <-
           require_non_empty(proof["integrity_token"] || proof["token"], "play_integrity_missing_token"),
         {:ok, package_name} <- fetch_package_name(cfg),
         {:ok, payload} <- decode_token(package_name, token, cfg),
         :ok <- verify_request_details(payload, package_name, challenge.nonce),
         :ok <- verify_app_integrity(payload, package_name, cfg),
         :ok <- verify_device_integrity(payload) do
      {:ok,
       %{
         platform: "android_play_integrity",
         action: action,
         verdict: @required_device_verdict,
         package_name: package_name
       }}
    end
  end

  defp decode_token(package_name, token, cfg) do
    case Keyword.get(cfg, :token_decoder) do
      fun when is_function(fun, 2) ->
        fun.(package_name, token)

      _ ->
        call_google_api(package_name, token, cfg)
    end
  end

  defp call_google_api(package_name, token, cfg) do
    case Keyword.get(cfg, :access_token) do
      access_token when is_binary(access_token) and byte_size(access_token) > 0 ->
        url =
          "https://playintegrity.googleapis.com/v1/#{URI.encode(package_name)}:decodeIntegrityToken"

        headers = [
          {"authorization", "Bearer " <> access_token},
          {"content-type", "application/json"}
        ]

        body = Jason.encode!(%{"integrity_token" => token})

        case Finch.build(:post, url, headers, body) |> Finch.request(AnsibleRelay.Finch) do
          {:ok, %Finch.Response{status: 200, body: resp_body}} ->
            case Jason.decode(resp_body) do
              {:ok, %{"tokenPayloadExternal" => payload}} when is_map(payload) ->
                {:ok, payload}

              _ ->
                {:error, "play_integrity_malformed_response",
                 "Google Play Integrity returned an unexpected payload."}
            end

          {:ok, %Finch.Response{status: status}} ->
            {:error, "play_integrity_decode_failed",
             "Play Integrity API rejected token (HTTP #{status})."}

          {:error, _reason} ->
            {:error, "integrity_verifier_unavailable",
             "Could not reach Google Play Integrity API."}
        end

      _ ->
        {:error, "integrity_verifier_unavailable",
         "Google Play Integrity credentials are not configured."}
    end
  end

  defp verify_request_details(
         %{"requestDetails" => %{"nonce" => nonce, "requestPackageName" => req_pkg}},
         package_name,
         expected_nonce
       )
       when is_binary(nonce) and is_binary(req_pkg) do
    cond do
      req_pkg != package_name ->
        {:error, "play_integrity_package_mismatch",
         "Play Integrity requestPackageName does not match configured package."}

      not Plug.Crypto.secure_compare(nonce, expected_nonce) ->
        {:error, "play_integrity_nonce_mismatch",
         "Play Integrity nonce does not match issued challenge."}

      true ->
        :ok
    end
  end

  defp verify_request_details(_, _, _),
    do: {:error, "play_integrity_invalid_payload", "Missing requestDetails in integrity token."}

  defp verify_app_integrity(
         %{
           "appIntegrity" => %{
             "appRecognitionVerdict" => verdict,
             "packageName" => pkg,
             "certificateSha256Digest" => digests
           }
         },
         package_name,
         cfg
       )
       when is_binary(verdict) and is_binary(pkg) and is_list(digests) do
    allowed_digests = Keyword.get(cfg, :allowed_cert_digests, [])

    cond do
      pkg != package_name ->
        {:error, "play_integrity_package_mismatch",
         "Play Integrity app packageName does not match configured package."}

      verdict != @required_app_verdict ->
        {:error, "play_integrity_app_unrecognized",
         "App binary is not recognized by Google Play (#{verdict})."}

      allowed_digests == [] ->
        {:error, "integrity_verifier_unavailable",
         "Allowed Android signing certificate digests are not configured."}

      not Enum.any?(digests, &(&1 in allowed_digests)) ->
        {:error, "play_integrity_cert_mismatch",
         "Android app signing certificate digest does not match allowlist."}

      true ->
        :ok
    end
  end

  defp verify_app_integrity(_, _, _),
    do: {:error, "play_integrity_invalid_payload", "Missing appIntegrity in integrity token."}

  defp verify_device_integrity(%{
         "deviceIntegrity" => %{"deviceRecognitionVerdict" => verdicts}
       })
       when is_list(verdicts) do
    if @required_device_verdict in verdicts do
      :ok
    else
      {:error, "play_integrity_device_failed",
       "Device did not satisfy #{@required_device_verdict}."}
    end
  end

  defp verify_device_integrity(_),
    do: {:error, "play_integrity_device_failed", "Missing deviceIntegrity verdicts."}

  defp fetch_package_name(cfg) do
    case Keyword.get(cfg, :package_name) do
      pkg when is_binary(pkg) and byte_size(pkg) > 0 ->
        {:ok, pkg}

      _ ->
        {:error, "integrity_verifier_unavailable",
         "Android package_name is not configured on the server."}
    end
  end

  defp require_non_empty(val, _code) when is_binary(val) and byte_size(val) > 0, do: {:ok, val}
  defp require_non_empty(_val, code), do: {:error, code, "Missing Play Integrity token."}

  defp config(opts) do
    base =
      Application.get_env(:ansible_relay, :client_integrity, [])
      |> Keyword.get(:android_play_integrity, [])

    Keyword.merge(base, Keyword.get(opts, :android_play_integrity, []))
  end
end
