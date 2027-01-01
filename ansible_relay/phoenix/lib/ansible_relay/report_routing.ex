defmodule AnsibleRelay.ReportRouting do
  @moduledoc """
  Single routing policy for new reports.

  Configure :report_routing with a map from reason code to "platform" or
  "board". Unlisted reasons stay with the queue of the entry point.
  Stored reports identify their reviewer by the table that holds them, so a
  later policy change never mislabels or moves existing reports.
  """

  alias AnsibleRelay.{SafetyReports, ReadModel.Queries}
  alias AnsibleRelay.Db.{ForumHostBoard, ForumHostReport, SafetyEvent}
  alias AnsibleRelay.ForumHost.{Moderation, PostingGate, ReportReason}

  @default %{
    "suspected_misinformation" => "platform",
    "suspected_automated_or_ai_account" => "platform"
  }

  def destination(entry, reason) when entry in [:platform, :board] do
    policy = Application.get_env(:ansible_relay, :report_routing, @default)

    case Map.get(policy, reason) do
      nil -> entry
      "platform" -> :platform
      "board" -> :board
      other -> raise ArgumentError, "invalid report routing destination: #{inspect(other)}"
    end
  end

  def platform(attrs, item, opts \\ []) do
    with :ok <- ReportReason.validate_target(attrs[:reason_code], attrs[:target_kind]) do
      case destination(:platform, attrs[:reason_code]) do
        :board ->
          if attrs[:event_type] == "report_content" and is_map(item) and
               item.entity_type in ~w(thread post context_note) and
               is_binary(item.board_id) and item.board_id != "" do
            with :ok <- ReportReason.validate(attrs[:reason_code], attrs[:note]),
                 :ok <- distinct(attrs[:reporter_did], attrs[:subject_did]) do
              Moderation.create_report(%{
                reporter_did: attrs[:reporter_did],
                target_kind: item.entity_type,
                target_ref: item.entity_id,
                board_id: item.board_id,
                reason_code: attrs[:reason_code],
                note: attrs[:note],
                source_url: attrs[:source_url],
                signals: attrs[:signals]
              })
            end
          else
            # Profiles, comments and block events have no board-report equivalent.
            SafetyReports.create(attrs, opts)
          end

        :platform ->
          SafetyReports.create(attrs, opts)
      end
    end
  end

  def board(attrs) do
    with :ok <- ReportReason.validate(attrs[:reason_code], attrs[:note]),
         :ok <- ReportReason.validate_target(attrs[:reason_code], attrs[:target_kind]) do
      case destination(:board, attrs[:reason_code]) do
        :board -> Moderation.create_report(attrs)
        :platform -> forward_to_platform(attrs)
      end
    end
  end

  defp forward_to_platform(attrs) do
    type = attrs[:target_kind]
    id = attrs[:target_ref]
    note = attrs[:note]

    with true <- type in ForumHostReport.target_kinds(),
         true <- is_binary(id) and byte_size(id) in 1..512,
         %ForumHostBoard{} = board <- PostingGate.get_board(attrs[:board_id]),
         %{board_id: content_board} = item when is_binary(content_board) <-
           Queries.content(type, id),
         %ForumHostBoard{hosted_board_id: hosted} <- PostingGate.get_board(content_board),
         true <- hosted == board.hosted_board_id do
      if is_nil(note) or (is_binary(note) and String.length(note) <= 2000) do
        SafetyReports.create(
          %{
            event_type: "report_content",
            reporter_did: attrs[:reporter_did],
            subject_did: item.author_did,
            target_kind: if(type == "context_note", do: "content", else: type),
            target_ref: type <> ":" <> id,
            reason_code: attrs[:reason_code],
            note: note,
            source_url: attrs[:source_url],
            signals: attrs[:signals]
          },
          rate_limit: true
        )
      else
        {:error, :invalid_safety_event}
      end
    else
      _ -> {:error, :unknown_target}
    end
  end

  # Signed platform reports do not carry the resolved target. Resolve it only
  # when configuration sends that reason to a board.
  def signed_platform(attrs) do
    with :ok <- ReportReason.validate_target(attrs[:reason_code], attrs[:target_kind]) do
      case destination(:platform, attrs[:reason_code]) do
        :board ->
          item =
            case String.split(attrs[:target_ref] || "", ":", parts: 2) do
              [type, id] ->
                case Queries.content(type, id) do
                  %{author_did: author, entity_type: ^type} = found ->
                    target =
                      if type == "context_note", do: "content", else: type

                    if author == attrs[:subject_did] and target == attrs[:target_kind],
                      do: found,
                      else: nil

                  _ ->
                    nil
                end

              _ ->
                nil
            end

          # Legacy signed targets use an unprefixed ID plus target_kind.
          item =
            item ||
              legacy_item(attrs)

          platform(attrs, item)

        :platform ->
          SafetyReports.create(attrs)
      end
    end
  end

  defp legacy_item(attrs) do
    type = attrs[:target_kind]

    if type in ~w(thread post) and is_binary(attrs[:target_ref]) do
      case Queries.content(type, attrs[:target_ref]) do
        %{author_did: author} = item ->
          if author == attrs[:subject_did], do: item, else: nil

        _ ->
          nil
      end
    end
  end

  defp distinct(reporter, subject) when is_binary(reporter) and reporter == subject,
    do: {:error, :cannot_report_self}

  defp distinct(_, _), do: :ok

  def safety_json(record), do: render(record, :safety)
  def board_json(record), do: render(record, :board)

  defp render(%SafetyEvent{} = event, :safety) do
    event
    |> Map.take(
      ~w(id event_type reporter_did subject_did target_kind target_ref reason_code status inserted_at)a
    )
    |> Map.put(:reviewer, "platform")
  end

  defp render(%ForumHostReport{} = report, :board) do
    report
    |> Map.take(
      ~w(id target_kind target_ref board_id reporter_did reason_code note status inserted_at)a
    )
    |> Map.put(:reviewer, "board")
  end

  @doc """
  Board moderation list item: the receipt shape plus the review deadline.
  Private details are added only when present, and only in this moderator view.
  """
  def board_admin_json(%ForumHostReport{} = report) do
    json =
      report
      |> board_json()
      |> Map.put(:due_at, report.due_at)
      |> Map.put(:overdue, AnsibleRelay.ReportDetails.overdue?(report))

    if report.source_url || (report.signals || []) != [] do
      Map.merge(json, %{source_url: report.source_url, signals: report.signals || []})
    else
      json
    end
  end

  # Preserve the outer shape and fields of the endpoint that received the report.
  defp render(%SafetyEvent{} = event, :board) do
    [type, id] = String.split(event.target_ref, ":", parts: 2)
    item = Queries.content(type, id)
    board = item && PostingGate.get_board(item.board_id)

    %{
      id: event.id,
      target_kind:
        if(type == "context_note" or event.target_kind == "content",
          do: type,
          else: event.target_kind
        ),
      target_ref: id,
      board_id: board && board.hosted_board_id,
      reporter_did: event.reporter_did,
      reason_code: event.reason_code,
      note: event.note,
      status: event.status,
      inserted_at: event.inserted_at,
      reviewer: "platform"
    }
  end

  defp render(%ForumHostReport{} = report, :safety) do
    type = report.target_kind
    item = Queries.content(type, report.target_ref)

    %{
      id: report.id,
      event_type: "report_content",
      reporter_did: report.reporter_did,
      subject_did: item && item.author_did,
      target_kind: if(type == "context_note", do: "content", else: type),
      target_ref: type <> ":" <> report.target_ref,
      reason_code: report.reason_code,
      status: report.status,
      inserted_at: report.inserted_at,
      reviewer: "board"
    }
  end
end
