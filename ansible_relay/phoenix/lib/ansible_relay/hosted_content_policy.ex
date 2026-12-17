defmodule AnsibleRelay.HostedContentPolicy do
  @moduledoc "Shared acceptance-time policy for direct writes and staged publication."
  alias AnsibleRelay.{AbuseDetector, HostedCustody, HostedQualifications, HostedContentStore}
  alias AnsibleRelay.ForumHost.{PostingGate, Moderation}
  @gated_entity_types ~w(thread post comment)

  def authorize(conn, account, entity_type, entity_id, action, payload) do
    with :ok <- visibility(entity_type, payload),
         :ok <- rate_limit(conn, account.did),
         :ok <- check_posting_gate(conn, entity_type, entity_id, action, payload, account.did),
         :ok <- thread_lock(entity_type, action, payload) do
      :ok
    end
  end

  # nil is used only by the operator-run seeder, never by an HTTP route.
  defp rate_limit(nil, _), do: :ok
  defp rate_limit(_, did), do: AbuseDetector.check_did(did)

  defp visibility("follow", %{"visibility" => "federated"}), do: :ok
  defp visibility(_, %{"visibility" => "private"}), do: {:error, :private_content}

  defp visibility(_, payload) do
    if Map.get(payload, "visibility", "public") in ["public", "unlisted"],
      do: :ok,
      else: {:error, :invalid_visibility}
  end

  defp thread_lock(type, action, payload) when type in ["post", "comment"] and action != "delete",
    do: Moderation.authorize_thread_post(payload["threadId"] || payload["thread_id"])

  defp thread_lock(_, _, _), do: :ok

  defp check_posting_gate(conn, entity_type, entity_id, op_type, payload_map, author_did)
       when entity_type in @gated_entity_types and op_type in ["insert", "update"] do
    # Edits must satisfy both stored and submitted destinations. Replies inherit
    # the thread's board so omission of boardId cannot bypass qualification checks.
    stored = if op_type == "update", do: stored_payload(entity_type, entity_id), else: %{}
    board_ids = Enum.uniq(board_ids(stored) ++ board_ids(payload_map))

    Enum.reduce_while(board_ids, :ok, fn board_id, :ok ->
      result =
        case PostingGate.get_board(board_id) do
          nil ->
            {:error, :board_not_found}

          board ->
            with :ok <- PostingGate.authorize_board_post(conn, board, author_did),
                 :ok <- check_poll_role(conn, board, entity_type, payload_map, author_did),
                 do: check_required_attributes(board, HostedQualifications.current(author_did))
        end

      if result == :ok, do: {:cont, :ok}, else: {:halt, result}
    end)
  end

  defp check_posting_gate(_conn, _entity_type, _entity_id, _op_type, _payload_map, _author_did),
    do: :ok

  defp check_poll_role(conn, board, "thread", %{"poll" => poll}, did) when is_map(poll),
    do: PostingGate.authorize_poll_creation(conn, board, did)

  defp check_poll_role(_, _, _, _, _), do: :ok

  defp stored_payload(type, id) do
    case HostedContentStore.get(type, id) do
      %{payload: payload} ->
        payload

      _ ->
        %{}
    end
  end

  defp board_ids(payload) do
    board_id = payload["boardId"] || payload["board_id"]
    thread_id = payload["threadId"] || payload["thread_id"]
    parent = if is_binary(thread_id), do: stored_payload("thread", thread_id), else: %{}

    [board_id, parent["boardId"] || parent["board_id"]]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
  end

  def check_required_attributes(board, account) do
    required = extract_required_attributes(board)

    if required == [] do
      :ok
    else
      held = MapSet.new(account.verified_attributes || [])
      missing = Enum.reject(required, &MapSet.member?(held, &1))

      if missing == [] do
        :ok
      else
        {:error, :posting_requires_attributes, required, missing}
      end
    end
  end

  defp extract_required_attributes(board) do
    policy = Map.get(board, :posting_policy) || Map.get(board, "posting_policy") || %{}
    direct = HostedCustody.normalize_verified_attributes(policy["required_attributes"] || [])

    legacy =
      (policy["required_credentials"] || [])
      |> List.wrap()
      |> Enum.flat_map(fn
        %{"type" => "NationalityCredential", "claims" => %{"nationality" => "TWN"}} ->
          ["twn_citizen"]

        %{"type" => "AgeOver18Credential"} ->
          ["age_18_plus"]

        _ ->
          []
      end)

    (direct ++ legacy) |> Enum.uniq() |> Enum.sort()
  end
end
