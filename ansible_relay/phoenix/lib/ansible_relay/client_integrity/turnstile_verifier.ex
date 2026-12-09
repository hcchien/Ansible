defmodule AnsibleRelay.ClientIntegrity.TurnstileVerifier do
  @moduledoc """
  Cloudflare Turnstile verifier (`web_turnstile`) for P0 Web client integrity.

  Verifies the Turnstile response token against Cloudflare's `siteverify` API
  (or an injected HTTP adapter for tests), checking:

    * `success == true`
    * `hostname` is in `allowed_hostnames` (when configured)
    * `action` matches the requested sensitive action (when present)
  """

  @behaviour AnsibleRelay.ClientIntegrity.Verifier

  @siteverify_url "https://challenges.cloudflare.com/turnstile/v0/siteverify"

  @impl true
  def verify(proof, %{action: action} = context, opts \\ []) when is_map(proof) do
    cfg = config(opts)

    with {:ok, token} <- require_non_empty(proof["token"], "turnstile_missing_token"),
         {:ok, secret} <- fetch_secret(cfg),
         {:ok, response} <- siteverify(secret, token, Map.get(context, :remote_ip), cfg),
         :ok <- verify_outcome(response, action, cfg) do
      {:ok,
       %{
         platform: "web_turnstile",
         action: action,
         verdict: "TURNSTILE_PASSED",
         hostname: response["hostname"]
       }}
    end
  end

  defp siteverify(secret, token, remote_ip, cfg) do
    payload =
      %{"secret" => secret, "response" => token}
      |> then(fn map ->
        if is_binary(remote_ip) and remote_ip != "", do: Map.put(map, "remoteip", remote_ip), else: map
      end)

    case Keyword.get(cfg, :http_client) do
      fun when is_function(fun, 2) ->
        fun.(@siteverify_url, payload)

      _ ->
        headers = [{"content-type", "application/json"}]

        case Finch.build(:post, @siteverify_url, headers, Jason.encode!(payload))
             |> Finch.request(AnsibleRelay.Finch) do
          {:ok, %Finch.Response{status: 200, body: body}} ->
            case Jason.decode(body) do
              {:ok, map} when is_map(map) ->
                {:ok, map}

              _ ->
                {:error, "turnstile_malformed_response",
                 "Turnstile siteverify returned invalid JSON."}
            end

          {:ok, %Finch.Response{status: status}} ->
            {:error, "integrity_verifier_unavailable",
             "Turnstile siteverify returned HTTP #{status}."}

          {:error, _reason} ->
            {:error, "integrity_verifier_unavailable",
             "Could not reach Cloudflare Turnstile siteverify."}
        end
    end
  end

  defp verify_outcome(%{"success" => true} = response, expected_action, cfg) do
    allowed_hostnames = Keyword.get(cfg, :allowed_hostnames, [])
    hostname = response["hostname"]
    action = response["action"]

    cond do
      allowed_hostnames != [] and hostname not in allowed_hostnames ->
        {:error, "turnstile_hostname_mismatch",
         "Turnstile token hostname is not allowed."}

      is_binary(action) and action != "" and action != expected_action ->
        {:error, "turnstile_action_mismatch",
         "Turnstile action does not match the requested operation."}

      true ->
        :ok
    end
  end

  defp verify_outcome(%{"success" => false, "error-codes" => codes}, _action, _cfg)
       when is_list(codes) do
    {:error, "turnstile_verification_failed",
     "Turnstile verification failed (#{Enum.join(codes, ", ")})."}
  end

  defp verify_outcome(_, _action, _cfg) do
    {:error, "turnstile_verification_failed", "Turnstile verification failed."}
  end

  defp fetch_secret(cfg) do
    case Keyword.get(cfg, :secret_key) do
      secret when is_binary(secret) and byte_size(secret) > 0 ->
        {:ok, secret}

      _ ->
        {:error, "integrity_verifier_unavailable",
         "Cloudflare Turnstile secret_key is not configured."}
    end
  end

  defp require_non_empty(val, _code) when is_binary(val) and byte_size(val) > 0, do: {:ok, val}
  defp require_non_empty(_val, code), do: {:error, code, "Missing Turnstile response token."}

  defp config(opts) do
    base =
      Application.get_env(:ansible_relay, :client_integrity, [])
      |> Keyword.get(:web_turnstile, [])

    Keyword.merge(base, Keyword.get(opts, :web_turnstile, []))
  end
end
