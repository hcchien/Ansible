defmodule AnsibleRelay.ClientIntegrity.RecaptchaVerifierTest do
  use ExUnit.Case, async: true
  alias AnsibleRelay.ClientIntegrity.RecaptchaVerifier

  defp assessment do
    %{
      "tokenProperties" => %{
        "valid" => true,
        "action" => "auth_login",
        "hostname" => "elix.cool",
        "createTime" => DateTime.to_iso8601(DateTime.utc_now())
      },
      "riskAnalysis" => %{"score" => 0.9}
    }
  end

  defp verify(result, overrides \\ []) do
    cfg = [
      project_id: "test-project",
      site_key: "public-site-key",
      allowed_hostnames: ["elix.cool"],
      min_score: 0.5,
      http_client: fn
        :get, url, headers, nil ->
          assert url ==
                   "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token"

          assert {"metadata-flavor", "Google"} in headers
          {:ok, %{status: 200, body: Jason.encode!(%{"access_token" => "test-access"})}}

        :post, url, headers, body ->
          assert url ==
                   "https://recaptchaenterprise.googleapis.com/v1/projects/test-project/assessments"

          assert {"authorization", "Bearer test-access"} in headers

          assert Jason.decode!(body) == %{
                   "event" => %{
                     "token" => "fresh-token",
                     "siteKey" => "public-site-key",
                     "expectedAction" => "auth_login"
                   }
                 }

          {:ok, %{status: 200, body: Jason.encode!(result)}}
      end
    ]

    RecaptchaVerifier.verify(%{"token" => "fresh-token"}, %{action: "auth_login"},
      web_recaptcha: Keyword.merge(cfg, overrides)
    )
  end

  test "accepts a valid assessment with exact host, action, freshness and score" do
    assert {:ok, %{verdict: "RECAPTCHA_PASSED"}} = verify(assessment())
    assert {:ok, _} = verify(put_in(assessment(), ["riskAnalysis", "score"], 0.5))
  end

  test "rejects invalid, reused, wrong-action, wrong-host and low-score tokens" do
    for {path, value, reason} <- [
          {["tokenProperties", "valid"], false, "recaptcha_token_invalid"},
          {["tokenProperties", "valid"], "true", "recaptcha_token_invalid"},
          {["tokenProperties", "action"], "auth_register", "recaptcha_action_mismatch"},
          {["tokenProperties", "hostname"], "elix.cool.evil.test", "recaptcha_hostname_mismatch"},
          {["riskAnalysis", "score"], 0.1, "recaptcha_risk_rejected"},
          {["riskAnalysis", "score"], "0.9", "integrity_verifier_unavailable"}
        ] do
      assert {:error, ^reason, _} = verify(put_in(assessment(), path, value))
    end
  end

  test "rejects expired, future and missing timestamps" do
    for timestamp <- [
          nil,
          "invalid",
          DateTime.to_iso8601(DateTime.add(DateTime.utc_now(), -121)),
          DateTime.to_iso8601(DateTime.add(DateTime.utc_now(), 30))
        ] do
      assert {:error, "recaptcha_token_expired", _} =
               verify(put_in(assessment(), ["tokenProperties", "createTime"], timestamp))
    end
  end

  test "fails closed on malformed assessments and missing configuration" do
    for result <- [%{}, %{"tokenProperties" => []}, %{"tokenProperties" => %{"valid" => true}}] do
      assert {:error, "integrity_verifier_unavailable", _} = verify(result)
    end

    for cfg <- [[site_key: nil], [project_id: nil], [allowed_hostnames: []], [min_score: 0]] do
      assert {:error, "integrity_verifier_unavailable", _} = verify(assessment(), cfg)
    end

    assert {:error, "recaptcha_missing_token", _} =
             RecaptchaVerifier.verify(%{"token" => " "}, %{action: "auth_login"})
  end

  test "fails closed when metadata or assessment service is unavailable" do
    for response <- [
          {:error, :timeout},
          {:ok, %{status: 403, body: "denied"}},
          {:ok, %{status: 200, body: "not json"}}
        ] do
      assert {:error, "integrity_verifier_unavailable", _} =
               verify(assessment(), http_client: fn _, _, _, _ -> response end)
    end

    assert {:error, "integrity_verifier_unavailable", _} =
             verify(assessment(),
               http_client: fn
                 :get, _, _, _ ->
                   {:ok, %{status: 200, body: Jason.encode!(%{"access_token" => "test"})}}

                 :post, _, _, _ ->
                   {:error, :timeout}
               end
             )
  end
end

