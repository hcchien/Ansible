defmodule AnsibleRelay.RecaptchaFixture do
  def config(valid_token \\ "ok") do
    [
      project_id: "test-project",
      site_key: "public-test-key",
      allowed_hostnames: ["forum.elix.cool"],
      min_score: 0.5,
      http_client: fn
        :get, _url, _headers, nil ->
          {:ok, %{status: 200, body: Jason.encode!(%{"access_token" => "test-access-token"})}}

        :post, _url, _headers, body ->
          event = Jason.decode!(body)["event"]

          {:ok,
           %{
             status: 200,
             body:
               Jason.encode!(%{
                 "tokenProperties" => %{
                   "valid" => event["token"] == valid_token,
                   "hostname" => "forum.elix.cool",
                   "action" => event["expectedAction"],
                   "createTime" => DateTime.to_iso8601(DateTime.utc_now())
                 },
                 "riskAnalysis" => %{"score" => 0.9}
               })
           }}
      end
    ]
  end
end

