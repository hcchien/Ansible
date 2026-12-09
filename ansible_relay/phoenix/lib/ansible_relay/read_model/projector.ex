defmodule AnsibleRelay.ReadModel.Projector do
  @moduledoc """
  Synchronous, in-process Read Plane projector for the unified V3 Phoenix
  Modular Monolith (Elix Core API).

  Invoked immediately after `OpStore` accepts a verified op so writes become
  readable via `/api/v1/explore`, `/api/v1/home`, `/api/v1/board-feed`, and
  `/api/v1/thread/:thread_id` with 0ms Read-Your-Own-Writes latency.
  """

  import Ecto.Query

  alias AnsibleRelay.{DidAccountCache, Repo, ReputationTier}
  alias AnsibleRelay.Db.{ReadFeedItem, ReadFollowEdge}

  @feed_entity_types ~w(thread post comment murmur note context_note)
  @relayable_visibilities ~w(public unlisted)

  @doc "Projects an accepted, signature-verified op into the local Read Plane."
  def project_op(op, log_id) when is_map(op) and is_integer(log_id) do
    payload_map = decode_payload(op.payload)
    visibility = Map.get(payload_map, "visibility", "public")

    cond do
      # Constitution V2.0 Base Rule 2: private content must never enter the
      # public Read Plane projection.
      visibility == "private" ->
        :ok

      op.entity_type == "follow" ->
        project_follow(op, payload_map)

      op.entity_type in @feed_entity_types ->
        project_feed_item(op, log_id, payload_map, visibility)

      true ->
        :ok
    end
  end

  @doc "Updates `trust_tier` / `reputation_tier` on an author's projected items when their tier changes."
  def sync_author_tier(author_did, trust_tier)
      when is_binary(author_did) and trust_tier in [0, 1, 2] do
    rep_tier = ReputationTier.from_trust_tier(trust_tier)

    from(f in ReadFeedItem, where: f.author_did == ^author_did)
    |> Repo.update_all(set: [trust_tier: trust_tier, reputation_tier: rep_tier])

    :ok
  end

  defp project_feed_item(%{op_type: "delete"} = op, _log_id, _payload_map, _visibility) do
    from(f in ReadFeedItem,
      where: f.entity_type == ^op.entity_type and f.entity_id == ^op.entity_id
    )
    |> Repo.update_all(set: [deleted: true])

    :ok
  end

  defp project_feed_item(%{op_type: "update"} = op, _log_id, payload_map, visibility) do
    if visibility in @relayable_visibilities do
      from(f in ReadFeedItem,
        where: f.entity_type == ^op.entity_type and f.entity_id == ^op.entity_id
      )
      |> Repo.update_all(set: [payload: payload_map, visibility: visibility])
    end

    :ok
  end

  defp project_feed_item(op, log_id, payload_map, visibility) do
    if visibility in @relayable_visibilities do
      rep_tier = DidAccountCache.reputation_tier(op.author_did)
      trust_tier = ReputationTier.to_trust_tier(rep_tier)
      author_handle = resolve_handle(op.author_did)
      created_at = parse_created_at(payload_map["createdAt"] || op[:received_at])

      attrs = %{
        op_id: op.op_id,
        log_id: log_id,
        author_did: op.author_did,
        author_handle: author_handle,
        entity_type: op.entity_type,
        entity_id: op.entity_id,
        board_id: payload_map["boardId"] || payload_map["board_id"],
        thread_id: payload_map["threadId"] || payload_map["thread_id"],
        visibility: visibility,
        payload: payload_map,
        reputation_tier: rep_tier,
        trust_tier: trust_tier,
        sig_verified: true,
        deleted: false,
        created_at: created_at
      }

      %ReadFeedItem{}
      |> ReadFeedItem.changeset(attrs)
      |> Repo.insert(on_conflict: :nothing, conflict_target: :op_id)
    end

    :ok
  end

  defp project_follow(op, payload_map) do
    target_did = payload_map["targetDid"] || payload_map["target_did"] || op.entity_id

    cond do
      not is_binary(target_did) or target_did == "" ->
        :ok

      op.op_type == "delete" ->
        from(e in ReadFollowEdge,
          where: e.follower_did == ^op.author_did and e.author_did == ^target_did
        )
        |> Repo.delete_all()

        :ok

      true ->
        %ReadFollowEdge{}
        |> ReadFollowEdge.changeset(%{
          follower_did: op.author_did,
          author_did: target_did,
          created_at: DateTime.utc_now()
        })
        |> Repo.insert(on_conflict: :nothing, conflict_target: [:follower_did, :author_did])

        :ok
    end
  end

  defp resolve_handle(did) do
    case DidAccountCache.get(did) do
      {:ok, %{handle: handle}} when is_binary(handle) and handle != "" -> handle
      _ -> nil
    end
  end

  defp decode_payload(payload) when is_map(payload), do: payload

  defp decode_payload(payload) when is_binary(payload) do
    case Jason.decode(payload) do
      {:ok, map} when is_map(map) -> map
      _ -> %{}
    end
  end

  defp decode_payload(_), do: %{}

  defp parse_created_at(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, dt, _offset} -> dt
      _ -> DateTime.utc_now()
    end
  end

  defp parse_created_at(_), do: DateTime.utc_now()
end
