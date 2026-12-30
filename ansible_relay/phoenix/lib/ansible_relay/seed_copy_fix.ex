defmodule AnsibleRelay.SeedCopyFix do
  @moduledoc """
  Manual, reversible data fix for legacy seeded board descriptions.

  This module is never called on startup or by a migration. Only board
  descriptions that exactly match an old seed description are updated.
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
     "手機、電腦硬體、生產力工具、電信資費與日常消費情報，歡迎閱讀與參與討論。"},
    {"genesis-public-discussion", "公共議題的長對話。這個板要求真人驗證才能發文 — 沒有機器人，沒有網軍。", "公共議題的長篇討論，歡迎閱讀與參與討論。"}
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
          %{rows: rows} =
            Ecto.Adapters.SQL.query!(
              repo,
              """
              UPDATE forum_host_boards
                 SET description = $2, updated_at = (CURRENT_TIMESTAMP AT TIME ZONE 'UTC')
               WHERE description COLLATE "C" = $1
              RETURNING hosted_board_id
              """,
              [old, new]
            )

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

        %{num_rows: n} =
          Ecto.Adapters.SQL.query!(
            repo,
            """
            UPDATE forum_host_boards
               SET description = $2, updated_at = (CURRENT_TIMESTAMP AT TIME ZONE 'UTC')
             WHERE hosted_board_id = $1 AND description COLLATE "C" = $3
            """,
            [id, old, new]
          )

        count + n
      end)
    end)
  end

  defp with_release_repo(fun) do
    Application.load(:ansible_relay)
    {:ok, result, _} = Ecto.Migrator.with_repo(Repo, fn _ -> fun.() end)
    result
  end
end
