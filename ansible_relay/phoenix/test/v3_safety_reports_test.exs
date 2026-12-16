defmodule AnsibleRelay.V3SafetyReportsTest do
  use ExUnit.Case, async: false
  use Plug.Test
  import ExUnit.CaptureLog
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

  defp report(token, extra \\ %{}) do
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

  test "Lv0 may block/report; server resolves identities and signals operator without private note",
       ctx do
    assert ctx.reader.trust_tier == 0

    log =
      capture_log([level: :warning], fn ->
        result = report(ctx.token)
        assert result.status == 201
        event = Jason.decode!(result.resp_body)["event"]
        assert event["reporter_did"] == ctx.reader.did
        assert event["subject_did"] == ctx.author.did
        assert event["target_ref"] == "thread:safety-target"
        refute Map.has_key?(event, "note")
      end)

    assert log =~ "ELIX_SAFETY_REPORT_RECEIVED event_id="
    refute log =~ "private report note"
    refute log =~ ctx.reader.did
    assert Repo.one!(SafetyEvent).note == "private report note"
  end

  test "retries return the same receipt and do not duplicate operator notification", ctx do
    first = report(ctx.token)
    assert first.status == 201

    log =
      capture_log(fn ->
        duplicate = report(ctx.token)
        assert duplicate.status == 200

        assert Jason.decode!(first.resp_body)["event"]["id"] ==
                 Jason.decode!(duplicate.resp_body)["event"]["id"]
      end)

    refute log =~ "ELIX_SAFETY_REPORT_RECEIVED"
    assert Repo.aggregate(SafetyEvent, :count) == 1
  end

  test "rejects unauthenticated, forged, self, unbounded and malformed reports", ctx do
    assert report(nil).status == 401
    assert report("invalid").status == 401
    assert report(ctx.token, %{"reporter_did" => ctx.author.did}).status == 422
    assert report(ctx.token, %{"subject_did" => ctx.reader.did}).status == 422
    assert report(ctx.author_token).status == 422
    assert report(ctx.token, %{"reason_code" => "invalid"}).status == 422
    assert report(ctx.token, %{"reason_code" => "other", "note" => " "}).status == 422
    assert report(ctx.token, %{"note" => String.duplicate("x", 2001)}).status == 422
    assert report(ctx.token, %{"entity_id" => %{}}).status == 422
    assert report(ctx.token, %{"event_type" => "delete_user"}).status == 422
    assert Repo.aggregate(SafetyEvent, :count) == 0
  end

  test "private, removed and unknown targets cannot be reported through public intake", ctx do
    assert report(ctx.token, %{"entity_id" => "missing"}).status == 404

    from(c in HostedContent, where: c.entity_id == "safety-target")
    |> Repo.update_all(set: [visibility: "private"])

    assert report(ctx.token).status == 404

    from(c in HostedContent, where: c.entity_id == "safety-target")
    |> Repo.update_all(set: [visibility: "public", deleted: true])

    assert report(ctx.token).status == 404
  end

  test "rate-limited new intake is retained by clients for retry; duplicate receipts stay available",
       ctx do
    assert report(ctx.token).status == 201

    Enum.each(1..10, fn _ ->
      AnsibleRelay.ForumHost.ReportRateLimiter.check_reporter(ctx.reader.did)
    end)

    assert report(ctx.token).status == 200
    assert report(ctx.token, %{"event_type" => "report_content"}).status == 429
    assert Repo.aggregate(SafetyEvent, :count) == 1
  end
end
