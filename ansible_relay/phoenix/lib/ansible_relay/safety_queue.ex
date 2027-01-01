defmodule AnsibleRelay.SafetyQueue do
  @moduledoc "Private operator inbox. An open event is itself the durable notification."
  import Ecto.Query
  alias AnsibleRelay.{Repo, Db.SafetyEvent, ReadModel.Queries, ForumHost.Moderation}
  @page 20

  def admin?(did) do
    did in (System.get_env("ELIX_SAFETY_ADMIN_DIDS", "")
            |> String.split(",", trim: true)
            |> Enum.map(&String.trim/1)) and is_binary(did) and did != ""
  end

  def notify(data, did) do
    if admin?(did) do
      now = DateTime.utc_now()
      overdue = overdue_count(now)
      admin_log_overdue(overdue, now, now)

      data
      |> Map.put(:safety_open, count())
      |> Map.put(:safety_overdue, overdue)
    else
      data
    end
  end

  @doc "Number of open platform cases past their review deadline."
  def overdue_count(now \\ DateTime.utc_now()) do
    Repo.aggregate(
      AnsibleRelay.ReportDetails.overdue_query(SafetyEvent, now),
      :count,
      log: false
    )
  end

  @doc "Number of open board reports past their review deadline."
  def board_overdue_count(now \\ DateTime.utc_now()) do
    Repo.aggregate(
      AnsibleRelay.ReportDetails.overdue_query(AnsibleRelay.Db.ForumHostReport, now),
      :count,
      log: false
    )
  end

  @doc """
  Reuses the P12 operator alert channel: the same Cloud Logging signal route as
  ELIX_SAFETY_REPORT_RECEIVED. Emits at most once per hour per node, and only
  counts, never identities or report details.
  """
  def check_overdue(now \\ DateTime.utc_now()) do
    overdue = overdue_count(now)
    admin_log_overdue(overdue, now, DateTime.utc_now())
    overdue
  end

  @doc "Scheduled check across platform cases and board reports."
  def check_all_overdue(now \\ DateTime.utc_now()) do
    platform = overdue_count(now)
    board = board_overdue_count(now)
    emit_overdue(now, fn -> {platform, board} end)
    %{count: platform + board, platform: platform, board: board}
  end

  @overdue_log_interval_seconds 3600

  defp admin_log_overdue(platform, now, log_time) do
    # Skip the extra board query while the shared throttle window is closed.
    if not throttled?(log_time) do
      emit_overdue(log_time, fn -> {platform, board_overdue_count(now)} end)
    end

    :ok
  end

  defp throttled?(time) do
    last = :persistent_term.get({__MODULE__, :overdue_logged_at}, nil)
    not is_nil(last) and DateTime.to_unix(time) - last < @overdue_log_interval_seconds
  end

  defp emit_overdue(time, counts) do
    if not throttled?(time) do
      :global.trans(
        {{__MODULE__, :overdue_log}, self()},
        fn ->
          if not throttled?(time) do
            {platform, board} = counts.()
            total = platform + board

            if total > 0 do
              :persistent_term.put({__MODULE__, :overdue_logged_at}, DateTime.to_unix(time))
              require Logger

              Logger.warning(
                "ELIX_SAFETY_CASE_OVERDUE count=#{total} platform=#{platform} board=#{board}"
              )
            end
          end

          :ok
        end,
        [node()]
      )
    end

    :ok
  end

  defp count, do: Repo.aggregate(from(e in SafetyEvent, where: e.status == "open"), :count)

  def page(did, params) do
    with true <- admin?(did),
         {cursor, ""} when cursor >= 0 and cursor < 9_223_372_036_854_775_807 <-
           Integer.parse(if(is_binary(params["after"]), do: params["after"], else: "0")) do
      history = params["view"] == "history"
      now = DateTime.utc_now()

      with {:ok, overdue_filter} <- parse_overdue(params["overdue"]) do
        query =
          if history do
            from(e in SafetyEvent,
              where: e.status != "open" and (^cursor == 0 or e.id < ^cursor),
              order_by: [desc: e.id]
            )
          else
            from(e in SafetyEvent, where: e.status == "open" and e.id > ^cursor, order_by: e.id)
          end

        query =
          case overdue_filter do
            nil -> query
            true -> from(e in query, where: e.status == "open" and e.due_at < ^now)
            false -> from(e in query, where: not (e.status == "open" and e.due_at < ^now))
          end

        rows = Repo.all(limit(query, ^(@page + 1)), log: false)
        entries = Enum.take(rows, @page)

        {:ok,
         %{
           account_did: did,
           open: count(),
           overdue: overdue_count(now),
           history: history,
           cases: Enum.map(entries, &summary(&1, did)),
           next: if(length(rows) > @page, do: List.last(entries).id)
         }}
      else
        _ -> {:error, :invalid_request}
      end
    else
      _ -> {:error, :invalid_request}
    end
  end

  defp parse_overdue(nil), do: {:ok, nil}
  defp parse_overdue("true"), do: {:ok, true}
  defp parse_overdue("false"), do: {:ok, false}
  defp parse_overdue(_), do: :error

  defp target(e) do
    with [type, id] <- String.split(e.target_ref, ":", parts: 2),
         %{author_did: author} = item when author == e.subject_did <- Queries.content(type, id),
         do: item,
         else: (_ -> nil)
  end

  defp summary(e, did) do
    item = target(e)

    preview =
      if item do
        ~w(title content body text)
        |> Enum.map(&item.payload[&1])
        |> Enum.filter(&is_binary/1)
        |> Enum.join("\n")
        |> String.slice(0, 4000)
      end

    e
    |> Map.take([
      :id,
      :event_type,
      :target_ref,
      :reason_code,
      :note,
      :status,
      :inserted_at,
      :reviewer_did,
      :decision_reason,
      :reviewed_at,
      :source_url,
      :signals,
      :due_at
    ])
    |> Map.merge(%{
      preview: preview,
      can_remove: e.status == "open" and removable?(item, did),
      reviewer: "platform",
      overdue: AnsibleRelay.ReportDetails.overdue?(e)
    })
  end

  defp removable?(%{entity_type: type, board_id: board}, did)
       when type in ~w(thread post comment) and is_binary(board) and board != "" do
    case AnsibleRelay.ForumHost.PostingGate.get_board(board) do
      nil -> false
      b -> Moderation.moderator?(did, b)
    end
  end

  defp removable?(_, _), do: false

  def decide(did, %{"id" => id, "decision" => decision, "reason" => reason} = params)
      when is_integer(id) and id > 0 and id < 9_223_372_036_854_775_807 and
             decision in ~w(actioned dismissed remove) and is_binary(reason) do
    Repo.transaction(fn ->
      if not admin?(did), do: Repo.rollback(:forbidden)

      if String.trim(reason) == "" or String.length(reason) > 500,
        do: Repo.rollback(:invalid_request)

      e =
        Repo.one(
          from(e in SafetyEvent, where: e.id == ^id and e.status == "open", lock: "FOR UPDATE"),
          log: false
        ) || Repo.rollback(:already_closed)

      if decision == "remove" do
        item = target(e)
        if not removable?(item, did), do: Repo.rollback(:forbidden)

        case Moderation.create_action(%{
               moderator_did: did,
               board_id: item.board_id,
               target_ref: item.entity_id,
               action: "remove_post_from_board",
               reason_code: params["public_reason"]
             }) do
          {:ok, _} -> :ok
          _ -> Repo.rollback(:invalid_request)
        end
      end

      status = if decision == "dismissed", do: "dismissed", else: "actioned"

      e
      |> Ecto.Changeset.change(
        status: status,
        reviewer_did: did,
        reviewed_at: DateTime.utc_now(),
        decision_reason: String.trim(reason)
      )
      |> Repo.update!(log: false)

      %{id: id, status: status}
    end)
  end

  def decide(_, _), do: {:error, :invalid_request}
end
