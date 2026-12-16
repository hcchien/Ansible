defmodule AnsibleRelay.Web.Controllers.V3VerificationController do
  @moduledoc """
  V3 Phase 2 progressive verification funnel & cross-device QR draft handoff
  endpoints on Elix Core API.

  Routes:
    * `POST   /api/v3/verify/sms/start`        (Session + P0 `bind_phone`)
    * `POST   /api/v3/verify/sms/complete`     (Session → Lv.1 source grant + transfer invalidation + optional draft auto-publish)
    * `POST   /api/v3/verify/passport/complete` (Session + P0 `verify_document` → upgrades to Lv.2 + 90d transfer downgrade + optional draft auto-publish)
    * `POST   /api/v3/drafts/handoff`          (Session → short-lived TTL staged draft + QR payload)
    * `GET    /api/v3/drafts/handoff/:id`      (Session → poll status)
    * `DELETE /api/v3/drafts/handoff/:id`      (Session → cancel & delete)
  """

  import Plug.Conn

  alias AnsibleRelay.{
    ClientIntegrity,
    HostedCustody,
    HostedQualifications,
    StagedDrafts,
    VerificationClient
  }

  alias AnsibleRelay.Web.Plugs.VerifyHostedSession

  # POST /api/v3/verify/oauth/start
  def oauth_start(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account

      with {:ok, _integrity} <-
             ClientIntegrity.verify(
               params["client_integrity"],
               "bind_oauth",
               %{remote_ip: remote_ip(conn)}
             ),
           {:ok, result} <-
             VerificationClient.oauth_start(
               params["provider"],
               account.did,
               params["redirect_uri"]
             ) do
        send_json(conn, 201, result)
      else
        {:error, status, payload} when is_integer(status) and is_map(payload) ->
          send_json(conn, status, payload)
      end
    end
  end

  # POST /api/v3/verify/oauth/complete
  def oauth_complete(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account
      allow_transfer = params["allow_transfer"] == true

      case VerificationClient.oauth_complete(
             params["provider"],
             account.did,
             params["code"],
             params["state"],
             params["redirect_uri"],
             allow_transfer
           ) do
        {:ok, result} ->
          finalize_verification(conn, account, 1, result, params["handoff_id"])

        {:error, status, payload} ->
          send_json(conn, status, payload)
      end
    end
  end

  # POST /api/v3/verify/sms/start
  def sms_start(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account

      with {:ok, _integrity} <-
             ClientIntegrity.verify(
               params["client_integrity"],
               "bind_phone",
               %{remote_ip: remote_ip(conn)}
             ),
           {:ok, result} <- VerificationClient.sms_start(account.did, params["phone"]) do
        send_json(conn, 201, result)
      else
        {:error, status, payload} when is_integer(status) and is_map(payload) ->
          send_json(conn, status, payload)
      end
    end
  end

  # POST /api/v3/verify/sms/complete
  def sms_complete(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account
      allow_transfer = params["allow_transfer"] == true

      case VerificationClient.sms_complete(
             params["challenge_id"],
             account.did,
             params["code"],
             allow_transfer
           ) do
        {:ok, result} ->
          finalize_verification(conn, account, 1, result, params["handoff_id"])

        {:error, status, payload} ->
          send_json(conn, status, payload)
      end
    end
  end

  # POST /api/v3/verify/passport/challenge
  def passport_challenge(conn, _params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account

      case VerificationClient.passport_challenge(account.did) do
        {:ok, result} ->
          send_json(conn, 201, result)

        {:error, status, payload} ->
          send_json(conn, status, payload)
      end
    end
  end

  # POST /api/v3/verify/passport/complete
  def passport_complete(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account
      allow_transfer = params["allow_transfer"] == true

      with {:ok, _integrity} <-
             ClientIntegrity.verify(
               params["client_integrity"],
               "verify_document",
               %{remote_ip: remote_ip(conn)}
             ),
           {:ok, result} <-
             VerificationClient.passport_complete(
               account.did,
               params["proof_envelope"],
               allow_transfer
             ) do
        finalize_verification(conn, account, 2, result, params["handoff_id"])
      else
        {:error, status, payload} when is_integer(status) and is_map(payload) ->
          send_json(conn, status, payload)
      end
    end
  end

  # POST /api/v3/drafts/handoff
  def create_draft_handoff(conn, params) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      account = conn.assigns.hosted_account

      case StagedDrafts.create(account, params) do
        {:ok, draft} ->
          send_json(conn, 201, %{
            handoff_id: draft.handoff_id,
            status: draft.status,
            required_tier: draft.required_tier,
            qr_payload: StagedDrafts.qr_payload(draft),
            expires_at: DateTime.to_iso8601(draft.expires_at),
            disclosure:
              "Draft is temporarily staged on the server until verification completes or TTL expires, then automatically deleted."
          })

        {:error, :private_content} ->
          send_json(conn, 422, %{error: "private_content_not_relayable"})

        {:error, reason} ->
          send_json(conn, 422, %{error: Atom.to_string(reason)})
      end
    end
  end

  # GET /api/v3/drafts/handoff/:handoff_id
  def show_draft_handoff(conn, %{"handoff_id" => handoff_id}) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      case StagedDrafts.get_for_account(conn.assigns.hosted_account, handoff_id) do
        {:ok, draft} ->
          send_json(conn, 200, %{
            handoff_id: draft.handoff_id,
            status: draft.status,
            required_tier: draft.required_tier,
            board_id: draft.board_id,
            entity_type: draft.entity_type,
            published_op_id: draft.published_op_id,
            published_publication_id: draft.published_op_id,
            expires_at: DateTime.to_iso8601(draft.expires_at)
          })

        {:error, :not_found} ->
          send_json(conn, 404, %{error: "draft_not_found"})

        {:error, :forbidden} ->
          send_json(conn, 403, %{error: "forbidden"})
      end
    end
  end

  # DELETE /api/v3/drafts/handoff/:handoff_id
  def delete_draft_handoff(conn, %{"handoff_id" => handoff_id}) do
    conn = VerifyHostedSession.call(conn)

    if conn.halted do
      conn
    else
      case StagedDrafts.cancel(conn.assigns.hosted_account, handoff_id) do
        :ok ->
          send_json(conn, 200, %{deleted: true})

        {:error, :not_found} ->
          send_json(conn, 404, %{error: "draft_not_found"})

        {:error, :forbidden} ->
          send_json(conn, 403, %{error: "forbidden"})

        {:error, :draft_already_published} ->
          send_json(conn, 409, %{error: "draft_already_published"})
      end
    end
  end

  defp finalize_verification(conn, account, earned_tier, result, handoff_id) do
    with true <-
           result["verified"] == true and result["account_id"] == account.did and
             result["trust_tier"] == earned_tier,
         {:ok, updated_account} <-
           HostedQualifications.grant(account.did, result["source"], earned_tier,
             verified_attributes: result["verified_attributes"] || [],
             expires_at: result["expires_at"],
             attribute_expires_at: result["attribute_expires_at"] || %{}
           ) do
      AnsibleRelay.Metrics.inc("elix_v3_verifications_total", %{
        tier: Integer.to_string(earned_tier),
        source: result["source"],
        outcome: "success"
      })

      finish_verification(conn, updated_account, result, handoff_id)
    else
      _ -> send_json(conn, 502, %{error: "invalid_verification_result"})
    end
  end

  defp finish_verification(conn, updated_account, result, handoff_id) do
    downgraded = result["downgraded_account_id"]

    if is_binary(downgraded) and downgraded != "" and downgraded != updated_account.did do
      _ = HostedQualifications.invalidate(downgraded, result["source"], "revoked")
    end

    published_draft =
      if is_binary(handoff_id) and handoff_id != "" do
        case StagedDrafts.publish_for_account(conn, updated_account, handoff_id) do
          {:ok, pub} -> pub
          _ -> nil
        end
      else
        nil
      end

    resp = %{
      verified: true,
      source: result["source"],
      account: HostedCustody.public_account_view(updated_account),
      verified_attributes: updated_account.verified_attributes || [],
      transferred: result["transferred"] == true,
      downgraded_account_id: downgraded,
      cooldown_until: result["cooldown_until"],
      published_draft: published_draft
    }

    # Pass minimal-disclosure Silent Wallet VCs straight through to the device
    # without persisting them on Elix Core API.
    resp =
      if is_list(result["silent_credentials"]) and result["silent_credentials"] != [] do
        Map.put(resp, :silent_credentials, result["silent_credentials"])
      else
        resp
      end

    send_json(conn, 200, resp)
  end

  defp remote_ip(conn) do
    case get_req_header(conn, "x-forwarded-for") do
      [forwarded | _] -> forwarded |> String.split(",") |> List.first() |> String.trim()
      _ -> conn.remote_ip |> :inet.ntoa() |> to_string()
    end
  end

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
