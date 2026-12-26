defmodule AnsibleRelay.BoardSubscriptions do
  @moduledoc "Private account preferences; never published as content or inferred from a reader hint."
  import Ecto.Query
  alias AnsibleRelay.Repo
  alias AnsibleRelay.Db.ForumHostBoard
  alias AnsibleRelay.ForumHost.PostingGate

  def list(account_id) do
    Repo.all(from(s in visible_query(account_id), order_by: s.board_id, select: s.board_id))
  end

  def visible_query(account_id) do
    from(s in "hosted_board_subscriptions",
      join: b in ForumHostBoard,
      on: b.hosted_board_id == s.board_id,
      where: s.account_id == type(^account_id, :binary_id),
      where: b.content_visibility == "public",
      where: fragment("?->>'discovery' = 'public'", b.access_policy),
      where: fragment("?->'read'->>'requirement' = 'public'", b.access_policy)
    )
  end

  def set(account_id, board_id, subscribed) when is_boolean(subscribed) do
    case PostingGate.get_board(board_id) do
      %{
        hosted_board_id: id,
        content_visibility: "public",
        access_policy: %{"discovery" => "public", "read" => %{"requirement" => "public"}}
      } ->
        if subscribed do
          Repo.insert_all(
            "hosted_board_subscriptions",
            [%{account_id: Ecto.UUID.dump!(account_id), board_id: id}],
            on_conflict: :nothing,
            conflict_target: [:account_id, :board_id]
          )
        else
          remove(account_id, id)
        end

        {:ok, %{board_id: id, subscribed: subscribed}}

      # An existing preference can still be removed if a board becomes private.
      _ when subscribed == false ->
        remove(account_id, board_id)
        {:ok, %{board_id: board_id, subscribed: false}}

      _ ->
        {:error, :board_not_found}
    end
  end

  defp remove(account_id, id) do
    Repo.delete_all(
      from(s in "hosted_board_subscriptions",
        where: s.account_id == type(^account_id, :binary_id) and s.board_id == ^id
      )
    )
  end
end
