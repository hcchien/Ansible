defmodule AnsibleRelay.SeedCopyFixTest do
  use ExUnit.Case, async: false

  alias AnsibleRelay.{HostedContentStore, Repo, SeedCopyFix, V3Seeder}
  alias AnsibleRelay.Db.{ForumHostAcceptedIntent, ForumHostBoard}

  @board_sql Path.expand(
               "../../../scripts/migrations/b6_verify_seed_copy_readonly.sql",
               __DIR__
             )
  @thread_sql Path.expand(
                "../../../scripts/migrations/b6_verify_seed_threads_readonly.sql",
                __DIR__
              )

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    enabled = Application.get_env(:ansible_relay, :demo_seed_enabled)
    Application.put_env(:ansible_relay, :demo_seed_enabled, true)
    on_exit(fn -> Application.put_env(:ansible_relay, :demo_seed_enabled, enabled) end)

    {:ok, seeded} = V3Seeder.seed!()
    boards = Map.new(Repo.all(ForumHostBoard), &{&1.title, &1})
    %{seeded: seeded, boards: boards}
  end

  test "new seed content is neutral and preserves posting policies", %{boards: boards} do
    forbidden =
      ~r/沒有機器人|網軍|水軍|帶風向|門號|簡訊|SMS|洗版|真人|一證一號|強驗證|匿名認證|護照|永遠屬於你/iu

    assert length(V3Seeder.launch_boards()) == 6

    for spec <- V3Seeder.launch_boards() do
      board = Map.fetch!(boards, spec.title)
      thread = HostedContentStore.get("thread", "thr_v3_seed_" <> spec.slug_key)

      assert board.description == spec.description
      assert board.posting_policy["min_post_tier"] == spec.min_post_tier
      assert thread.payload["title"] == spec.welcome_title
      assert thread.payload["content"] == spec.welcome_body

      for text <- [
            board.title,
            board.description,
            spec.welcome_title,
            spec.welcome_body | board.tags
          ] do
        refute text =~ forbidden
      end
    end

    finance = HostedContentStore.get("thread", "thr_v3_seed_finance-investing")
    assert finance.payload["title"] =~ "禁止報明牌"
  end

  test "updates only exact old descriptions and is idempotent", %{boards: boards} do
    [tw, tech, finance, digital] = SeedCopyFix.changes()

    tw_board = set_description!(boards["台灣時事"], elem(tw, 1))
    tech_board = set_description!(boards["科技工程"], elem(tech, 1))
    edited = elem(finance, 1) <> " "
    finance_board = set_description!(boards["投資理財"], edited)
    digital_board = set_description!(boards["數位生活"], "版主自行撰寫的介紹")
    open_board = set_description!(boards["開放新手廣場"], nil)
    copycat = insert_board!("b6-copycat", elem(tw, 1))
    private_board = insert_board!("b6-private", elem(tech, 1), "host_visible")

    before_threads = HostedContentStore.get("thread", "thr_v3_seed_tw-current-affairs")

    assert [["total", 2, nil] | rest] = run_sql(@board_sql)
    rows = Enum.sort(rest)

    expected =
      [
        ["board", 1, tw_board.slug],
        ["board", 1, tech_board.slug]
      ]

    assert rows == Enum.sort(expected)

    {:ok, fixed} = SeedCopyFix.apply(Repo)
    assert fixed.updated == 2

    assert_changed_only_description(tw_board, elem(tw, 2))
    assert_changed_only_description(tech_board, elem(tech, 2))

    for board <- [finance_board, digital_board, open_board, copycat, private_board] do
      assert Repo.get!(ForumHostBoard, board.hosted_board_id) == board
    end

    assert HostedContentStore.get("thread", "thr_v3_seed_tw-current-affairs") == before_threads
    assert run_sql(@board_sql) == [["total", 0, nil]]
    assert {:ok, %{updated: 0}} = SeedCopyFix.apply(Repo)

    set_description!(Repo.get!(ForumHostBoard, tech_board.hosted_board_id), "修正後再編輯的介紹")
    assert {:ok, 1} = SeedCopyFix.rollback(Repo, fixed.rollback_token)

    assert description(tw_board) == elem(tw, 1)
    assert description(copycat) == elem(tw, 1)
    assert description(private_board) == elem(tech, 1)
    assert description(tech_board) == "修正後再編輯的介紹"
    assert description(finance_board) == edited
    assert description(digital_board) == "版主自行撰寫的介紹"
    assert description(boards["開放新手廣場"]) == nil
    assert {:ok, 0} = SeedCopyFix.rollback(Repo, fixed.rollback_token)
  end

  test "rollback cannot target an unrelated board even if the description matches" do
    [{key, _, new} | _] = SeedCopyFix.changes()
    board = insert_board!("unrelated", new)
    token = [[key, board.hosted_board_id]] |> Jason.encode!() |> Base.url_encode64(padding: false)
    assert {:ok, 0} = SeedCopyFix.rollback(Repo, token)
    assert description(board) == new
  end

  test "skip private seeds, mismatched seed keys and missing creation evidence", %{boards: boards} do
    [{key, old, _} | _] = SeedCopyFix.changes()
    board = set_description!(boards["台灣時事"], old)
    set_description!(boards["科技工程"], old)
    Repo.update_all(from_board(board.hosted_board_id), set: [content_visibility: "host_visible"])
    assert run_sql(@board_sql) == [["total", 0, nil]]
    assert {:ok, %{updated: 0}} = SeedCopyFix.apply(Repo)
    Repo.update_all(from_board(board.hosted_board_id), set: [content_visibility: "public"])
    Repo.delete!(Repo.get!(ForumHostAcceptedIntent, "v3_seed_board_" <> key))
    assert run_sql(@board_sql) == [["total", 0, nil]]
    assert {:ok, %{updated: 0}} = SeedCopyFix.apply(Repo)
    assert description(board) == old
    assert description(boards["科技工程"]) == old
  end

  test "a conflicting seed intent must not fall back to a same-title board", %{boards: boards} do
    intent = Repo.get!(ForumHostAcceptedIntent, "v3_seed_board_tw-current-affairs")

    intent
    |> Ecto.Changeset.change(author_did: "did:example:other", payload_hash: "different")
    |> Repo.update!()

    [{_, old, _} | _] = SeedCopyFix.changes()
    set_description!(boards["台灣時事"], old)
    assert run_sql(@board_sql) == [["total", 0, nil]]
    assert {:ok, %{updated: 0}} = SeedCopyFix.apply(Repo)
    assert_raise RuntimeError, ~r/Unverified seed board/, fn -> V3Seeder.seed!() end
  end

  test "data fix and rollback leave newly seeded neutral content untouched" do
    before = Enum.sort_by(Repo.all(ForumHostBoard), & &1.hosted_board_id)
    assert {:ok, %{updated: 0, rollback_token: token}} = SeedCopyFix.apply(Repo)
    assert {:ok, 0} = SeedCopyFix.rollback(Repo, token)
    assert Enum.sort_by(Repo.all(ForumHostBoard), & &1.hosted_board_id) == before

    for {key, _old, new} <- SeedCopyFix.changes(),
        spec <- V3Seeder.launch_boards(),
        spec.slug_key == key do
      assert spec.description == new
    end
  end

  test "reseeding legacy boards preserves existing boards and signed threads", %{boards: boards} do
    [{_, old, new} | _] = SeedCopyFix.changes()
    board = set_description!(boards["台灣時事"], old)

    # Simulate the payload hash recorded when the board was created with old copy.
    intent_id = "v3_seed_board_tw-current-affairs"
    intent = Repo.get!(ForumHostAcceptedIntent, intent_id)
    intent |> Ecto.Changeset.change(payload_hash: String.duplicate("0", 64)) |> Repo.update!()
    board |> Ecto.Changeset.change(title: "已改名的時事看板") |> Repo.update!()

    thread_id = "thr_v3_seed_tw-current-affairs"
    thread = HostedContentStore.get("thread", thread_id)
    old_title = "【置頂】台灣時事版開版說明：一證一號，理性對談"

    thread
    |> Ecto.Changeset.change(payload: Map.put(thread.payload, "title", old_title))
    |> Repo.update!()

    assert [["total", 1, nil], ["board", 1, slug]] = run_sql(@thread_sql)
    assert slug == board.slug

    assert {:ok, rerun} = V3Seeder.seed!()
    assert length(rerun.boards) == 6
    assert Enum.any?(rerun.boards, &(&1.board_id == board.hosted_board_id))
    assert Enum.all?(rerun.boards, &(&1.thread == :existing))
    assert description(board) == old

    Repo.update_all(
      from_board(board.hosted_board_id),
      set: [title: "台灣時事"]
    )

    assert {:ok, %{updated: 1}} = SeedCopyFix.apply(Repo)
    assert description(board) == new
    assert {:ok, _} = V3Seeder.seed!()
    assert description(board) == new
    assert HostedContentStore.get("thread", thread_id).payload["title"] == old_title
    assert Repo.aggregate(ForumHostBoard, :count) == map_size(boards)
  end

  test "verification SQL runs in a read-only transaction", %{boards: boards} do
    board = boards["台灣時事"]
    [{_, old, _} | _] = SeedCopyFix.changes()
    set_description!(board, old)

    for path <- [@board_sql, @thread_sql] do
      sql = File.read!(path)
      assert sql =~ "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;"
      assert String.ends_with?(String.trim(sql), "COMMIT;")

      refute extract_select(path) =~
               ~r/\b(INSERT|UPDATE|DELETE|CREATE|DROP|ALTER|TRUNCATE|FOR UPDATE)\b/i
    end

    Ecto.Adapters.SQL.query!(Repo, "SET TRANSACTION READ ONLY", [])
    assert [["total", 1, nil], ["board", 1, slug]] = run_sql(@board_sql)
    assert slug == board.slug
    assert run_sql(@thread_sql) == [["total", 0, nil]]
  end

  defp from_board(id) do
    import Ecto.Query
    from(b in ForumHostBoard, where: b.hosted_board_id == ^id)
  end

  defp set_description!(board, description) do
    board |> Ecto.Changeset.change(description: description) |> Repo.update!()
  end

  defp description(board), do: Repo.get!(ForumHostBoard, board.hosted_board_id).description

  defp insert_board!(slug, description, visibility \\ "public") do
    Repo.insert!(%ForumHostBoard{
      hosted_board_id: slug,
      slug: slug,
      canonical_board_uri: "https://example.test/boards/" <> slug,
      title: slug,
      description: description,
      content_visibility: visibility
    })
  end

  defp assert_changed_only_description(before, expected) do
    after_board = Repo.get!(ForumHostBoard, before.hosted_board_id)
    assert after_board.description == expected

    ignored = [:description, :updated_at]
    assert Map.drop(after_board, ignored) == Map.drop(before, ignored)
  end

  defp run_sql(path), do: Ecto.Adapters.SQL.query!(Repo, extract_select(path), []).rows

  defp extract_select(path) do
    sql = File.read!(path)
    {start, _} = :binary.match(sql, "WITH ")
    {finish, _} = :binary.match(sql, "COMMIT;")
    binary_part(sql, start, finish - start) |> String.trim() |> String.trim_trailing(";")
  end
end
