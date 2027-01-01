defmodule AnsibleRelay.HostedContentPolicy do
  @moduledoc "Shared acceptance-time policy for direct writes and staged publication."
  alias AnsibleRelay.{AbuseDetector, HostedCustody, HostedQualifications, HostedContentStore}
  alias AnsibleRelay.ForumHost.{PostingGate, Moderation}
  @gated_entity_types ~w(thread post comment)

  @rate_limited_content_types ~w(thread post comment)

  @doc """
  `surface` is `:content` only for direct content writes
  (`HostedContentStore.write/3`: `/api/v3/content` and the `/api/v3/ops`
  adapter). Other callers that reuse this policy as a posting gate (companion
  activity decisions, taste review updates, poll votes) pass the default
  `:gate` and keep the unchanged shared per-DID bucket.
  """
  def authorize(conn, account, entity_type, entity_id, action, payload, surface \\ :gate) do
    with :ok <- visibility(entity_type, payload),
         :ok <- rate_limit(conn, account, entity_type, action, surface),
         :ok <- check_posting_gate(conn, entity_type, entity_id, action, payload, account.did),
         :ok <- thread_lock(entity_type, action, payload) do
      :ok
    end
  end

  # nil is used only by the operator-run seeder, never by an HTTP route.
  defp rate_limit(nil, _, _, _, _), do: :ok

  # Ordinary posts (threads), replies (posts) and comments: tier bucket + metrics.
  # The tier is the account's effective trust tier from server-held
  # qualifications (HostedQualifications.effective/1, already applied by
  # HostedContentStore.write/3). Community witnessing does not change it.
  # Deletes keep the shared DID bucket so losing a qualification or being a
  # Lv.0 account never makes removing one's own content harder than today.
  defp rate_limit(_conn, account, entity_type, action, :content)
       when entity_type in @rate_limited_content_types and action != "delete" do
    tier = AbuseDetector.content_tier(Map.get(account, :trust_tier))

    # B2b: long-window (minute/hour) caps apply to inserts only, and are
    # inspected before the burst bucket so a refused insert is not counted.
    window_decision =
      if action == "insert",
        do: AnsibleRelay.ContentWindowLimiter.check(account.did, tier),
        else: :ok

    {decision, window} =
      case window_decision do
        :ok ->
          burst = AbuseDetector.check_content(account.did, tier)

          if burst == :ok and action == "insert",
            do: AnsibleRelay.ContentWindowLimiter.record(account.did)

          {burst, "burst"}

        {:error, :rate_limited, %{window: w}} = refused ->
          {refused, w}
      end

    AnsibleRelay.Metrics.inc("elix_content_rate_limit_checks_total", %{
      trust_tier: Integer.to_string(tier),
      entity_type: entity_type,
      result: if(decision == :ok, do: "allowed", else: "throttled"),
      window: if(decision == :ok, do: "none", else: window)
    })

    decision
  end

  defp rate_limit(_, account, _, _, _), do: AbuseDetector.check_did(account.did)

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
