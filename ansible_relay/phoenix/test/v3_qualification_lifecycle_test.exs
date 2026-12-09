defmodule AnsibleRelay.V3QualificationLifecycleTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias AnsibleRelay.{HostedCustody, HostedQualifications, Repo}
  alias AnsibleRelay.Db.{HostedAccount, HostedSession}
  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Web.Router
  @opts Router.init([])
  @events_token "test-only-verification-events-token-at-least-32-bytes"

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    saved =
      for key <- [
            :client_integrity,
            :verification_service,
            :verification_events_token,
            :v3_email_otp_sender
          ],
          do: {key, Application.fetch_env(:ansible_relay, key)}

    Application.put_env(:ansible_relay, :client_integrity, enabled: false, allow_dev_bypass: true)
    Application.put_env(:ansible_relay, :verification_events_token, @events_token)

    Application.put_env(:ansible_relay, :verification_service,
      adapter: fn _, _ -> flunk("ordinary login/posting must not request a new verification") end
    )

    pid = self()

    Application.put_env(:ansible_relay, :v3_email_otp_sender, fn email, code, purpose ->
      send(pid, {:otp, email, code, purpose})
      :ok
    end)

    on_exit(fn ->
      for {key, value} <- saved do
        case value do
          {:ok, old} -> Application.put_env(:ansible_relay, key, old)
          :error -> Application.delete_env(:ansible_relay, key)
        end
      end
    end)

    id = System.unique_integer([:positive])
    email = "qual-#{id}@example.test"

    {:ok, account} =
      HostedCustody.register(%{handle: "qual_#{id}", auth_method: "email", auth_subject: email})

    {:ok, session} = HostedCustody.create_session(account, "ios", "dev_bypass")
    %{account: account, email: email, session: session}
  end

  defp request(method, path, body \\ %{}, token \\ nil) do
    c =
      conn(method, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")

    c = if token, do: put_req_header(c, "authorization", "Bearer " <> token), else: c
    Router.call(c, @opts)
  end

  defp login(email) do
    start = request(:post, "/api/v3/auth/email/start", %{"purpose" => "login", "email" => email})
    assert start.status == 201
    assert_receive {:otp, ^email, code, "login"}

    verify =
      request(:post, "/api/v3/auth/email/verify", %{
        "challenge_id" => Jason.decode!(start.resp_body)["challenge_id"],
        "email" => email,
        "code" => code,
        "purpose" => "login",
        "client_type" => "ios",
        # Untrusted claims must never upgrade or restore qualifications.
        "trust_tier" => 2,
        "verified_attributes" => ["twn_citizen", "age_18_plus"]
      })

    assert verify.status == 200
    Jason.decode!(verify.resp_body)
  end

  defp grant(account, opts \\ []) do
    HostedQualifications.grant(
      account.did,
      "passport_nfc",
      2,
      Keyword.merge(
        [
          verified_attributes: ["twn_citizen", "age_18_plus"],
          expires_at: DateTime.add(DateTime.utc_now(), 3600)
        ],
        opts
      )
    )
  end

  defp board(account, tier \\ 2, attrs \\ []) do
    {:ok, b} =
      Store.create_board(%{
        intent_id: "qual_board_#{System.unique_integer([:positive])}",
        author_did: account.did,
        title: "Qualification lifecycle #{System.unique_integer([:positive])}",
        description: "",
        tags: [],
        posting_policy: %{"min_post_tier" => tier, "required_attributes" => attrs}
      })

    b.hosted_board_id
  end

  defp post(token, board_id, opts \\ []) do
    request(
      :post,
      "/api/v3/ops",
      %{
        "entity_type" => Keyword.get(opts, :type, "thread"),
        "entity_id" => Keyword.get(opts, :id, "qual_#{System.unique_integer([:positive])}"),
        "op_type" => Keyword.get(opts, :op, "insert"),
        "payload" =>
          Keyword.get(opts, :payload, %{
            "boardId" => board_id,
            "title" => "Hello",
            "content" => "Body"
          })
      },
      token
    )
  end

  defp expire(account, source, attribute \\ nil) do
    stored = Repo.get!(HostedAccount, account.id)

    path =
      if attribute,
        do: [source, "attributes", attribute, "expires_at"],
        else: [source, "expires_at"]

    grants =
      put_in(
        stored.verification_grants,
        path,
        DateTime.to_iso8601(DateTime.add(DateTime.utc_now(), -1))
      )

    stored |> HostedAccount.changeset(%{verification_grants: grants}) |> Repo.update!()
  end

  test "session expiry and ordinary login preserve valid qualifications without mobile verification",
       ctx do
    {:ok, verified} = grant(ctx.account)
    before = verified.verification_grants

    ctx.session.session
    |> HostedSession.changeset(%{expires_at: DateTime.add(DateTime.utc_now(), -1)})
    |> Repo.update!()

    assert request(:get, "/api/v3/auth/me", %{}, ctx.session.token).status == 401

    body = login(ctx.email)
    assert body["account"]["did"] == ctx.account.did
    assert body["account"]["trust_tier"] == 2
    assert body["account"]["verified_attributes"] == ["age_18_plus", "twn_citizen"]
    assert Repo.get!(HostedAccount, ctx.account.id).verification_grants == before
    assert post(body["session"]["session_token"], board(ctx.account)).status == 202

    assert request(:post, "/api/v3/auth/logout", %{}, body["session"]["session_token"]).status ==
             200

    assert login(ctx.email)["account"]["trust_tier"] == 2
    assert Repo.get!(HostedAccount, ctx.account.id).verification_grants == before
  end

  test "expiry during a session denies the next write and re-login cannot renew it", ctx do
    {:ok, _} = grant(ctx.account)
    id = board(ctx.account)
    assert post(ctx.session.token, id).status == 202
    expire(ctx.account, "passport_nfc")
    # A stale account/cache must not override effective grant validity.
    AnsibleRelay.DidAccountCache.put(
      ctx.account.did,
      ctx.account.public_key_hex,
      ctx.account.handle,
      reputation_tier: "verified_human"
    )

    denied = post(ctx.session.token, id)
    assert denied.status == 403
    assert Jason.decode!(denied.resp_body)["qualification_failures"] == ["expired"]
    assert request(:get, "/api/v3/auth/me", %{}, ctx.session.token).status == 200
    assert login(ctx.email)["account"]["trust_tier"] == 0
    assert post(ctx.session.token, board(ctx.account, 0)).status == 202
  end

  test "authenticated revocation/suspension affects an existing session but preserves OAuth",
       ctx do
    {:ok, _} = HostedQualifications.grant(ctx.account.did, "oauth_google", 1)
    {:ok, _} = grant(ctx.account)
    high = board(ctx.account)
    low = board(ctx.account, 1)

    for status <- ["revoked", "suspended"] do
      event = %{"account_id" => ctx.account.did, "source" => "passport_nfc", "status" => status}

      assert request(:post, "/api/v3/internal/verification/status", event, @events_token).status ==
               200

      assert request(:post, "/api/v3/internal/verification/status", event, @events_token).status ==
               200

      denied = post(ctx.session.token, high)
      assert denied.status == 403
      assert Jason.decode!(denied.resp_body)["qualification_failures"] == [status]
      assert post(ctx.session.token, low).status == 202
      assert login(ctx.email)["account"]["trust_tier"] == 1
    end
  end

  test "one attribute can expire or be revoked without clearing other valid qualifications",
       ctx do
    {:ok, _} = grant(ctx.account)
    expire(ctx.account, "passport_nfc", "twn_citizen")
    national = board(ctx.account, 2, ["twn_citizen"])
    adult = board(ctx.account, 2, ["age_18_plus"])
    assert post(ctx.session.token, national).status == 403
    assert post(ctx.session.token, adult).status == 202
    body = login(ctx.email)
    assert body["account"]["trust_tier"] == 2
    assert body["account"]["verified_attributes"] == ["age_18_plus"]

    {:ok, _} =
      HostedQualifications.invalidate(ctx.account.did, "passport_nfc", "revoked", "age_18_plus")

    assert post(ctx.session.token, adult).status == 403
    assert post(ctx.session.token, board(ctx.account)).status == 202
  end

  test "expired qualifications cannot bypass gates through edits or replies omitting boardId",
       ctx do
    {:ok, _} = grant(ctx.account)
    high = board(ctx.account)
    id = "qual_thread_#{System.unique_integer([:positive])}"
    assert post(ctx.session.token, high, id: id).status == 202
    expire(ctx.account, "passport_nfc")

    assert post(ctx.session.token, nil, id: id, op: "update", payload: %{"content" => "Edited"}).status ==
             403

    assert post(ctx.session.token, nil,
             type: "post",
             payload: %{"threadId" => id, "content" => "Reply"}
           ).status == 403

    assert post(ctx.session.token, nil,
             type: "comment",
             payload: %{"threadId" => id, "content" => "Comment"}
           ).status == 403

    # Users can still remove their own content after losing posting eligibility.
    assert post(ctx.session.token, nil, id: id, op: "delete", payload: %{}).status == 202
  end

  test "clients cannot grant qualifications through login or lifecycle events", ctx do
    assert login(ctx.email)["account"]["trust_tier"] == 0
    event = %{"account_id" => ctx.account.did, "source" => "passport_nfc", "status" => "revoked"}

    assert request(:post, "/api/v3/internal/verification/status", event, ctx.session.token).status ==
             401

    assert request(
             :post,
             "/api/v3/internal/verification/status",
             %{event | "status" => "active"},
             @events_token
           ).status == 422

    assert HostedQualifications.current(ctx.account.did).trust_tier == 0
    assert {:error, :invalid_verification_expiry} = grant(ctx.account, expires_at: "not-a-date")
    assert HostedQualifications.current(ctx.account.did).trust_tier == 0
  end

  test "board creation and owner polls require currently valid qualifications", ctx do
    attrs = %{
      "title" => "Qualified owner #{System.unique_integer([:positive])}",
      "min_post_tier" => 2,
      "posting_policy" => %{"poll_creation" => "owners"}
    }

    assert request(:post, "/api/v3/boards", attrs, ctx.session.token).status == 403
    {:ok, _} = grant(ctx.account)
    created = request(:post, "/api/v3/boards", attrs, ctx.session.token)
    assert created.status == 201
    board_id = Jason.decode!(created.resp_body)["board"]["hosted_board_id"]
    expire(ctx.account, "passport_nfc")
    denied = request(:post, "/api/v3/boards", attrs, ctx.session.token)
    assert denied.status == 403
    assert Jason.decode!(denied.resp_body)["qualification_failures"] == ["expired"]

    assert post(ctx.session.token, board_id,
             payload: %{"boardId" => board_id, "title" => "Owner poll", "poll" => %{}}
           ).status == 403
  end

  test "source-specific verification completion preserves other grants and issuer expiry", ctx do
    {:ok, passport} = grant(ctx.account)
    passport_before = passport.verification_grants["passport_nfc"]
    until = DateTime.to_iso8601(DateTime.add(DateTime.utc_now(), 1800))

    Application.put_env(:ansible_relay, :verification_service,
      adapter: fn
        "/api/v3/verify/oauth/complete", _ ->
          {:ok,
           %{
             "verified" => true,
             "source" => "oauth_google",
             "account_id" => ctx.account.did,
             "trust_tier" => 1,
             "expires_at" => until
           }}
      end
    )

    response =
      request(
        :post,
        "/api/v3/verify/oauth/complete",
        %{
          "provider" => "google",
          "code" => "server-verified",
          "state" => "state",
          "expires_at" => "2999-01-01T00:00:00Z",
          "trust_tier" => 2
        },
        ctx.session.token
      )

    assert response.status == 200
    assert Jason.decode!(response.resp_body)["account"]["trust_tier"] == 2
    stored = Repo.get!(HostedAccount, ctx.account.id)
    assert stored.verification_grants["passport_nfc"] == passport_before
    assert stored.verification_grants["oauth_google"]["expires_at"] == until
  end

  test "verification responses for another account fail closed", ctx do
    Application.put_env(:ansible_relay, :verification_service,
      adapter: fn _, _ ->
        {:ok,
         %{
           "verified" => true,
           "source" => "oauth_google",
           "account_id" => "did:elix:other",
           "trust_tier" => 1
         }}
      end
    )

    response =
      request(
        :post,
        "/api/v3/verify/oauth/complete",
        %{"provider" => "google"},
        ctx.session.token
      )

    assert response.status == 502
    assert HostedQualifications.current(ctx.account.did).trust_tier == 0
  end
end
