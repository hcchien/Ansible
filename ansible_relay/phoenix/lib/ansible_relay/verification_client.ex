defmodule AnsibleRelay.VerificationClient do
  @moduledoc """
  Internal HTTP client from Elix Core API to the isolated Verification &
  Nullifier Service (`ansible_issuer/go`).

  Strictly preserves the Constitution V2.0 Base Rule 3 & 5 isolation boundary:
  Elix Core API forwards verification requests to the isolated service and
  receives ONLY `trust_tier` + optional `downgraded_account_id` (never raw
  phone numbers, passport data, or `nullifier_hash`).
  """

  def oauth_start(provider, account_id, redirect_uri, opts \\ []) do
    post(
      "/api/v3/verify/oauth/start",
      %{provider: provider, account_id: account_id, redirect_uri: redirect_uri},
      opts
    )
  end

  def oauth_complete(provider, account_id, code, state, redirect_uri, allow_transfer, opts \\ []) do
    post(
      "/api/v3/verify/oauth/complete",
      %{
        provider: provider,
        account_id: account_id,
        code: code,
        state: state,
        redirect_uri: redirect_uri,
        allow_transfer: allow_transfer
      },
      opts
    )
  end

  def sms_start(account_id, phone, opts \\ []) do
    post("/api/v3/verify/sms/start", %{account_id: account_id, phone: phone}, opts)
  end

  def sms_complete(challenge_id, account_id, code, allow_transfer, opts \\ []) do
    post(
      "/api/v3/verify/sms/complete",
      %{
        challenge_id: challenge_id,
        account_id: account_id,
        code: code,
        allow_transfer: allow_transfer
      },
      opts
    )
  end

  def passport_challenge(account_id, opts \\ []) do
    post("/api/v3/verify/passport/challenge", %{account_id: account_id}, opts)
  end

  def passport_complete(account_id, proof_envelope, allow_transfer, opts \\ []) do
    post(
      "/api/v3/verify/passport/complete",
      %{
        account_id: account_id,
        proof_envelope: proof_envelope,
        allow_transfer: allow_transfer
      },
      opts
    )
  end

  defp post(path, payload, opts) do
    cfg = config(opts)

    case Keyword.get(cfg, :adapter) do
      fun when is_function(fun, 2) ->
        fun.(path, payload)

      _ ->
        with {:ok, base_url} <- fetch_non_empty(cfg, :base_url),
             {:ok, token} <- fetch_non_empty(cfg, :service_token) do
          url = String.trim_trailing(base_url, "/") <> path

          headers = [
            {"content-type", "application/json"},
            {"authorization", "Bearer " <> token}
          ]

          case Finch.build(:post, url, headers, Jason.encode!(payload))
               |> Finch.request(AnsibleRelay.Finch) do
            {:ok, %Finch.Response{status: status, body: body}} when status in 200..299 ->
              case Jason.decode(body) do
                {:ok, map} when is_map(map) -> {:ok, map}
                _ -> {:error, 502, %{"error" => "verification_malformed_response"}}
              end

            {:ok, %Finch.Response{status: status, body: body}} ->
              err_map =
                case Jason.decode(body) do
                  {:ok, map} when is_map(map) -> map
                  _ -> %{"error" => "verification_failed"}
                end

              {:error, status, err_map}

            {:error, _reason} ->
              {:error, 503, %{"error" => "verification_service_unavailable"}}
          end
        else
          :error ->
            {:error, 503, %{"error" => "verification_service_unconfigured"}}
        end
    end
  end

  defp fetch_non_empty(cfg, key) do
    case Keyword.get(cfg, key) do
      val when is_binary(val) and byte_size(val) > 0 -> {:ok, val}
      _ -> :error
    end
  end

  defp config(opts) do
    base = Application.get_env(:ansible_relay, :verification_service, [])
    Keyword.merge(base, opts)
  end
end
