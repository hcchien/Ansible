defmodule AnsibleRelay.ClientIntegrity do
  @moduledoc """
  Unified P0 Client Integrity Gate (`ClientIntegrityVerifier`) for Ansible / Elix V3.

  Enforces hardware/platform bot-resistance on session issuance and sensitive
  actions (`auth_register`, `auth_login`, `bind_phone`, `verify_document`,
  `create_board`):

    * iOS: `ios_app_attest` (`AppAttestVerifier`)
    * Android: `android_play_integrity` (`PlayIntegrityVerifier`)
    * Web: `web_turnstile` (`TurnstileVerifier`)

  Constitution V2.0 Base Rule 4 guarantees:
    * Every rejection carries an explicit `reason_code`.
    * Hardware failures on mobile include a `fallback_hint`
      (`"web_turnstile_available"`) so non-GMS / unsupported devices have a
      clear, non-silent lower-trust path.
    * Aggregate outcome counters are emitted to `/metrics` with zero PII.
  """

  alias AnsibleRelay.ClientIntegrity.{
    AppAttestVerifier,
    ChallengeStore,
    PlayIntegrityVerifier,
    TurnstileVerifier
  }

  @verifiers %{
    "ios_app_attest" => AppAttestVerifier,
    "android_play_integrity" => PlayIntegrityVerifier,
    "web_turnstile" => TurnstileVerifier
  }

  @doc "Issues a single-use integrity challenge for `(platform, action)`."
  def issue_challenge(platform, action, opts \\ []) do
    ChallengeStore.issue(platform, action, opts)
  end

  @doc """
  Verifies a `client_integrity` proof map for a gated `action`.

  Returns `{:ok, verification_result}` or `{:error, error_payload}` where
  `error_payload` is ready for a 403/503 JSON response.
  """
  def verify(proof, action, context \\ %{}, opts \\ [])

  def verify(proof, action, context, opts) when is_map(proof) and is_binary(action) do
    cfg = config(opts)
    platform = proof["platform"]

    cond do
      not Keyword.get(cfg, :enabled, true) ->
        record_metric(platform || "disabled", "bypass", "integrity_gate_disabled")

        {:ok,
         %{
           platform: platform || "dev_bypass",
           action: action,
           verdict: "BYPASSED_BY_CONFIG"
         }}

      platform == "dev_bypass" and Keyword.get(cfg, :allow_dev_bypass, false) ->
        record_metric("dev_bypass", "pass", "dev_bypass")

        {:ok,
         %{
           platform: "dev_bypass",
           action: action,
           verdict: "DEV_BYPASS"
         }}

      not Map.has_key?(@verifiers, platform) ->
        reject(
          platform || "unknown",
          "unsupported_integrity_platform",
          "Unsupported or missing client_integrity.platform.",
          nil
        )

      true ->
        run_verifier(platform, proof, action, context, opts)
    end
  end

  def verify(_proof, action, _context, opts) do
    cfg = config(opts)

    if not Keyword.get(cfg, :enabled, true) do
      record_metric("disabled", "bypass", "integrity_gate_disabled")
      {:ok, %{platform: "dev_bypass", action: action, verdict: "BYPASSED_BY_CONFIG"}}
    else
      reject(
        "missing",
        "integrity_proof_required",
        "client_integrity proof is required for #{action}.",
        "web_turnstile_available"
      )
    end
  end

  defp run_verifier("web_turnstile" = platform, proof, action, context, opts) do
    verifier = verifier_for(platform, opts)
    ctx = Map.put(context, :action, action)

    case verifier.verify(proof, ctx, opts) do
      {:ok, result} ->
        record_metric(platform, "pass", "ok")
        {:ok, result}

      {:error, reason_code, detail} ->
        reject(platform, reason_code, detail, nil)
    end
  end

  defp run_verifier(platform, proof, action, context, opts) do
    challenge_id = proof["challenge_id"]

    with {:ok, cid} <- require_challenge_id(challenge_id),
         {:ok, challenge} <- ChallengeStore.consume(cid, platform, action),
         verifier <- verifier_for(platform, opts),
         ctx <- Map.merge(context, %{action: action, challenge: challenge}),
         {:ok, result} <- verifier.verify(proof, ctx, opts) do
      record_metric(platform, "pass", "ok")
      {:ok, result}
    else
      {:error, reason_code, detail} ->
        reject(platform, reason_code, detail, "web_turnstile_available")
    end
  end

  defp require_challenge_id(cid) when is_binary(cid) and byte_size(cid) > 0, do: {:ok, cid}

  defp require_challenge_id(_),
    do: {:error, "integrity_challenge_required", "Missing client_integrity.challenge_id."}

  defp verifier_for(platform, opts) do
    overrides =
      Application.get_env(:ansible_relay, :client_integrity, [])
      |> Keyword.get(:verifiers, %{})
      |> Map.merge(Keyword.get(opts, :verifiers, %{}))

    Map.get(overrides, platform) || Map.fetch!(@verifiers, platform)
  end

  defp reject(platform, reason_code, detail, fallback_hint) do
    record_metric(platform, "fail", reason_code)

    status =
      if reason_code == "integrity_verifier_unavailable", do: 503, else: 403

    payload =
      %{
        error: "client_integrity_failed",
        reason_code: reason_code,
        detail: detail,
        platform: platform
      }
      |> then(fn map ->
        if fallback_hint, do: Map.put(map, :fallback_hint, fallback_hint), else: map
      end)

    {:error, status, payload}
  end

  defp record_metric(platform, outcome, reason_code) do
    AnsibleRelay.Metrics.inc("relay_client_integrity_checks_total", %{
      platform: platform,
      outcome: outcome,
      reason_code: reason_code
    })
  end

  defp config(opts) do
    base = Application.get_env(:ansible_relay, :client_integrity, [])
    Keyword.merge(base, opts)
  end
end
