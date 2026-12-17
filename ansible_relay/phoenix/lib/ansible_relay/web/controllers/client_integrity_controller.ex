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

  # The commitment hides the action, installation key, actor role and other
  # device material. The issuer checks it against the encrypted request.
  def community_authorization(conn, params) do
    conn = put_resp_header(conn, "cache-control", "private, no-store")

    with key when is_binary(key) <-
           Application.get_env(:ansible_relay, :community_authorization_key),
         {:ok, <<secret::binary-size(32)>>} <- Base.decode16(key, case: :mixed),
         true <- secret != <<0::256>>,
         ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         digest when is_binary(digest) <- params["commitment"],
         {:ok, <<_::256>>} <- Base.url_decode64(digest, padding: false),
         {:ok, %{did: did, platform: "ios"}} <-
           AnsibleRelay.CommunitySession.check(token, params["client_integrity"]) do
      nonce = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
      expires = System.system_time(:second) + 60
      payload = Jason.encode!(["elix:cv:authorization:v1", did, "ios", digest, nonce, expires])
      mac = :crypto.mac(:hmac, :sha256, secret, payload)

      send_json(conn, 200, %{
        authorization:
          Base.url_encode64(payload, padding: false) <>
            "." <> Base.url_encode64(mac, padding: false)
      })
    else
      _ -> send_json(conn, 403, %{error: "verification_pending"})
    end
  end

  # Issuer-only lookup. The request never carries a peer, role or operation.
  def community_status(conn, _) do
    conn = put_resp_header(conn, "cache-control", "private, no-store")

    with service when service in ["ansible-relay-dev", "ansible-relay-prod"] <-
           System.get_env("K_SERVICE"),
         true <- service == "ansible-relay-dev" or System.get_env("ELIX_CV_PRODUCTION") == "true",
         key when is_binary(key) <-
           Application.get_env(:ansible_relay, :community_authorization_key),
         {:ok, <<secret::binary-size(32)>>} <- Base.decode16(key, case: :mixed),
         true <- secret != <<0::256>>,
         ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         [body, sig] <- String.split(token, ".", parts: 2),
         {:ok, raw} <- Base.url_decode64(body, padding: false),
         {:ok, <<mac::binary-size(32)>>} <- Base.url_decode64(sig, padding: false),
         true <- Plug.Crypto.secure_compare(mac, :crypto.mac(:hmac, :sha256, secret, raw)),
         {:ok, ["elix:cv:account:v1", did, ts, nonce]}
         when is_binary(did) and is_integer(ts) and is_binary(nonce) <- Jason.decode(raw),
         true <- abs(System.system_time(:second) - ts) <= 30,
         true <- Regex.match?(~r/^did:elix:z[a-z2-7]{51}[aq]$/, did) do
      case AnsibleRelay.HostedQualifications.current(did) do
        %{exported_at: nil, custody_class: "hosted_custody"} = account ->
          grant = (account.verification_grants || %{})["passport_nfc"] || %{}

          send_json(conn, 200, %{
            nonce: nonce,
            hosted: true,
            handle: account.handle,
            tier: account.trust_tier,
            passport: grant["tier"] == 2,
            status: grant["status"],
            expires: grant["expires_at"]
          })

        _ ->
          send_json(conn, 200, %{nonce: nonce, hosted: false})
      end
    else
      _ -> send_json(conn, 403, %{error: "verification_pending"})
    end
  end

  defp send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
