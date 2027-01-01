defmodule AnsibleRelay.SeedCopyFix do
  @moduledoc """
  Manual, reversible data fix for legacy seeded board descriptions.

  This module is never called on startup or by a migration. Only public V3 boards
  with a matching creation intent, seed author, welcome thread and unchanged
  description qualify. Legacy Dart boards have random intent IDs and are skipped.
  Signed welcome threads are left unchanged.

      bin/ansible_relay eval "AnsibleRelay.SeedCopyFix.apply()"

  The printed rollback token can restore those boards, provided their
  descriptions have not been edited since:

      AnsibleRelay.SeedCopyFix.rollback(token)
  """

  alias AnsibleRelay.Repo

  @changes [
    {"tw-current-affairs", "公共政策、社會新聞與在地時事深度討論（Lv.2 強驗證真人專區，防網軍帶風向）。",
     "公共政策、社會新聞與在地時事討論，歡迎閱讀與參與討論。"},
    {"tech-engineering", "軟體開發、AI、資安、系統架構與開源專案交流（Lv.1 一般真人版）。",
     "軟體開發、AI、資安、系統架構與開源專案交流，歡迎閱讀與參與討論。"},
    {"finance-investing", "台股、美股、ETF、總體經濟與資產配置交流（Lv.2 強驗證真人專區，防詐騙群組）。",
     "台股、美股、ETF、總體經濟與資產配置交流，歡迎閱讀與參與討論。"},
    {"digital-life", "手機、電腦硬體、生產力工具、電信資費與日常消費情報（Lv.1 一般真人版）。",
     "手機、電腦硬體、生產力工具、電信資費與日常消費情報，歡迎閱讀與參與討論。"}
  ]

  def changes, do: @changes

  def apply do
    with_release_repo(fn ->
      {:ok, result} = apply(Repo)

      IO.puts(
        "Elix seed copy fix: " <>
          Jason.encode!(%{updated: result.updated, rollback_token: result.rollback_token})
      )

      :ok
    end)
  end

  def rollback(token) when is_binary(token) do
    with_release_repo(fn ->
      {:ok, count} = rollback(Repo, token)
      IO.puts("Elix seed copy rollback: restored #{count} board descriptions")
      :ok
    end)
  end

  def apply(repo) when is_atom(repo) do
    repo.transaction(fn ->
      entries =
        Enum.flat_map(@changes, fn {key, old, new} ->
          %{rows: rows} = replace_copy(repo, key, old, new, nil)

          Enum.map(rows, fn [id] -> [key, id] end)
        end)

      token = entries |> Jason.encode!() |> Base.url_encode64(padding: false)
      %{updated: length(entries), rollback_token: token}
    end)
  end

  def rollback(repo, token) when is_atom(repo) and is_binary(token) do
    entries = token |> Base.url_decode64!(padding: false) |> Jason.decode!()
    changes = Map.new(@changes, fn {key, old, new} -> {key, {old, new}} end)

    repo.transaction(fn ->
      Enum.reduce(entries, 0, fn [key, id], count ->
        {old, new} = Map.fetch!(changes, key)

        true = is_binary(id)
        %{num_rows: n} = replace_copy(repo, key, new, old, id)

        count + n
      end)
    end)
  end

  # Apply and rollback use the same ownership and visibility checks. The
  # rollback token only narrows the selection and cannot authorize other boards.
  defp replace_copy(repo, key, old, new, id) do
    Ecto.Adapters.SQL.query!(
      repo,
      """
      UPDATE forum_host_boards AS b
         SET description = $2, updated_at = (CURRENT_TIMESTAMP AT TIME ZONE 'UTC')
        FROM forum_host_accepted_intents i
        JOIN hosted_accounts a ON a.did = i.author_did
        JOIN hosted_contents c ON c.author_did = a.did AND c.board_id = i.result_id
       WHERE b.hosted_board_id = i.result_id
         AND i.intent_id = $3 AND i.action = 'create_board' AND i.result_kind = 'forum_host_board'
         AND a.handle = 'elix_plaza_host' AND a.auth_method = 'passkey'
         AND c.entity_type = 'thread' AND c.entity_id = $4 AND c.sig_verified AND NOT c.deleted
         AND b.content_visibility = 'public' AND b.access_policy ->> 'discovery' = 'public'
         AND b.access_policy -> 'read' ->> 'requirement' = 'public'
         AND b.description COLLATE "C" = $1
         AND ($5::text IS NULL OR b.hosted_board_id = $5)
      RETURNING b.hosted_board_id
      """,
      [old, new, "v3_seed_board_" <> key, "thr_v3_seed_" <> key, id]
    )
  end

  defp with_release_repo(fun) do
    Application.load(:ansible_relay)
    {:ok, result, _} = Ecto.Migrator.with_repo(Repo, fn _ -> fun.() end)
    result
  end
end
