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
  @event_fields ~w(event_type id inserted_at reason_code reporter_did reviewer status subject_did target_kind target_ref)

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

    assert ReportReason.public_codes() == @legacy_reasons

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

      duplicate = report(ctx.token, payload(@reason))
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

    test "#{reason} requires a separate public reason for removal", ctx do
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
               422

      assert Repo.get!(SafetyEvent, id).status == "open"
      assert Repo.aggregate(ForumHostModerationAction, :count) == 0

      assert request("/api/v3/safety/decisions", %{body | "public_reason" => "spam"}, admin).status ==
               200

      assert Repo.get!(SafetyEvent, id).reason_code == @reason

      assert [%{target_ref: "safety-target", reason_code: "spam"}] =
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
      assert Enum.sort(Map.keys(queue)) == ~w(account_did cases history next open overdue)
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

      if reason == "suspected_misinformation" do
        profile =
          put_in(params, ["report"], %{
            "reason_code" => reason,
            "subject_did" => ctx.author.did,
            "target_kind" => "profile",
            "target_ref" => "profile:" <> ctx.author.did
          })

        profile_signature =
          :crypto.sign(:eddsa, :none, SignedIntent.canonical_json(profile), [
            private_key,
            :ed25519
          ])
          |> Base.encode16(case: :lower)

        rejected =
          request(
            "/api/v1/safety/reports",
            Map.put(profile, "signature", profile_signature),
            nil
          )

        assert rejected.status == 422
        assert decode(rejected) == %{"error" => "invalid_reason_code"}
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

    attrs = %{
      moderator_did: moderator.did,
      board_id: board(),
      target_ref: first.target_ref,
      action: "dismiss_report",
      reason_code: first.reason_code,
      report_id: first.id
    }

    for private_code <- @new_reasons do
      params = %{attrs | reason_code: private_code}
      assert {:error, :invalid_reason_code} = Moderation.create_action(params)
      refute ForumHostModerationAction.changeset(%ForumHostModerationAction{}, params).valid?
    end

    assert Repo.get!(ForumHostReport, first.id).status == "open"
    assert {:ok, action} = Moderation.create_action(%{attrs | reason_code: "other"})
    assert action.reason_code == "other"
    assert Repo.get!(ForumHostReport, second.id).status == "open"
  end

  defp web_request(path, body, token, origin, extra_headers \\ []) do
    c =
      conn(:post, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("cookie", "elix_session=" <> token)

    c = if origin, do: put_req_header(c, "origin", origin), else: c
    c = Enum.reduce(extra_headers, c, fn {k, v}, acc -> put_req_header(acc, k, v) end)
    Router.call(c, @opts)
  end

  defp web_body(reason) do
    %{
      "event_type" => "report_content",
      "entity_type" => "thread",
      "entity_id" => "safety-target",
      "reason_code" => reason
    }
  end

  defp board_body(reason) do
    %{
      "target_kind" => "thread",
      "target_ref" => "safety-target",
      "board_id" => board(),
      "reason_code" => reason,
      "note" => "private board evidence"
    }
  end

  test "platform duplicates are specific to the reporter, target and reason", ctx do
    reasons = ["spam", "harassment" | @new_reasons]

    ids =
      for reason <- reasons do
        ReportRateLimiter.reset()
        first = report(ctx.token, payload(reason))
        assert first.status == 201
        event = decode(first)["event"]

        again = report(ctx.token, payload(reason))
        assert again.status == 200
        assert decode(again)["event"]["id"] == event["id"]
        event["id"]
      end

    assert length(Enum.uniq(ids)) == 4
    assert Repo.aggregate(SafetyEvent, :count) == 4

    existing = Repo.get!(SafetyEvent, hd(ids))

    duplicate_attrs = %{
      event_type: existing.event_type,
      reporter_did: existing.reporter_did,
      subject_did: existing.subject_did,
      target_kind: existing.target_kind,
      target_ref: existing.target_ref,
      reason_code: existing.reason_code
    }

    assert {:error, changeset} =
             %SafetyEvent{}
             |> SafetyEvent.changeset(Map.put(duplicate_attrs, :status, "open"))
             |> Repo.insert()

    assert Enum.any?(changeset.errors, fn {_field, {_msg, opts}} ->
             opts[:constraint] == :unique
           end)

    Repo.update_all(from(e in SafetyEvent, where: e.id == ^existing.id),
      set: [status: "dismissed"]
    )

    ReportRateLimiter.reset()
    assert report(ctx.token, payload("spam")).status == 201
  end

  test "board duplicates are specific to the reason", ctx do
    for reason <- ["spam", "off_topic"] do
      first = request("/api/v1/forum-host/web/reports", board_body(reason), ctx.token)
      assert first.status == 201
      assert decode(first)["report"]["reviewer"] == "board"

      again = request("/api/v1/forum-host/web/reports", board_body(reason), ctx.token)
      assert again.status == 200
      assert decode(again)["report"]["id"] == decode(first)["report"]["id"]
      assert decode(again)["report"]["reviewer"] == "board"
    end

    assert Repo.aggregate(ForumHostReport, :count) == 2
    old = Repo.one!(from(r in ForumHostReport, where: r.reason_code == "spam"))

    assert {:error, _} =
             %ForumHostReport{}
             |> ForumHostReport.changeset(
               Map.take(old, [
                 :target_kind,
                 :target_ref,
                 :board_id,
                 :reporter_did,
                 :reason_code,
                 :status
               ])
             )
             |> Repo.insert()
  end

  test "new categories sent to board endpoints go to the private platform queue", ctx do
    admin = operator()

    for reason <- @new_reasons do
      created =
        web_request(
          "/api/v1/forum-host/web/reports",
          board_body(reason),
          ctx.token,
          "http://localhost:5173"
        )

      assert created.status == 201
      result = decode(created)["report"]
      assert result["reviewer"] == "platform"
      assert result["target_kind"] == "thread"
      assert result["target_ref"] == "safety-target"
      assert result["board_id"] == board()

      duplicate = report(ctx.token, payload(reason))
      assert duplicate.status == 200
      assert decode(duplicate)["event"]["id"] == result["id"]
      assert decode(duplicate)["event"]["reviewer"] == "platform"
    end

    assert Repo.aggregate(ForumHostReport, :count) == 0
    assert Repo.aggregate(SafetyEvent, :count) == 2

    board_list = get_as(ctx.author_token, "/api/v1/forum-host/web/moderation/reports")
    assert board_list.status == 200
    assert decode(board_list)["reports"] == []

    cases = decode(get_as(admin, "/api/v3/safety/cases"))["cases"]
    assert length(cases) == 2
    assert Enum.all?(cases, &(&1["reviewer"] == "platform"))

    legacy = request("/api/v1/forum-host/web/reports", board_body("spam"), ctx.token)
    assert legacy.status == 201

    assert [%{"reason_code" => "spam", "reviewer" => "board"}] =
             decode(get_as(ctx.author_token, "/api/v1/forum-host/web/moderation/reports"))[
               "reports"
             ]

    rejected =
      web_request(
        "/api/v1/forum-host/web/reports",
        board_body("suspected_misinformation"),
        ctx.token,
        "https://evil.example"
      )

    assert rejected.status == 403
    assert decode(rejected) == %{"error" => "invalid_origin"}

    wrong =
      request(
        "/api/v1/forum-host/web/reports",
        Map.put(board_body("suspected_misinformation"), "target_ref", "missing"),
        ctx.token
      )

    assert wrong.status == 422
    assert decode(wrong) == %{"error" => "unknown_target"}
    assert Repo.aggregate(ForumHostModerationAction, :count) == 0
  end

  test "routing can be changed by configuration without relabeling stored reports", ctx do
    first = report(ctx.token, payload("suspected_misinformation"))
    assert decode(first)["event"]["reviewer"] == "platform"

    previous = Application.fetch_env(:ansible_relay, :report_routing)

    Application.put_env(:ansible_relay, :report_routing, %{
      "suspected_misinformation" => "board",
      "suspected_automated_or_ai_account" => "board"
    })

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:ansible_relay, :report_routing, value)
        :error -> Application.delete_env(:ansible_relay, :report_routing)
      end
    end)

    routed = report(ctx.token, payload("suspected_automated_or_ai_account"))
    assert routed.status == 201
    event = decode(routed)["event"]
    assert event["reviewer"] == "board"
    assert event["target_ref"] == "thread:safety-target"
    assert Repo.aggregate(ForumHostReport, :count) == 1

    ReportRateLimiter.reset()

    board_result =
      request("/api/v1/forum-host/web/reports", board_body("suspected_misinformation"), ctx.token)

    assert decode(board_result)["report"]["reviewer"] == "board"

    admin = operator()
    assert [%{"reviewer" => "platform"}] = decode(get_as(admin, "/api/v3/safety/cases"))["cases"]

    # Block events remain private platform records.
    block =
      report(ctx.token, %{
        "event_type" => "block_user",
        "reason_code" => "suspected_misinformation"
      })

    assert block.status == 201
    assert decode(block)["event"]["reviewer"] == "platform"
  end

  test "web cookie session submits platform reports from an allowed origin", ctx do
    admin = operator()
    path = "/api/v3/safety/reports"

    for reason <- @new_reasons do
      created = web_request(path, web_body(reason), ctx.token, "http://localhost:5173")
      assert created.status == 201
      event = decode(created)["event"]
      assert event["reviewer"] == "platform"
      assert event["reporter_did"] == ctx.reader.did
      assert event["subject_did"] == ctx.author.did
      assert get_resp_header(created, "cache-control") == ["private, no-store"]

      duplicate = web_request(path, web_body(reason), ctx.token, "http://127.0.0.1:5173")
      assert duplicate.status == 200
      assert decode(duplicate)["event"] == event
    end

    assert length(decode(get_as(admin, "/api/v3/safety/cases"))["cases"]) == 2
    assert Repo.aggregate(ForumHostReport, :count) == 0
    assert Repo.aggregate(ForumHostModerationAction, :count) == 0
  end

  test "cookie reports reject cross-origin, missing-origin and invalid authentication", ctx do
    path = "/api/v3/safety/reports"
    body = web_body("suspected_misinformation")

    for origin <- [nil, "null", "https://evil.example", "http://localhost:5173.evil.example"] do
      response = web_request(path, body, ctx.token, origin)
      assert response.status == 403
      assert decode(response) == %{"error" => "invalid_origin"}
    end

    assert_raise Plug.Parsers.UnsupportedMediaTypeError, fn ->
      web_request(path, body, ctx.token, "http://localhost:5173", [
        {"content-type", "text/plain"}
      ])
    end

    invalid = web_request(path, body, "invalid", "http://localhost:5173")
    assert invalid.status == 401

    bad_auth =
      web_request(path, body, ctx.token, "http://localhost:5173", [
        {"authorization", "Basic invalid"}
      ])

    assert bad_auth.status == 401
    assert decode(bad_auth) == %{"error" => "native_session_required"}

    forged =
      web_request(
        path,
        Map.put(body, "reporter_did", ctx.author.did),
        ctx.token,
        "http://localhost:5173"
      )

    assert forged.status == 422
    assert Repo.aggregate(SafetyEvent, :count) == 0

    # Existing Bearer clients do not need an Origin header.
    assert request(path, body, ctx.token).status == 201
  end

  test "profile reports reject misinformation through every platform entry", ctx do
    assert {:ok, _} =
             AnsibleRelay.HostedContentStore.write(nil, ctx.author, %{
               "entity_type" => "profile",
               "entity_id" => ctx.author.did,
               "payload" => %{"displayName" => "Author"}
             })

    body = %{
      "event_type" => "report_content",
      "entity_type" => "profile",
      "entity_id" => ctx.author.did,
      "reason_code" => "suspected_misinformation"
    }

    for response <- [
          request("/api/v3/safety/reports", body, ctx.token),
          web_request("/api/v3/safety/reports", body, ctx.token, "http://localhost:5173"),
          request(
            "/api/v3/safety/reports",
            %{body | "event_type" => "block_user"},
            ctx.token
          )
        ] do
      assert response.status == 422
      assert decode(response) == %{"error" => "invalid_reason_code"}
    end

    attrs = %{
      event_type: "report_content",
      reporter_did: ctx.reader.did,
      subject_did: ctx.author.did,
      target_kind: "profile",
      target_ref: "profile:" <> ctx.author.did,
      reason_code: "suspected_misinformation"
    }

    assert {:error, :invalid_reason_code} = AnsibleRelay.SafetyReports.create(attrs)

    assert {:error, :invalid_reason_code} =
             AnsibleRelay.SafetyReports.create(%{attrs | target_kind: "user"})

    assert Repo.aggregate(SafetyEvent, :count) == 0

    allowed =
      request("/api/v3/safety/reports", %{body | "reason_code" => "impersonation"}, ctx.token)

    assert allowed.status == 201
  end
end
