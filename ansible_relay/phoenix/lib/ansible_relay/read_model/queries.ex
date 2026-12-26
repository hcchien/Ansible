defmodule AnsibleRelay.ReadModel.Queries do
  @moduledoc """
  Unified Read Plane queries for Elix Core API (Explore, Home, Board Feed,
  Thread Feed, Search, and Public Board Audit Log).

  Supports V3 transparent ranking (`sort: "chronological" | "human_weighted"`)
  and one-click human filtering (`min_trust_tier: 0 | 1 | 2`).
  """

  import Ecto.Query

  alias AnsibleRelay.Repo
  alias AnsibleRelay.Db.{ForumHostModerationAction, HostedContent, ReadFollowEdge}
  alias AnsibleRelay.ForumHost.{Moderation, PostingGate}

  @relayable_visibilities ~w(public unlisted)
  # A post is a contribution inside a thread, even without parentPostId.
  # Select roots before pagination so replies never displace a discussion.
  @root_types ~w(thread murmur note)

  def content(type, id)
      when type in ~w(thread post comment murmur note context_note profile reaction) do
    case AnsibleRelay.HostedContentStore.get(type, id) do
      %HostedContent{deleted: false, sig_verified: true, visibility: visibility} = row
      when visibility in @relayable_visibilities ->
        [to_item_map(row)] |> apply_moderation_overlay() |> public_board_items() |> List.first()

      _ ->
        nil
    end
  end

  def content(_, _), do: nil

  @doc false
  def visible_content_rows(rows) do
    rows
    |> Enum.filter(fn row ->
      not row.deleted and row.sig_verified and row.visibility in @relayable_visibilities
    end)
    |> AnsibleRelay.LegacyContentMigration.current_items()
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&current_item_map/1)
    |> apply_moderation_overlay()
    |> public_board_items()
  end

  @doc "Global public explore feed."
  def explore(opts \\ []) do
    base =
      from(f in HostedContent,
        where:
          f.deleted == false and f.sig_verified == true and
            f.entity_type in @root_types and
            f.visibility in @relayable_visibilities
      )

    paginate(base, opts)
  end

  @doc "Public board discussions only. Filter before sorting and cursor pagination."
  def guest_home(opts) do
    from(f in HostedContent,
      where: not f.deleted and f.sig_verified and f.visibility == "public",
      where: f.entity_type == "thread" and not is_nil(f.board_id) and f.board_id != ""
    )
    |> paginate(opts)
  end

  @doc "Followed authors and subscribed boards. Never backfill a private feed."
  def home(reader_did, opts \\ []) when is_binary(reader_did) do
    following =
      from(e in ReadFollowEdge,
        where: e.follower_did == ^reader_did,
        select: e.author_did
      )
      |> Repo.all()

    following = Enum.uniq(following ++ Keyword.get(opts, :private_authors, []))
    subscribed = Keyword.get(opts, :subscribed_boards, [])

    boards =
      if subscribed == [] do
        []
      else
        Repo.all(
          from(b in AnsibleRelay.Db.ForumHostBoard,
            where: b.hosted_board_id in ^subscribed,
            select: {b.hosted_board_id, b.board_id}
          )
        )
        |> Enum.flat_map(fn {id, sequence} -> [id, to_string(sequence)] end)
        |> Enum.uniq()
      end

    if following == [] and boards == [] do
      if Keyword.get(opts, :personal_home, false),
        do: %{
          items: [],
          next_cursor: nil,
          has_more: false,
          sort: Keyword.get(opts, :sort, "chronological"),
          min_trust_tier: Keyword.get(opts, :min_trust_tier, 0)
        },
        else: guest_home(opts)
    else
      base =
        from(f in HostedContent,
          where: f.deleted == false and f.sig_verified == true,
          where: f.visibility in ^@relayable_visibilities,
          where: f.entity_type in ^@root_types,
          where: f.author_did in ^following or f.board_id in ^boards
        )

      paginate(base, opts)
    end
  end

  def public_byline(did) do
    from(f in HostedContent,
      where:
        f.author_did == ^did and f.visibility == "public" and
          not f.deleted and f.sig_verified and f.entity_type in ~w(thread post murmur note),
      order_by: [desc: f.sequence],
      limit: 20
    )
    |> Repo.all()
    |> current_item_maps()
    |> apply_moderation_overlay()
    |> public_board_items()
    |> Enum.find_value(fn item ->
      if item.author_did == did and item.visibility == "public" and is_binary(item.author_handle) and
           item.author_handle != "",
         do: item.author_handle
    end)
  end

  @doc "Timeline for a list of author DIDs (`POST /api/v1/timeline`)."
  def for_authors(dids, opts \\ []) when is_list(dids) do
    dids = AnsibleRelay.LegacyFollowTargets.canonical_list(dids)

    if dids == [] do
      %{items: [], next_cursor: nil, has_more: false}
    else
      base =
        from(f in HostedContent,
          where:
            f.deleted == false and f.sig_verified == true and
              f.author_did in ^dids and
              f.entity_type in ^@root_types and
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

    base =
      if Keyword.get(opts, :roots_only, false),
        do: from(f in base, where: f.entity_type in ^@root_types),
        else: base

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
  def search(query, limit \\ 20, opts \\ []) do
    q = String.trim(query || "")
    limit = limit |> min(50) |> max(1)

    if q == "" do
      %{actors: [], posts: []}
    else
      like = "%" <> escape_like(q) <> "%"

      actors = AnsibleRelay.HostedPublicActors.search(%{"q" => q, "limit" => limit}).items

      posts =
        from(f in HostedContent,
          where:
            f.deleted == false and f.sig_verified == true and
              f.visibility in ^@relayable_visibilities and
              f.entity_type in ^@root_types and
              fragment("CAST(? AS TEXT) ILIKE ?", f.payload, ^like),
          order_by: [desc: f.sequence],
          limit: ^limit
        )
        |> Repo.all()
        |> current_item_maps()
        |> apply_moderation_overlay()
        |> maybe_engagement(opts)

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

  # Keep a positive integer cursor for existing JS and Flutter clients.
  # Four 51-bit ranges fit exactly in Number.MAX_SAFE_INTEGER. Range zero
  # holds legacy sequence cursors, ranges 1..3 encode tiers 0..2.
  @cursor_base 2_251_799_813_685_248
  defp weighted_position(cursor) when cursor >= @cursor_base do
    {div(cursor, @cursor_base) - 1, rem(cursor, @cursor_base)}
  end

  defp weighted_position(cursor) do
    case Repo.get(HostedContent, cursor) do
      nil -> nil
      row -> {row.trust_tier, cursor}
    end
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
      cond do
        not is_integer(cursor) or cursor <= 0 ->
          q

        sort != "human_weighted" ->
          from(f in q, where: f.sequence < ^cursor)

        true ->
          case weighted_position(cursor) do
            {tier, sequence} when tier in 0..2 ->
              from(f in q,
                where:
                  f.trust_tier < ^tier or
                    (f.trust_tier == ^tier and f.sequence < ^sequence)
              )

            _ ->
              from(f in q, where: false)
          end
      end

    q =
      case sort do
        "human_weighted" ->
          from(f in q, order_by: [desc: f.trust_tier, desc: f.sequence], limit: ^(limit + 1))

        _ ->
          from(f in q, order_by: [desc: f.sequence], limit: ^(limit + 1))
      end

    q =
      if Keyword.get(opts, :content_only, false),
        do: from(f in q, where: f.entity_type != "reaction"),
        else: q

    rows = Repo.all(q)
    has_more = length(rows) > limit
    visible = Enum.take(rows, limit)

    next_cursor =
      case visible do
        [] ->
          nil

        list when sort == "human_weighted" ->
          last = List.last(list)
          (last.trust_tier + 1) * @cursor_base + last.sequence

        list ->
          List.last(list).sequence
      end

    items =
      visible
      |> current_item_maps()
      |> apply_moderation_overlay()
      |> Enum.filter(&(&1.trust_tier >= min_trust_tier))
      |> maybe_engagement(opts)

    %{
      items: items,
      sort: sort,
      min_trust_tier: min_trust_tier,
      next_cursor: next_cursor,
      has_more: has_more
    }
  end

  # Old clients retain inline counts; new clients explicitly request a light page.
  defp maybe_engagement(items, opts) do
    if Keyword.get(opts, :include_engagement, true),
      do: with_engagement(public_board_items(items), opts),
      else: items |> public_board_items() |> Enum.map(&Map.put(&1, :engagement_loaded, false))
  end

  @doc "Bounded batch of current public target statistics; viewer is a presentation hint only."
  def engagement(targets, opts \\ []) do
    pairs = MapSet.new(Enum.map(targets, &{&1["entity_type"], &1["entity_id"]}))
    ids = Enum.map(targets, & &1["entity_id"])

    items =
      from(f in HostedContent,
        where:
          f.entity_id in ^ids and f.entity_type in ~w(thread post comment murmur note) and
            not f.deleted and f.sig_verified and f.visibility in ^@relayable_visibilities
      )
      |> Repo.all()
      |> Enum.filter(&MapSet.member?(pairs, {&1.entity_type, &1.entity_id}))
      |> apply_moderation_overlay()
      |> public_board_items()
      |> target_engagement(opts)
      |> Enum.map(
        &Map.take(&1, [
          :entity_type,
          :entity_id,
          :comment_count,
          :reaction_count,
          :reaction_counts,
          :my_reaction,
          :engagement_loaded
        ])
      )

    %{items: items}
  end

  defp current_item_maps(rows) do
    rows
    |> AnsibleRelay.LegacyContentMigration.current_items()
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&current_item_map/1)
  end

  # The standalone batch must validate both targets and legacy children.
  # Hydrate their common ancestors and check their histories in one batch.
  defp target_engagement([], _opts), do: []

  defp target_engagement(rows, opts) do
    ids = Enum.uniq(Enum.map(rows, & &1.entity_id))
    {verified, children} = engagement_query(ids, rows)

    verified
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&Map.take(&1, [:entity_type, :entity_id]))
    |> aggregate_engagement(opts, children)
  end

  defp with_engagement([], _opts), do: []

  defp with_engagement(items, opts) do
    ids = Enum.uniq(Enum.map(items, & &1.entity_id))
    {[], children} = engagement_query(ids, [])
    aggregate_engagement(items, opts, children)
  end

  defp aggregate_engagement([], _, _), do: []

  defp aggregate_engagement(items, opts, children) do
    ids = Enum.map(items, & &1.entity_id) |> Enum.uniq()
    viewer = Keyword.get(opts, :viewer_did)

    # Aggregate in SQL. A reply can reference the same target through multiple
    # compatibility fields; DISTINCT inside the lateral relation counts it once.
    replies =
      from(c in children,
        where: c.entity_type in ["post", "comment"],
        inner_lateral_join:
          target in fragment(
            "SELECT DISTINCT unnest(ARRAY[?::text, ?->>'targetId', ?->>'parentPostId', ?->>'parent_post_id']) AS id",
            c.thread_id,
            c.payload,
            c.payload,
            c.payload
          ),
        on: true,
        where: target.id in ^ids,
        group_by: target.id,
        select: {target.id, count(c.entity_id)}
      )
      |> Repo.all()
      |> Map.new()

    latest =
      from(c in children,
        where:
          c.entity_type == "reaction" and
            fragment("?->>'reactionType'", c.payload) in ~w(like thumbsUp happy sad angry),
        distinct: [
          fragment("?->>'targetType'", c.payload),
          fragment("?->>'targetId'", c.payload),
          c.author_did
        ],
        order_by: [
          asc: fragment("?->>'targetType'", c.payload),
          asc: fragment("?->>'targetId'", c.payload),
          asc: c.author_did,
          desc: c.sequence
        ],
        select: %{
          target_type: fragment("?->>'targetType'", c.payload),
          target_id: fragment("?->>'targetId'", c.payload),
          kind: fragment("?->>'reactionType'", c.payload),
          author_did: c.author_did,
          entity_id: c.entity_id,
          publication_id: c.publication_id
        }
      )

    counts =
      from(r in subquery(latest),
        group_by: [r.target_type, r.target_id, r.kind],
        select: {r.target_type, r.target_id, r.kind, count(r.entity_id)}
      )
      |> Repo.all()
      |> Enum.reduce(%{}, fn {type, id, kind, count}, acc ->
        Map.update(acc, {type, id}, %{reaction_kind(kind) => count}, fn kinds ->
          Map.update(kinds, reaction_kind(kind), count, &(&1 + count))
        end)
      end)

    mine =
      if is_binary(viewer) do
        from(r in subquery(latest), where: r.author_did == ^viewer)
        |> Repo.all()
        |> Map.new(
          &{{&1.target_type, &1.target_id},
           %{
             id: &1.entity_id,
             revision: &1.publication_id,
             authorDid: &1.author_did,
             reactionType: reaction_kind(&1.kind)
           }}
        )
      else
        %{}
      end

    Enum.map(items, fn item ->
      key = {item.entity_type, item.entity_id}
      kinds = Map.get(counts, key, %{})

      Map.merge(item, %{
        engagement_loaded: true,
        comment_count: Map.get(replies, item.entity_id, 0),
        reaction_count: kinds |> Map.values() |> Enum.sum(),
        reaction_counts: kinds,
        my_reaction: mine[key]
      })
    end)
  end

  defp engagement_query(ids, targets) do
    base =
      from(c in HostedContent,
        where: not c.deleted and c.sig_verified and c.visibility == "public",
        where: c.entity_type in ["post", "comment", "reaction"],
        where:
          c.thread_id in ^ids or fragment("?->>'targetId'", c.payload) in ^ids or
            fragment("?->>'parentPostId'", c.payload) in ^ids or
            fragment("?->>'parent_post_id'", c.payload) in ^ids
      )

    board_ids =
      from(c in base, distinct: true, select: c.board_id)
      |> Repo.all()
      |> Enum.reject(&is_nil/1)
      |> public_board_ids()
      |> MapSet.to_list()

    removed =
      from(a in ForumHostModerationAction,
        where: a.action == "remove_post_from_board" and not is_nil(a.target_ref),
        select: a.target_ref
      )

    base =
      from(c in base,
        where:
          (is_nil(c.board_id) or c.board_id in ^board_ids) and
            c.entity_id not in subquery(removed)
      )

    legacy =
      dynamic(
        [c],
        c.signature_format == "elix.legacy-op.v1" or
          fragment("jsonb_exists(?, 'legacy_source')", c.signed_document)
      )

    # Only imported rows need their full legacy provenance hydrated; ordinary
    # V3 bodies/signatures never leave PostgreSQL for count calculation.
    imported = Repo.all(from(c in base, where: ^legacy))

    {verified, checked} =
      (targets ++ imported)
      |> AnsibleRelay.LegacyContentMigration.current_items()
      |> Enum.split(length(targets))

    valid_legacy = for c <- checked, not is_nil(c), do: c.publication_id
    allowed = dynamic([c], not (^legacy) or c.publication_id in ^valid_legacy)
    {verified, from(c in base, where: ^allowed)}
  end

  defp reaction_kind("like"), do: "thumbsUp"
  defp reaction_kind(kind) when kind in ["thumbsUp", "happy", "sad", "angry"], do: kind
  defp reaction_kind(_), do: nil

  defp public_board_items(items) do
    allowed = public_board_ids(Enum.map(items, & &1.board_id))
    Enum.filter(items, &MapSet.member?(allowed, &1.board_id))
  end

  defp public_board_ids(ids) do
    boards = PostingGate.get_boards(ids)

    MapSet.new(
      Enum.filter(ids, fn id ->
        id in [nil, ""] or
          match?(
            %{
              content_visibility: "public",
              access_policy: %{"read" => %{"requirement" => "public"}}
            },
            boards[id]
          )
      end)
    )
  end

  defp to_item_map(%HostedContent{} = f) do
    case AnsibleRelay.LegacyContentMigration.current_item(f) do
      nil -> nil
      current -> current_item_map(current)
    end
  end

  defp current_item_map(%HostedContent{} = f) do
    %{
      op_id: f.publication_id,
      publication_id: f.publication_id,
      sequence: f.sequence,
      revision: f.revision,
      signature: f.signature,
      signed_document: f.signed_document,
      signature_format: f.signature_format,
      content_provenance: AnsibleRelay.LegacyContentMigration.provenance(f),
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
    |> Enum.reject(&is_nil/1)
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
