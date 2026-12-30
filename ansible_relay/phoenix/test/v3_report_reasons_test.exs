defmodule AnsibleRelay.V3ReportReasonsTest do
  use ExUnit.Case, async: false
  use Plug.Test
  import Ecto.Query
  alias AnsibleRelay.{Repo, HostedCustody}
  alias AnsibleRelay.Db.{SafetyEvent, HostedContent}
  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Web.Router
  @opts Router.init([])

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    AnsibleRelay.ForumHost.ReportRateLimiter.reset()
    {author, author_token} = account()
    {reader, token} = account()

    {:ok, board} =
      Store.create_board(%{
        intent_id: Ecto.UUID.generate(),
        author_did: author.did,
        title: "Safety test",
        description: "",
        tags: [],
        posting_policy: %{"min_post_tier" => 0, "required_attributes" => []}
      })

    response =
      request(
        "/api/v3/content",
        %{
          "entity_type" => "thread",
          "entity_id" => "safety-target",
          "payload" => %{
            "boardId" => board.hosted_board_id,
            "title" => "Target",
            "content" => "Body"
          }
        },
        author_token
      )

    assert response.status == 201
    %{author: author, reader: reader, token: token, author_token: author_token}
  end

  defp account do
    id = System.unique_integer([:positive])

    {:ok, account} =
      HostedCustody.register(%{
        handle: "safety_#{id}",
        auth_method: "email",
        auth_subject: "safety-#{id}@example.test"
      })

    {:ok, session} = HostedCustody.create_session(account, "ios", "test")
    {account, session.token}
  end

  defp request(path, body, token) do
    conn =
      conn(:post, path, Jason.encode!(body)) |> put_req_header("content-type", "application/json")

    conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn
    Router.call(conn, @opts)
  end

  defp report(token, extra) do
    request(
      "/api/v3/safety/reports",
      Map.merge(
        %{
          "event_type" => "block_user",
          "entity_type" => "thread",
          "entity_id" => "safety-target",
          "reason_code" => "harassment",
          "note" => "private report note"
        },
        extra
      ),
      token
    )
  end

  alias AnsibleRelay.Db.{ForumHostModerationAction, ForumHostReport, HostedAccount}
  alias AnsibleRelay.ForumHost.{Moderation, ReportRateLimiter, ReportReason}

  @new_reasons ~w(suspected_misinformation suspected_automated_or_ai_account)
  @legacy_reasons ~w(spam harassment illegal_content off_topic impersonation other)
  @event_fields ~w(event_type id inserted_at reason_code reporter_did status subject_did target_kind target_ref)

  defp get_as(token, path) do
    conn(:get, path) |> put_req_header("authorization", "Bearer " <> token) |> Router.call(@opts)
  end

  defp make_admin(did, author_of_board) do
    old = System.get_env("ELIX_SAFETY_ADMIN_DIDS")
    old_owner = Application.get_env(:ansible_relay, :forum_host_owner_did)
    System.put_env("ELIX_SAFETY_ADMIN_DIDS", did)
    if author_of_board, do: Application.put_env(:ansible_relay, :forum_host_owner_did, did)

    on_exit(fn ->
      if old,
        do: System.put_env("ELIX_SAFETY_ADMIN_DIDS", old),
        else: System.delete_env("ELIX_SAFETY_ADMIN_DIDS")

      Application.put_env(:ansible_relay, :forum_host_owner_did, old_owner)
    end)
  end

  defp operator do
    {operator, admin} = account()
    make_admin(operator.did, true)
    admin
  end

  defp payload(reason) do
    %{"event_type" => "report_content", "reason_code" => reason, "note" => nil}
  end

  defp decode(conn), do: Jason.decode!(conn.resp_body)

  defp board do
    Repo.one!(from(c in HostedContent, where: c.entity_id == "safety-target", select: c.board_id))
  end

  defp snapshot do
    %{
      actions: Repo.aggregate(ForumHostModerationAction, :count),
      freezes: Repo.query!("SELECT count(*) FROM identity_account_freezes", [], log: false).rows,
      content: Repo.all(from(c in HostedContent, order_by: c.sequence)),
      accounts: Repo.all(from(a in HostedAccount, order_by: a.id)),
      moderation: Moderation.moderation_state(board())
    }
  end

  test "canonical enum appends new reasons before other and preserves legacy order" do
    assert ReportReason.codes() ==
             ~w(spam harassment illegal_content off_topic impersonation
                suspected_misinformation suspected_automated_or_ai_account other)

    for code <- @new_reasons do
      assert ReportReason.valid?(code)
      refute ReportReason.requires_note?(code)
    end
  end

  for reason <- ~w(suspected_misinformation suspected_automated_or_ai_account) do
    @reason reason

    test "#{reason} enters the private P12 queue and history after manual review", ctx do
      admin = operator()

      created =
        report(ctx.token, %{
          "event_type" => "report_content",
          "reason_code" => @reason,
          "note" => "private evidence"
        })

      assert created.status == 201
      event = decode(created)["event"]
      assert Enum.sort(Map.keys(event)) == @event_fields
      assert event["reason_code"] == @reason
      assert event["status"] == "open"

      duplicate = report(ctx.token, payload("spam"))
      assert duplicate.status == 200
      assert decode(duplicate)["event"] == event

      assert get_as(ctx.token, "/api/v3/safety/cases").status == 403
      assert decode(get_as(admin, "/api/v3/notifications"))["safety_open"] == 1

      assert [row] = decode(get_as(admin, "/api/v3/safety/cases"))["cases"]
      assert row["id"] == event["id"]
      assert row["reason_code"] == @reason
      assert row["note"] == "private evidence"
      assert row["can_remove"] == true

      decision = %{"id" => event["id"], "decision" => "dismissed", "reason" => "Reviewed"}
      assert request("/api/v3/safety/decisions", decision, admin).status == 200
      assert decode(get_as(admin, "/api/v3/safety/cases"))["cases"] == []

      assert [%{"reason_code" => @reason, "status" => "dismissed"}] =
               decode(get_as(admin, "/api/v3/safety/cases?view=history"))["cases"]

      assert Repo.aggregate(ForumHostModerationAction, :count) == 0
    end

    test "#{reason} can be used as an explicit manual removal reason", ctx do
      admin = operator()
      created = report(ctx.token, payload(@reason))
      assert created.status == 201
      id = decode(created)["event"]["id"]

      body = %{
        "id" => id,
        "decision" => "remove",
        "reason" => "Manual review",
        "public_reason" => "unknown_reason"
      }

      assert request("/api/v3/safety/decisions", body, admin).status == 422
      assert Repo.aggregate(ForumHostModerationAction, :count) == 0

      assert request("/api/v3/safety/decisions", %{body | "public_reason" => @reason}, admin).status ==
               200

      assert [%{target_ref: "safety-target", reason_code: @reason}] =
               Moderation.moderation_state(board()).removed_posts
    end
  end

  test "automated or AI account report accepts a profile target", ctx do
    assert {:ok, _} =
             AnsibleRelay.HostedContentStore.write(nil, ctx.author, %{
               "entity_type" => "profile",
               "entity_id" => ctx.author.did,
               "payload" => %{"displayName" => "Author"}
             })

    admin = operator()

    created =
      report(ctx.token, %{
        "event_type" => "report_content",
        "entity_type" => "profile",
        "entity_id" => ctx.author.did,
        "reason_code" => "suspected_automated_or_ai_account",
        "note" => nil
      })

    assert created.status == 201
    event = decode(created)["event"]
    assert event["target_kind"] == "profile"
    assert event["target_ref"] == "profile:" <> ctx.author.did
    assert event["subject_did"] == ctx.author.did

    assert [%{"reason_code" => "suspected_automated_or_ai_account", "can_remove" => false}] =
             decode(get_as(admin, "/api/v3/safety/cases"))["cases"]
  end

  test "legacy clients can still submit every existing reason with the original shape", ctx do
    admin = operator()

    for code <- @legacy_reasons do
      ReportRateLimiter.reset()
      Repo.delete_all(SafetyEvent)

      body = %{
        "event_type" => "block_user",
        "entity_type" => "thread",
        "entity_id" => "safety-target",
        "reason_code" => code,
        "note" => "legacy note"
      }

      created = request("/api/v3/safety/reports", body, ctx.token)
      assert created.status == 201
      event = decode(created)["event"]
      assert Map.keys(decode(created)) == ["event"]
      assert Enum.sort(Map.keys(event)) == @event_fields
      assert event["reason_code"] == code

      retry = request("/api/v3/safety/reports", body, ctx.token)
      assert retry.status == 200
      assert decode(retry)["event"] == event

      queue = decode(get_as(admin, "/api/v3/safety/cases"))
      assert Enum.sort(Map.keys(queue)) == ~w(account_did cases history next open)
      assert [%{"reason_code" => ^code}] = queue["cases"]
    end
  end

  test "unknown and malformed reasons keep the original rejection", ctx do
    for code <- [
          nil,
          "",
          "invalid",
          "abuse",
          "misinformation",
          "SUSPECTED_MISINFORMATION",
          "疑似假資訊",
          "疑似自動化或 AI 帳號",
          1,
          ["spam"]
        ] do
      response = report(ctx.token, %{"reason_code" => code})
      assert response.status == 422
      assert decode(response) == %{"error" => "invalid_reason_code"}
    end

    missing =
      request(
        "/api/v3/safety/reports",
        %{
          "event_type" => "report_content",
          "entity_type" => "thread",
          "entity_id" => "safety-target"
        },
        ctx.token
      )

    assert missing.status == 422
    assert decode(missing) == %{"error" => "invalid_reason_code"}

    for code <- @new_reasons do
      too_long =
        report(ctx.token, %{"reason_code" => code, "note" => String.duplicate("x", 2001)})

      assert too_long.status == 422
      assert decode(too_long) == %{"error" => "invalid_safety_event"}
    end

    other = report(ctx.token, %{"reason_code" => "other", "note" => " "})
    assert other.status == 422
    assert decode(other) == %{"error" => "invalid_reason_code"}
    assert Repo.aggregate(SafetyEvent, :count) == 0
  end

  test "multiple new-reason reports never create moderation actions or sanctions", ctx do
    operator()
    before = snapshot()

    Enum.each(1..3, fn _ ->
      {_, token} = account()

      for reason <- @new_reasons do
        ReportRateLimiter.reset()

        first = report(token, payload(reason))
        assert first.status in [201, 200]

        assert report(token, %{"event_type" => "block_user", "reason_code" => reason}).status in [
                 201,
                 200
               ]
      end
    end)

    for reason <- @new_reasons do
      {reader, token} = account()
      ReportRateLimiter.reset()
      assert report(token, payload(reason)).status == 201

      other_reason = List.first(@new_reasons -- [reason])

      assert {:ok, :created, _} =
               Moderation.create_report(%{
                 target_kind: "thread",
                 target_ref: "safety-target",
                 board_id: board(),
                 reporter_did: reader.did,
                 reason_code: reason,
                 note: nil
               })

      assert {:ok, :created, _} =
               Moderation.create_report(%{
                 target_kind: "post",
                 target_ref: "another-post",
                 board_id: board(),
                 reporter_did: reader.did,
                 reason_code: other_reason,
                 note: "evidence"
               })
    end

    reasons = SafetyEvent |> Repo.all() |> Enum.map(& &1.reason_code) |> MapSet.new()
    assert reasons == MapSet.new(@new_reasons)
    assert Enum.all?(Repo.all(SafetyEvent), &(&1.status == "open" and is_nil(&1.reviewer_did)))

    # Creating reporters adds accounts; compare the reported author's account.
    after_reports = snapshot()
    author_before = Enum.find(before.accounts, &(&1.id == ctx.author.id))
    author_after = Enum.find(after_reports.accounts, &(&1.id == ctx.author.id))

    assert %{after_reports | accounts: []} == %{before | accounts: []}
    assert author_after == author_before
    assert after_reports.actions == 0
    assert after_reports.freezes == [[0]]
    assert AnsibleRelay.ReadModel.Queries.content("thread", "safety-target")
  end

  test "signed legacy safety reports and board reports accept new reasons", ctx do
    alias AnsibleRelay.{IdentityCache, ForumHost.SignedIntent}

    case IdentityCache.start_link([]) do
      {:ok, _} -> :ok
      {:error, {:already_started, _}} -> :ok
    end

    original = Application.get_env(:ansible_relay, :forum_host_base_url)
    Application.put_env(:ansible_relay, :forum_host_base_url, "http://localhost:4001")

    on_exit(fn ->
      if original,
        do: Application.put_env(:ansible_relay, :forum_host_base_url, original),
        else: Application.delete_env(:ansible_relay, :forum_host_base_url)
    end)

    {public_key, private_key} = :crypto.generate_key(:eddsa, :ed25519)
    reporter = "did:elix:new-reason-reporter"

    :ok =
      IdentityCache.put(reporter, Base.encode16(public_key, case: :lower), "new-reason-nullifier")

    for reason <- @new_reasons ++ ["spam", "invalid"] do
      now = DateTime.utc_now()

      params = %{
        "action" => "report_content",
        "author_did" => reporter,
        "created_at" => DateTime.to_iso8601(now),
        "expires_at" => now |> DateTime.add(300, :second) |> DateTime.to_iso8601(),
        "intent_id" => Ecto.UUID.generate(),
        "report" => %{
          "reason_code" => reason,
          "subject_did" => ctx.author.did,
          "target_kind" => "post",
          "target_ref" => "signed-" <> reason
        },
        "target_relay" => "http://localhost:4001",
        "type" => "io.trisaura.safety.report",
        "version" => 1
      }

      signature =
        :crypto.sign(:eddsa, :none, SignedIntent.canonical_json(params), [private_key, :ed25519])
        |> Base.encode16(case: :lower)

      response = request("/api/v1/safety/reports", Map.put(params, "signature", signature), nil)

      if reason == "invalid" do
        assert response.status == 422
        assert decode(response) == %{"error" => "invalid_reason_code"}
      else
        assert response.status == 201
        assert decode(response)["event"]["reason_code"] == reason
      end
    end

    {moderator, _} = account()
    old_owner = Application.get_env(:ansible_relay, :forum_host_owner_did)
    Application.put_env(:ansible_relay, :forum_host_owner_did, moderator.did)
    on_exit(fn -> Application.put_env(:ansible_relay, :forum_host_owner_did, old_owner) end)

    for reason <- @new_reasons do
      assert {:ok, :created, report} =
               Moderation.create_report(%{
                 target_kind: "thread",
                 target_ref: "board-" <> reason,
                 board_id: board(),
                 reporter_did: ctx.reader.did,
                 reason_code: reason
               })

      assert report.reason_code == reason
    end

    assert {:ok, reports} = Moderation.list_reports(moderator.did)
    assert reports |> Enum.map(& &1.reason_code) |> Enum.sort() == Enum.sort(@new_reasons)

    [first, second] = Enum.sort_by(reports, & &1.id)

    assert {:ok, action} =
             Moderation.create_action(%{
               moderator_did: moderator.did,
               board_id: board(),
               target_ref: first.target_ref,
               action: "dismiss_report",
               reason_code: first.reason_code,
               report_id: first.id
             })

    assert action.reason_code == first.reason_code
    assert Repo.get!(ForumHostReport, second.id).status == "open"
  end
end
