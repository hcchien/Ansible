defmodule AnsibleRelay.B1cReportDetailsTest do
  use ExUnit.Case, async: false
  use Plug.Test
  import Ecto.Query
  import ExUnit.CaptureLog

  alias AnsibleRelay.{Repo, HostedCustody, ReportDetails}
  alias AnsibleRelay.Db.{SafetyEvent, ForumHostReport, ForumHostModerationAction}
  alias AnsibleRelay.ForumHost.{Store, Moderation, ReportRateLimiter}
  alias AnsibleRelay.Push.{TestSender, TokenRegistry, WakeScheduler}
  alias AnsibleRelay.Web.Router
  @opts Router.init([])

  @misinfo "suspected_misinformation"
  @automated "suspected_automated_or_ai_account"

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    ReportRateLimiter.reset()
    {author, author_token} = account()
    {reader, token} = account()

    {:ok, board} =
      Store.create_board(%{
        intent_id: Ecto.UUID.generate(),
        author_did: author.did,
        title: "B1c test",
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

    %{
      author: author,
      author_token: author_token,
      reader: reader,
      token: token,
      board: board.hosted_board_id
    }
  end

  defp account do
    id = System.unique_integer([:positive])

    {:ok, account} =
      HostedCustody.register(%{
        handle: "b1c_#{id}",
        auth_method: "email",
        auth_subject: "b1c-#{id}@example.test"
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

  defp get_as(token, path) do
    conn(:get, path) |> put_req_header("authorization", "Bearer " <> token) |> Router.call(@opts)
  end

  defp decode(conn), do: Jason.decode!(conn.resp_body)

  defp report(token, reason, extra \\ %{}) do
    request(
      "/api/v3/safety/reports",
      Map.merge(
        %{
          "event_type" => "report_content",
          "entity_type" => "thread",
          "entity_id" => "safety-target",
          "reason_code" => reason
        },
        extra
      ),
      token
    )
  end

  defp make_admin(did) do
    old = System.get_env("ELIX_SAFETY_ADMIN_DIDS")
    System.put_env("ELIX_SAFETY_ADMIN_DIDS", did)

    on_exit(fn ->
      if old,
        do: System.put_env("ELIX_SAFETY_ADMIN_DIDS", old),
        else: System.delete_env("ELIX_SAFETY_ADMIN_DIDS")
    end)
  end

  defp admin do
    {admin, token} = account()
    make_admin(admin.did)
    old_owner = Application.get_env(:ansible_relay, :forum_host_owner_did)
    Application.put_env(:ansible_relay, :forum_host_owner_did, admin.did)
    on_exit(fn -> Application.put_env(:ansible_relay, :forum_host_owner_did, old_owner) end)
    {admin, token}
  end

  defp cases(admin_token, query \\ "") do
    decode(get_as(admin_token, "/api/v3/safety/cases" <> query))
  end

  describe "structured private details" do
    test "signal codes match the U3 chips per category" do
      assert ReportDetails.signals_for(@misinfo) == ~w(inaccurate outdated misleading unsourced)

      assert ReportDetails.signals_for(@automated) ==
               ~w(high_frequency repeated_content irrelevant_replies similar_across_accounts external_link_flood appears_automated)

      assert ReportDetails.signals_for("spam") == []
    end

    test "stores source_url and signals and shows them only to platform admins", ctx do
      {_admin, admin_token} = admin()

      created =
        report(ctx.token, @misinfo, %{
          "source_url" => "  https://example.org/fact-check?x=1  ",
          "signals" => ["unsourced", "inaccurate", "inaccurate"]
        })

      assert created.status == 201
      receipt = decode(created)["event"]
      refute Map.has_key?(receipt, "source_url")
      refute Map.has_key?(receipt, "signals")
      refute Map.has_key?(receipt, "due_at")
      refute created.resp_body =~ "example.org"

      stored = Repo.get!(SafetyEvent, receipt["id"])
      assert stored.source_url == "https://example.org/fact-check?x=1"
      assert stored.signals == ["inaccurate", "unsourced"]

      assert [row] = cases(admin_token)["cases"]
      assert row["source_url"] == "https://example.org/fact-check?x=1"
      assert row["signals"] == ["inaccurate", "unsourced"]

      # Duplicate receipts do not expose or overwrite the stored details.
      dup = report(ctx.token, @misinfo, %{"source_url" => "https://other.example/"})
      assert dup.status == 200
      refute dup.resp_body =~ "example"

      assert Repo.get!(SafetyEvent, receipt["id"]).source_url ==
               "https://example.org/fact-check?x=1"

      # Reporter and author cannot read the admin view.
      assert get_as(ctx.token, "/api/v3/safety/cases").status == 403
      assert get_as(ctx.author_token, "/api/v3/safety/cases").status == 403

      # Public surfaces never carry the details.
      for path <- [
            "/api/v1/forum-host/boards/#{ctx.board}/moderation-state",
            "/api/v3/content/thread/safety-target"
          ] do
        body = conn(:get, path) |> Router.call(@opts) |> Map.get(:resp_body)
        refute body =~ "example.org"
        refute body =~ "unsourced"
      end
    end

    test "automated-account signals are accepted on content and profile reports", ctx do
      {_admin, admin_token} = admin()

      assert {:ok, _} =
               AnsibleRelay.HostedContentStore.write(nil, ctx.author, %{
                 "entity_type" => "profile",
                 "entity_id" => ctx.author.did,
                 "payload" => %{"displayName" => "Author"}
               })

      assert report(ctx.token, @automated, %{"signals" => ["appears_automated", "high_frequency"]}).status ==
               201

      profile =
        request(
          "/api/v3/safety/reports",
          %{
            "event_type" => "report_content",
            "entity_type" => "profile",
            "entity_id" => ctx.author.did,
            "reason_code" => @automated,
            "signals" => ["repeated_content"]
          },
          ctx.token
        )

      assert profile.status == 201
      rows = cases(admin_token)["cases"]

      assert Enum.map(rows, & &1["signals"]) |> Enum.sort() == [
               ["high_frequency", "appears_automated"],
               ["repeated_content"]
             ]

      assert Enum.all?(rows, &is_nil(&1["source_url"]))
    end

    test "invalid source_url or signals return 422 in the existing error shape", ctx do
      long = "https://example.org/" <> String.duplicate("a", 2048)

      bad_urls = [
        "javascript:alert(1)",
        "ftp://example.org/file",
        "example.org/no-scheme",
        "https://",
        "https:///path",
        "https://exa mple.org/",
        "file:///etc/passwd",
        long,
        42,
        ["https://example.org"]
      ]

      for url <- bad_urls do
        response = report(ctx.token, @misinfo, %{"source_url" => url})
        assert response.status == 422, "expected 422 for #{inspect(url)}"
        assert decode(response) == %{"error" => "invalid_source_url"}
      end

      # source_url only applies to suspected misinformation.
      response = report(ctx.token, @automated, %{"source_url" => "https://example.org"})
      assert response.status == 422
      assert decode(response) == %{"error" => "invalid_source_url"}

      bad_signals = [
        {["high_frequency"], @misinfo},
        {["inaccurate"], @automated},
        {["unknown_chip"], @misinfo},
        {["inaccurate"], "spam"},
        {"inaccurate", @misinfo},
        {[1], @misinfo},
        {[%{}], @misinfo},
        {~w(inaccurate outdated misleading unsourced inaccurate outdated), @misinfo},
        {List.duplicate("high_frequency", 7), @automated}
      ]

      for {signals, reason} <- bad_signals do
        response = report(ctx.token, reason, %{"signals" => signals})
        assert response.status == 422, "expected 422 for #{inspect(signals)} / #{reason}"
        assert decode(response) == %{"error" => "invalid_signals"}
      end

      assert Repo.aggregate(SafetyEvent, :count) == 0
    end

    test "older clients that omit the new fields keep working", ctx do
      {_admin, admin_token} = admin()

      for reason <- ~w(spam harassment other) ++ [@misinfo, @automated] do
        ReportRateLimiter.reset()
        extra = if reason == "other", do: %{"note" => "please review"}, else: %{}

        created =
          report(ctx.token, reason, Map.merge(extra, %{"signals" => nil, "source_url" => nil}))

        assert created.status == 201
        assert report(ctx.token, reason, Map.put(extra, "signals", [])).status == 200
      end

      rows = cases(admin_token)["cases"]
      assert length(rows) == 5
      assert Enum.all?(rows, &(&1["signals"] == [] and is_nil(&1["source_url"])))
    end

    test "board entry forwards details to the platform case; legacy board reports keep theirs private",
         ctx do
      {_admin, admin_token} = admin()

      body = %{
        "target_kind" => "thread",
        "target_ref" => "safety-target",
        "board_id" => ctx.board,
        "reason_code" => @misinfo,
        "source_url" => "http://example.org/source",
        "signals" => ["misleading"]
      }

      created =
        conn(:post, "/api/v1/forum-host/web/reports", Jason.encode!(body))
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer " <> ctx.token)
        |> Router.call(@opts)

      assert created.status == 201
      refute created.resp_body =~ "example.org"
      assert decode(created)["report"]["reviewer"] == "platform"
      assert [row] = cases(admin_token)["cases"]
      assert row["source_url"] == "http://example.org/source"
      assert row["signals"] == ["misleading"]

      invalid =
        conn(
          :post,
          "/api/v1/forum-host/web/reports",
          Jason.encode!(%{body | "signals" => ["high_frequency"]})
        )
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer " <> ctx.token)
        |> Router.call(@opts)

      assert invalid.status == 422
      assert decode(invalid) == %{"error" => "invalid_signals"}

      legacy =
        conn(
          :post,
          "/api/v1/forum-host/web/reports",
          Jason.encode!(%{body | "reason_code" => "spam", "source_url" => nil})
        )
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer " <> ctx.token)
        |> Router.call(@opts)

      # signals of another category are rejected even on legacy reasons
      assert legacy.status == 422

      legacy =
        conn(
          :post,
          "/api/v1/forum-host/web/reports",
          Jason.encode!(%{body | "reason_code" => "spam", "source_url" => nil, "signals" => nil})
        )
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer " <> ctx.token)
        |> Router.call(@opts)

      assert legacy.status == 201
      assert Repo.aggregate(ForumHostReport, :count) == 1
    end
  end

  describe "public moderation reasons" do
    test "the two suspicion codes cannot be public reasons and notices never say misinformation",
         ctx do
      {_admin, admin_token} = admin()
      id = decode(report(ctx.token, @misinfo))["event"]["id"]

      for code <- [@misinfo, @automated] do
        decision = %{
          "id" => id,
          "decision" => "remove",
          "reason" => "internal",
          "public_reason" => code
        }

        response = request("/api/v3/safety/decisions", decision, admin_token)
        assert response.status == 422
        refute response.resp_body =~ "misinformation"

        board_action =
          request(
            "/api/v1/forum-host/web/moderation/actions",
            %{
              "action" => "remove_post_from_board",
              "target_ref" => "safety-target",
              "board_id" => ctx.board,
              "reason_code" => code
            },
            ctx.author_token
          )

        assert board_action.status == 422
        assert Repo.aggregate(ForumHostModerationAction, :count) == 0
      end

      ok = %{
        "id" => id,
        "decision" => "remove",
        "reason" => "internal",
        "public_reason" => "spam"
      }

      assert request("/api/v3/safety/decisions", ok, admin_token).status == 200

      state =
        conn(:get, "/api/v1/forum-host/boards/#{ctx.board}/moderation-state")
        |> Router.call(@opts)

      assert state.status == 200
      assert state.resp_body =~ "spam"
      refute state.resp_body =~ "misinformation"
      refute state.resp_body =~ "automated"
    end
  end

  describe "due_at and overdue" do
    test "cases are due 7 days after creation by default and configurable", ctx do
      {_admin, admin_token} = admin()
      id = decode(report(ctx.token, @misinfo))["event"]["id"]
      stored = Repo.get!(SafetyEvent, id)
      assert DateTime.diff(stored.due_at, stored.inserted_at, :second) in 604_799..604_801

      assert [row] = cases(admin_token)["cases"]
      assert row["overdue"] == false
      {:ok, due, _} = DateTime.from_iso8601(row["due_at"])
      assert DateTime.compare(due, stored.due_at) == :eq

      old = Application.get_env(:ansible_relay, :report_case_due_days)
      Application.put_env(:ansible_relay, :report_case_due_days, 3)

      on_exit(fn ->
        if old,
          do: Application.put_env(:ansible_relay, :report_case_due_days, old),
          else: Application.delete_env(:ansible_relay, :report_case_due_days)
      end)

      id2 = decode(report(ctx.token, @automated))["event"]["id"]
      stored2 = Repo.get!(SafetyEvent, id2)
      assert DateTime.diff(stored2.due_at, stored2.inserted_at, :second) in 259_199..259_201
    end

    test "admin list flags overdue cases, filters them and reports the overdue count", ctx do
      {_admin, admin_token} = admin()
      old_id = decode(report(ctx.token, @misinfo))["event"]["id"]
      fresh_id = decode(report(ctx.token, @automated))["event"]["id"]
      past = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:microsecond)
      Repo.update_all(from(e in SafetyEvent, where: e.id == ^old_id), set: [due_at: past])

      data = cases(admin_token)
      assert data["overdue"] == 1
      flags = Map.new(data["cases"], &{&1["id"], &1["overdue"]})
      assert flags == %{old_id => true, fresh_id => false}

      assert Enum.map(cases(admin_token, "?overdue=true")["cases"], & &1["id"]) == [old_id]
      assert Enum.map(cases(admin_token, "?overdue=false")["cases"], & &1["id"]) == [fresh_id]
      assert get_as(admin_token, "/api/v3/safety/cases?overdue=maybe").status == 422

      # Closed cases are not overdue.
      assert request(
               "/api/v3/safety/decisions",
               %{"id" => old_id, "decision" => "dismissed", "reason" => "done"},
               admin_token
             ).status == 200

      assert cases(admin_token)["overdue"] == 0

      assert [%{"id" => ^old_id, "overdue" => false}] =
               cases(admin_token, "?view=history")["cases"]
    end

    test "overdue cases raise the existing P12 operator signals, admins only", ctx do
      {admin_account, admin_token} = admin()
      id = decode(report(ctx.token, @misinfo))["event"]["id"]

      notices = decode(get_as(admin_token, "/api/v3/notifications"))
      assert notices["safety_open"] == 1
      assert notices["safety_overdue"] == 0

      past = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:microsecond)
      Repo.update_all(from(e in SafetyEvent, where: e.id == ^id), set: [due_at: past])
      :persistent_term.erase({AnsibleRelay.SafetyQueue, :overdue_logged_at})

      log =
        capture_log(fn ->
          send(self(), {:n, decode(get_as(admin_token, "/api/v3/notifications"))})
        end)

      assert_received {:n, notices}
      assert notices["safety_overdue"] == 1
      assert log =~ "ELIX_SAFETY_CASE_OVERDUE count=1"
      refute log =~ ctx.reader.did
      refute log =~ @misinfo

      # Rate limited to once per hour per node.
      log = capture_log(fn -> get_as(admin_token, "/api/v3/safety/cases") end)
      refute log =~ "ELIX_SAFETY_CASE_OVERDUE"

      for token <- [ctx.token, ctx.author_token] do
        other = decode(get_as(token, "/api/v3/notifications"))
        refute Map.has_key?(other, "safety_overdue")
        refute Map.has_key?(other, "safety_open")
      end

      assert admin_account.did
    end
  end

  describe "reporter outcome notifications" do
    test "closing a case sends the reporter no push and no in-app notification", ctx do
      {_admin, admin_token} = admin()
      WakeScheduler.reset()
      TestSender.reset()

      for category <- [~w(reply mention follow reaction)] do
        {:ok, _} =
          TokenRegistry.register(%{
            subject_did: ctx.reader.did,
            device_id: "reporter-phone",
            push_token: "reporter-token",
            platform: "apns",
            categories: category
          })
      end

      before = decode(get_as(ctx.token, "/api/v3/notifications"))

      ids =
        for reason <- [@misinfo, @automated, "spam"] do
          decode(report(ctx.token, reason))["event"]["id"]
        end

      [a, b, c] = ids

      assert request(
               "/api/v3/safety/decisions",
               %{"id" => a, "decision" => "dismissed", "reason" => "no issue"},
               admin_token
             ).status == 200

      assert request(
               "/api/v3/safety/decisions",
               %{"id" => b, "decision" => "actioned", "reason" => "handled"},
               admin_token
             ).status == 200

      assert request(
               "/api/v3/safety/decisions",
               %{
                 "id" => c,
                 "decision" => "remove",
                 "reason" => "handled",
                 "public_reason" => "spam"
               },
               admin_token
             ).status == 200

      # Board moderation of a board report by the board owner.
      ReportRateLimiter.reset()

      board_report =
        conn(
          :post,
          "/api/v1/forum-host/web/reports",
          Jason.encode!(%{
            "target_kind" => "thread",
            "target_ref" => "safety-target",
            "board_id" => ctx.board,
            "reason_code" => "harassment"
          })
        )
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer " <> ctx.token)
        |> Router.call(@opts)

      assert board_report.status == 201
      report_id = decode(board_report)["report"]["id"]

      assert request(
               "/api/v1/forum-host/web/moderation/actions",
               %{
                 "action" => "dismiss_report",
                 "target_ref" => "safety-target",
                 "board_id" => ctx.board,
                 "reason_code" => "spam",
                 "report_id" => report_id
               },
               ctx.author_token
             ).status == 201

      Process.sleep(400)
      assert TestSender.calls() == []

      later = decode(get_as(ctx.token, "/api/v3/notifications"))

      assert Map.get(later, "items", Map.get(later, "notifications")) ==
               Map.get(before, "items", Map.get(before, "notifications"))

      refute Jason.encode!(later) =~ "dismiss"
      refute Jason.encode!(later) =~ "report"
    end
  end

  describe "board moderators and the platform queue" do
    test "a board moderator who is not a platform admin cannot see or decide platform cases",
         ctx do
      {_admin, admin_token} = admin()
      id = decode(report(ctx.token, @misinfo, %{"signals" => ["outdated"]}))["event"]["id"]
      assert decode(report(ctx.token, "spam"))["event"]["id"]

      assert Moderation.moderator?(
               ctx.author.did,
               AnsibleRelay.ForumHost.PostingGate.get_board(ctx.board)
             )

      for path <- [
            "/api/v3/safety/cases",
            "/api/v3/safety/cases?view=history",
            "/api/v3/safety/cases?overdue=true"
          ] do
        response = get_as(ctx.author_token, path)
        assert response.status == 403
        assert decode(response) == %{"error" => "safety_admin_required"}
        refute response.resp_body =~ "outdated"
      end

      for decision <- ~w(dismissed actioned) do
        response =
          request(
            "/api/v3/safety/decisions",
            %{"id" => id, "decision" => decision, "reason" => "x"},
            ctx.author_token
          )

        assert response.status == 403
        assert decode(response) == %{"error" => "safety_admin_required"}
      end

      assert Repo.get!(SafetyEvent, id).status == "open"
      notices = decode(get_as(ctx.author_token, "/api/v3/notifications"))
      refute Map.has_key?(notices, "safety_open")
      refute Map.has_key?(notices, "safety_overdue")

      # The board moderator sees only their own board's reports.
      board_reports =
        conn(
          :post,
          "/api/v1/forum-host/web/reports",
          Jason.encode!(%{
            "target_kind" => "thread",
            "target_ref" => "safety-target",
            "board_id" => ctx.board,
            "reason_code" => "harassment"
          })
        )
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer " <> ctx.token)
        |> Router.call(@opts)

      assert board_reports.status == 201

      list =
        decode(get_as(ctx.author_token, "/api/v1/forum-host/web/moderation/reports"))["reports"]

      assert Enum.map(list, & &1["reason_code"]) == ["harassment"]

      assert Enum.all?(
               list,
               &(&1["reviewer"] == "board" and Map.has_key?(&1, "due_at") and
                   &1["overdue"] == false)
             )

      # Another board owner sees nothing from this board.
      {other, other_token} = account()

      {:ok, _} =
        Store.create_board(%{
          intent_id: Ecto.UUID.generate(),
          author_did: other.did,
          title: "Other board",
          description: "",
          tags: [],
          posting_policy: %{"min_post_tier" => 0, "required_attributes" => []}
        })

      other_list = get_as(other_token, "/api/v1/forum-host/web/moderation/reports")
      assert other_list.status == 200
      assert decode(other_list)["reports"] == []

      # A non-moderator cannot list board reports.
      assert get_as(ctx.token, "/api/v1/forum-host/web/moderation/reports").status == 403

      assert length(cases(admin_token)["cases"]) == 2
    end
  end
end
