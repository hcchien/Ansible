Code.require_file(
  "../priv/repo/migrations/20261209000008_remove_launch_demo_content.exs",
  __DIR__
)

defmodule AnsibleRelay.DemoCleanupTest do
  use ExUnit.Case, async: false
  import Ecto.Query
  alias AnsibleRelay.{HostedCustody, HostedContentStore, Repo, V3Seeder}
  alias AnsibleRelay.Db.{HostedAccount, HostedContent, ForumHostBoard, ForumHostReport, Op}
  alias AnsibleRelay.ForumHost.Store
  alias AnsibleRelay.Repo.Migrations.RemoveLaunchDemoContent

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    # Replay the 12/09 migration against the board reference it originally
    # inspected. This transaction-local fixture never holds draft content.
    Repo.query!("CREATE TEMP TABLE staged_drafts (board_id text) ON COMMIT DROP")
    enabled = Application.get_env(:ansible_relay, :demo_seed_enabled)
    Application.put_env(:ansible_relay, :demo_seed_enabled, true)
    on_exit(fn -> Application.put_env(:ansible_relay, :demo_seed_enabled, enabled) end)
    {:ok, demo} = V3Seeder.seed!()

    {:ok, author} =
      HostedCustody.register(%{
        handle: "real_board_owner",
        auth_method: "email",
        auth_subject: "owner@cleanup.test"
      })

    %{demo: demo, author: author}
  end

  test "removes only marked fixtures and does not recreate defaults", %{author: author} do
    # A manual board with a demo-like title must never be selected by title alone.
    {:ok, board} =
      Store.create_board(%{
        intent_id: "manual-cleanup-board",
        author_did: author.did,
        title: "科技工程",
        posting_policy: %{"min_post_tier" => "basic"}
      })

    {:ok, post} =
      HostedContentStore.write(nil, author, %{
        "entity_type" => "thread",
        "entity_id" => "real-thread",
        "payload" => %{
          "boardId" => board.hosted_board_id,
          "title" => "Real content",
          "content" => "Keep me"
        }
      })

    legacy = legacy_op!(%{"boardId" => board.hosted_board_id, "content" => "Legacy content"})

    report =
      Repo.insert!(%ForumHostReport{
        target_kind: "post",
        target_ref: "historical-removed-post",
        board_id: "general",
        reporter_did: author.did,
        reason_code: "other",
        note: "Preserve the historical report",
        status: "open"
      })

    account_count = Repo.aggregate(HostedAccount, :count)

    Ecto.Adapters.SQL.query!(Repo, """
    INSERT INTO read_feed_items (op_id,log_id,author_did,entity_type,entity_id,board_id,payload,created_at,inserted_at,updated_at)
    SELECT publication_id,sequence,author_did,entity_type,entity_id,board_id,payload,created_at,inserted_at,updated_at
    FROM hosted_contents WHERE entity_id LIKE 'thr_v3_seed_%'
    """)

    Application.put_env(:ansible_relay, :demo_seed_enabled, false)
    cleanup!()
    cleanup!()
    assert Repo.aggregate(HostedAccount, :count) == account_count
    assert HostedContentStore.get("thread", post.entity_id).payload["content"] == "Keep me"
    assert Repo.get(ForumHostBoard, board.hosted_board_id)
    assert Repo.get!(Op, legacy.id).payload == legacy.payload
    assert Repo.get!(ForumHostReport, report.id) == report
    refute Repo.exists?(from(c in HostedContent, where: like(c.entity_id, "thr_v3_seed_%")))

    assert Ecto.Adapters.SQL.query!(
             Repo,
             "SELECT count(*) FROM read_feed_items WHERE entity_id LIKE 'thr_v3_seed_%'"
           ).rows == [[0]]

    assert Enum.map(Store.list_public_boards(), & &1.hosted_board_id) == [board.hosted_board_id]
    assert_raise RuntimeError, ~r/Demo seeding is disabled/, fn -> V3Seeder.seed!() end
  end

  test "rolls back if a demo board has real activity", %{demo: demo, author: author} do
    board_id = hd(demo.boards).board_id

    {:ok, _} =
      HostedContentStore.write(nil, author, %{
        "entity_type" => "thread",
        "entity_id" => "real-on-demo",
        "payload" => %{
          "boardId" => board_id,
          "title" => "Keep real activity",
          "content" => "Do not delete"
        }
      })

    assert_raise Postgrex.Error, ~r/demo_cleanup_contains_non_demo_activity/, fn -> cleanup!() end
    assert Repo.get(ForumHostBoard, board_id)

    assert Repo.aggregate(
             from(c in HostedContent, where: like(c.entity_id, "thr_v3_seed_%")),
             :count
           ) == 6
  end

  test "protects legacy base64 replies to demo threads", %{demo: demo} do
    legacy_op!(%{"threadId" => "thr_v3_seed_open-square", "content" => "Real legacy reply"})
    assert_raise Postgrex.Error, ~r/demo_cleanup_contains_non_demo_activity/, fn -> cleanup!() end
    assert Repo.get(ForumHostBoard, hd(demo.boards).board_id)
  end

  defp legacy_op!(payload) do
    Repo.insert!(%Op{
      op_id: "legacy-cleanup-check",
      author_did: "did:plc:legacy-cleanup-author",
      entity_type: "comment",
      entity_id: "legacy-cleanup-comment",
      op_type: "create",
      payload: payload |> Jason.encode!() |> Base.encode64(),
      signature: "legacy-fixture-signature",
      received_at: DateTime.utc_now()
    })
  end

  defp cleanup! do
    Repo.transaction(fn ->
      Enum.each(RemoveLaunchDemoContent.cleanup_statements(), &Ecto.Adapters.SQL.query!(Repo, &1))
    end)
  end
end
