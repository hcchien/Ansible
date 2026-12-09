defmodule AnsibleRelay.ReadModel.Queries do
  @moduledoc """
  Unified Read Plane queries for Elix Core API (Explore, Home, Board Feed,
  Thread Feed, Search, and Public Board Audit Log).

  Supports V3 transparent ranking (`sort: "chronological" | "human_weighted"`)
  and one-click human filtering (`min_trust_tier: 0 | 1 | 2`).
  """

  import Ecto.Query

  alias AnsibleRelay.Repo
  alias AnsibleRelay.Db.{ForumHostModerationAction, HostedAccount, HostedContent, ReadFollowEdge}
  alias AnsibleRelay.ForumHost.{Moderation, PostingGate}

  @relayable_visibilities ~w(public unlisted)
  @explore_types ~w(thread post murmur note)

  def content(type, id)
      when type in ~w(thread post comment murmur note context_note profile reaction) do
    case AnsibleRelay.HostedContentStore.get(type, id) do
      %HostedContent{deleted: false, sig_verified: true, visibility: visibility} = row
      when visibility in @relayable_visibilities ->
        [to_item_map(row)] |> apply_moderation_overlay() |> List.first()

      _ ->
        nil
    end
  end

  def content(_, _), do: nil

  @doc "Global public explore feed."
  def explore(opts \\ []) do
    base =
      from(f in HostedContent,
        where:
          f.deleted == false and f.sig_verified == true and
            f.entity_type in ^@explore_types and
            f.visibility in ^@relayable_visibilities
      )

    paginate(base, opts)
  end

  @doc "Personalized home feed for `reader_did` (falls back to explore when follow graph is empty)."
  def home(reader_did, opts \\ []) when is_binary(reader_did) do
    following =
      from(e in ReadFollowEdge,
        where: e.follower_did == ^reader_did,
        select: e.author_did
      )
      |> Repo.all()

    if following == [] do
      explore(opts)
    else
      for_authors(following, opts)
    end
  end

  @doc "Timeline for a list of author DIDs (`POST /api/v1/timeline`)."
  def for_authors(dids, opts \\ []) when is_list(dids) do
    if dids == [] do
      %{items: [], next_cursor: nil, has_more: false}
    else
      base =
        from(f in HostedContent,
          where:
            f.deleted == false and f.sig_verified == true and
              f.author_did in ^dids and
              f.entity_type in ^AnsibleRelay.HostedContentStore.feed_types() and
              f.visibility in ^@relayable_visibilities
        )

      paginate(base, opts)
    end
  end

  @doc "Public feed for a hosted board (`GET /api/v1/board-feed`)."
  def board_feed(board_id, opts \\ []) when is_binary(board_id) do
    board_ids = resolve_board_ids(board_id)

    base =
      from(f in HostedContent,
        where:
          f.deleted == false and f.sig_verified == true and
            f.board_id in ^board_ids and
            f.entity_type in ^(AnsibleRelay.HostedContentStore.feed_types() ++ ["reaction"]) and
            f.visibility in ^@relayable_visibilities
      )

    paginate(base, opts)
  end

  @doc "Replies/comments under a thread or content entity (`GET /api/v1/thread/:thread_id`)."
  def thread_feed(thread_id, opts \\ []) when is_binary(thread_id) do
    base =
      from(f in HostedContent,
        where:
          f.deleted == false and f.sig_verified == true and
            f.thread_id == ^thread_id and
            f.entity_type in ^(AnsibleRelay.HostedContentStore.feed_types() ++ ["reaction"]) and
            f.visibility in ^@relayable_visibilities
      )

    paginate(base, opts)
  end

  @doc "Unified public search across hosted accounts and public posts (`GET /api/v1/search`)."
  def search(query, limit \\ 20) do
    q = String.trim(query || "")
    limit = limit |> min(50) |> max(1)

    if q == "" do
      %{actors: [], posts: []}
    else
      like = "%" <> escape_like(q) <> "%"

      actors =
        from(a in HostedAccount,
          where: ilike(a.handle, ^like),
          order_by: [desc: a.trust_tier, asc: a.handle],
          limit: ^limit
        )
        |> Repo.all()
        |> Enum.map(fn a ->
          %{
            did: a.did,
            handle: a.handle,
            trust_tier: a.trust_tier,
            reputation_tier: AnsibleRelay.ReputationTier.from_trust_tier(a.trust_tier)
          }
        end)

      posts =
        from(f in HostedContent,
          where:
            f.deleted == false and f.sig_verified == true and
              f.visibility in ^@relayable_visibilities and
              f.entity_type in ^AnsibleRelay.HostedContentStore.feed_types() and
              fragment("CAST(? AS TEXT) ILIKE ?", f.payload, ^like),
          order_by: [desc: f.sequence],
          limit: ^limit
        )
        |> Repo.all()
        |> Enum.map(&to_item_map/1)

      %{actors: actors, posts: posts}
    end
  end

  @doc "Public board moderator Audit Log (`GET /api/v1/boards/:board_id/audit-log`)."
  def board_audit_log(board_id, limit \\ 50) when is_binary(board_id) do
    limit = limit |> min(200) |> max(1)
    board_ids = resolve_board_ids(board_id)

    actions =
      from(a in ForumHostModerationAction,
        where: a.board_id in ^board_ids,
        order_by: [desc: a.inserted_at],
        limit: ^limit
      )
      |> Repo.all()

    %{board_id: board_id, actions: actions}
  end

  defp paginate(base_query, opts) do
    cursor = Keyword.get(opts, :cursor)
    limit = (Keyword.get(opts, :limit) || 50) |> min(200) |> max(1)
    sort = Keyword.get(opts, :sort, "chronological")
    min_trust_tier = Keyword.get(opts, :min_trust_tier, 0)

    q =
      if is_integer(min_trust_tier) and min_trust_tier > 0 do
        from(f in base_query, where: f.trust_tier >= ^min_trust_tier)
      else
        base_query
      end

    q =
      if is_integer(cursor) and cursor > 0 do
        from(f in q, where: f.sequence < ^cursor)
      else
        q
      end

    q =
      case sort do
        "human_weighted" ->
          from(f in q, order_by: [desc: f.trust_tier, desc: f.sequence], limit: ^(limit + 1))

        _ ->
          from(f in q, order_by: [desc: f.sequence], limit: ^(limit + 1))
      end

    rows = Repo.all(q)
    has_more = length(rows) > limit
    visible = Enum.take(rows, limit)

    next_cursor =
      case visible do
        [] -> nil
        list -> List.last(list).sequence
      end

    items =
      visible
      |> Enum.map(&to_item_map/1)
      |> apply_moderation_overlay()

    %{
      items: items,
      sort: sort,
      min_trust_tier: min_trust_tier,
      next_cursor: next_cursor,
      has_more: has_more
    }
  end

  defp to_item_map(%HostedContent{} = f) do
    %{
      op_id: f.publication_id,
      publication_id: f.publication_id,
      sequence: f.sequence,
      revision: f.revision,
      signature: f.signature,
      signed_document: f.signed_document,
      signature_format: f.signature_format,
      public_key_hex: f.public_key_hex,
      key_version: f.key_version,
      log_id: f.sequence,
      entity_type: f.entity_type,
      entity_id: f.entity_id,
      author_did: f.author_did,
      author_handle: f.author_handle,
      board_id: f.board_id,
      thread_id: f.thread_id,
      visibility: f.visibility,
      payload: f.payload,
      reputation_tier: f.reputation_tier,
      trust_tier: f.trust_tier,
      sig_verified: f.sig_verified,
      created_at: DateTime.to_iso8601(f.created_at)
    }
  end

  defp apply_moderation_overlay(items) do
    items
    |> Moderation.overlay_ops()
    |> Enum.reject(&Map.get(&1, :removed, false))
  end

  defp resolve_board_ids(board_id) do
    case PostingGate.get_board(board_id) do
      nil ->
        [board_id]

      board ->
        [board_id, board.hosted_board_id, Integer.to_string(board.board_id)]
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
    end
  end

  defp escape_like(value) do
    value
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end
end
