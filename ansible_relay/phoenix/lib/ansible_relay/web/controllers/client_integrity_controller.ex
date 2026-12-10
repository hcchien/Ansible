defmodule AnsibleRelay.Web.Controllers.ClientIntegrityController do
  @moduledoc """
  Issues single-use P0 client integrity challenges for iOS App Attest,
  Android Play Integrity, and Web reCAPTCHA Enterprise.
  """

  import Plug.Conn

  alias AnsibleRelay.ClientIntegrity

  # POST /api/v1/integrity/challenges
  def create_challenge(conn, params) do
    platform = params["platform"]
    action = params["action"]

    case ClientIntegrity.issue_challenge(platform, action) do
      {:ok, challenge} ->
        send_json(conn, 201, %{
          challenge_id: challenge.challenge_id,
          nonce: challenge.nonce,
          platform: challenge.platform,
          action: challenge.action,
          expires_at: DateTime.to_iso8601(challenge.expires_at)
        })

      {:error, reason_code, detail} ->
        send_json(conn, 422, %{
          error: reason_code,
          detail: detail
        })
    end
  end

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
