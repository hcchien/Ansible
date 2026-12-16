defmodule AnsibleRelay.ClientIntegrity.RecaptchaVerifier do
  @moduledoc """
  Google Cloud reCAPTCHA Enterprise verification for `web_recaptcha`.
  Uses the attached Cloud Run service account, never client-supplied verdicts.
  Tokens, access tokens and assessment payloads are not logged or persisted.
  """
  @behaviour AnsibleRelay.ClientIntegrity.Verifier

  @metadata_url "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token"

  @impl true
  def verify(proof, %{action: action}, opts \\ []) when is_map(proof) do
    cfg = config(opts)

    with {:ok, token} <- require_token(proof["token"]),
         :ok <- validate_config(cfg),
         {:ok, access_token} <- access_token(cfg),
         {:ok, assessment} <- assess(token, action, access_token, cfg),
         :ok <- verify_outcome(assessment, action, cfg) do
      {:ok, %{platform: "web_recaptcha", action: action, verdict: "RECAPTCHA_PASSED"}}
    end
  end

  defp require_token(token) when is_binary(token) and byte_size(token) <= 16_384 do
    if String.trim(token) == "",
      do: {:error, "recaptcha_missing_token", "A reCAPTCHA token is required."},
      else: {:ok, token}
  end

  defp require_token(_), do: {:error, "recaptcha_missing_token", "A reCAPTCHA token is required."}

  defp validate_config(cfg) do
    project = Keyword.get(cfg, :project_id)
    site_key = Keyword.get(cfg, :site_key)
    hosts = Keyword.get(cfg, :allowed_hostnames)
    min_score = Keyword.get(cfg, :min_score, 0.5)

    if is_binary(project) and Regex.match?(~r/^[a-z][a-z0-9-]{4,61}[a-z0-9]$/, project) and
         is_binary(site_key) and String.trim(site_key) != "" and
         is_list(hosts) and hosts != [] and
         Enum.all?(hosts, &(is_binary(&1) and String.trim(&1) != "")) and
         is_number(min_score) and min_score > 0 and min_score <= 1 do
      :ok
    else
      unavailable("reCAPTCHA project, key, hostnames or threshold are not configured correctly.")
    end
  end

  defp access_token(cfg) do
    case request(:get, @metadata_url, [{"metadata-flavor", "Google"}], nil, cfg) do
      {:ok, %{"access_token" => token}} when is_binary(token) and byte_size(token) > 0 ->
        {:ok, token}

      _ ->
        unavailable("Could not obtain the Cloud Run service identity.")
    end
  end

  defp assess(token, action, access_token, cfg) do
    url =
      "https://recaptchaenterprise.googleapis.com/v1/projects/#{Keyword.fetch!(cfg, :project_id)}/assessments"

    headers = [{"authorization", "Bearer " <> access_token}, {"content-type", "application/json"}]

    payload = %{
      "event" => %{
        "token" => token,
        "siteKey" => Keyword.fetch!(cfg, :site_key),
        "expectedAction" => action
      }
    }

    request(:post, url, headers, Jason.encode!(payload), cfg)
  end

  defp request(method, url, headers, body, cfg) do
    # The injection point is server configuration used by tests; no request
    # parameter controls the destination or verification result.
    response =
      case Keyword.get(cfg, :http_client) do
        fun when is_function(fun, 4) ->
          fun.(method, url, headers, body)

        _ ->
          Finch.build(method, url, headers, body)
          |> Finch.request(AnsibleRelay.Finch, receive_timeout: 5_000, pool_timeout: 2_000)
      end

    case response do
      {:ok, %{status: 200, body: json}} ->
        case Jason.decode(json) do
          {:ok, map} when is_map(map) -> {:ok, map}
          _ -> unavailable("reCAPTCHA returned a malformed response.")
        end

      _ ->
        unavailable("reCAPTCHA assessment service is unavailable.")
    end
  end

  defp verify_outcome(%{"tokenProperties" => properties, "riskAnalysis" => risk}, action, cfg)
       when is_map(properties) and is_map(risk) do
    score = risk["score"]

    cond do
      properties["valid"] !== true ->
        {:error, "recaptcha_token_invalid",
         "The reCAPTCHA token is invalid, expired or already used."}

      properties["action"] != action ->
        {:error, "recaptcha_action_mismatch",
         "The reCAPTCHA action does not match this operation."}

      properties["hostname"] not in Keyword.fetch!(cfg, :allowed_hostnames) ->
        {:error, "recaptcha_hostname_mismatch", "The reCAPTCHA hostname is not allowed."}

      not fresh?(properties["createTime"]) ->
        {:error, "recaptcha_token_expired", "The reCAPTCHA token is not fresh."}

      not is_number(score) or score < 0 or score > 1 ->
        unavailable("reCAPTCHA returned no valid risk score.")

      score < Keyword.get(cfg, :min_score, 0.5) ->
        {:error, "recaptcha_risk_rejected",
         "The security check did not pass. Retry this action or continue browsing."}

      true ->
        :ok
    end
  end

  defp verify_outcome(%{"tokenProperties" => %{"valid" => false}}, _action, _cfg),
    do:
      {:error, "recaptcha_token_invalid",
       "The reCAPTCHA token is invalid, expired or already used."}

  defp verify_outcome(_, _, _), do: unavailable("reCAPTCHA returned an incomplete assessment.")

  defp fresh?(timestamp) when is_binary(timestamp) do
    case DateTime.from_iso8601(timestamp) do
      {:ok, created, _} -> DateTime.diff(DateTime.utc_now(), created, :second) in -5..120
      _ -> false
    end
  end

  defp fresh?(_), do: false
  defp unavailable(detail), do: {:error, "integrity_verifier_unavailable", detail}

  defp config(opts) do
    base =
      Application.get_env(:ansible_relay, :client_integrity, [])
      |> Keyword.get(:web_recaptcha, [])

    Keyword.merge(base, Keyword.get(opts, :web_recaptcha, []))
  end
end

