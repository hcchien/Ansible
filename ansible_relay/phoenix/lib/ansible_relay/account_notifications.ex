defmodule AnsibleRelay.AccountNotifications do
  @moduledoc "Session-scoped notification projection. No read state or notification bodies are stored."
  import Ecto.Query
  alias AnsibleRelay.{Repo, LegacyFollowTargets}
  alias AnsibleRelay.Db.HostedContent
  alias AnsibleRelay.ReadModel.Queries

  @read_cache {__MODULE__, :request_reads}

  def sources(did),
    do: cached({:sources, did}, fn -> LegacyFollowTargets.aliases(did) -- [did] end)

  def reaction_recipient(row) do
    if public?(row, MapSet.new()) do
      case find_public(row.payload["targetId"]) do
        nil -> nil
        target -> target.author_did
      end
    end
  end

  def list(did, params \\ %{}) do
    with_read_cache(fn -> list_page(did, params) end)
  end

  defp list_page(did, params) do
    with {:ok, at, key} <- cursor(params["cursor"]) do
      dids = [did | sources(did)]
      limit = 50
      # Paginate the underlying candidates, even when current visibility removes
      # a whole page. No offset drift or unbounded scan of another user's data.
      rows =
        Repo.query!(
          """
          WITH owned AS MATERIALIZED (
            SELECT entity_id, entity_type, thread_id, created_at
            FROM hosted_contents WHERE author_did=ANY($1) AND NOT deleted
          ), participation AS (
            SELECT thread_id, MIN(created_at) AS first_at FROM owned
            WHERE entity_type IN ('post','comment') GROUP BY thread_id
          )
          SELECT kind, id, created_at, event_key FROM (
            SELECT 'content' AS kind, c.sequence::text AS id, c.created_at,
                   'c:' || c.sequence::text AS event_key
            FROM hosted_contents c
            WHERE NOT c.deleted AND c.sig_verified AND c.visibility='public'
              AND c.entity_type IN ('post','comment','reaction')
              AND NOT(c.author_did=ANY($1))
              AND (
                COALESCE(c.payload->'mentionDids',c.payload->'mention_dids','[]'::jsonb) ?| $1
                OR c.thread_id IN (SELECT entity_id FROM owned)
                OR c.payload->>'targetId' IN (SELECT entity_id FROM owned)
                OR c.payload->>'parentPostId' IN (SELECT entity_id FROM owned)
                OR c.payload->>'parent_post_id' IN (SELECT entity_id FROM owned)
                OR (c.entity_type IN ('post','comment') AND EXISTS (
                  SELECT 1 FROM participation p
                  WHERE p.thread_id=c.thread_id AND p.first_at<c.created_at))
              )
            UNION ALL
            SELECT 'follow', e.follower_did, e.created_at, 'f:' || e.follower_did
            FROM read_follow_edges e WHERE e.author_did=$2 AND NOT(e.follower_did=ANY($1))
          ) events
          WHERE ($3::timestamp IS NULL OR (created_at,event_key)<($3::timestamp,$4::text))
          ORDER BY created_at DESC, event_key DESC LIMIT $5
          """,
          [dids, did, at, key, limit + 1]
        ).rows

      page = Enum.take(rows, limit)
      preload_content(page)
      items = Enum.flat_map(page, &project(&1, dids)) |> Enum.uniq_by(& &1.id)
      next = if length(rows) > limit, do: encode_cursor(List.last(page)), else: nil

      {:ok,
       %{
         account_did: did,
         source_dids: sources(did),
         items: items,
         next_cursor: next,
         has_more: not is_nil(next)
       }}
    end
  end

  defp project(["follow", actor, created, _], _dids) do
    canonical = canonical(actor)
    account = AnsibleRelay.HostedQualifications.current(canonical)

    [
      %{
        id: "follower:" <> canonical,
        type: "new_follower",
        actorDid: canonical,
        actorHandle: account && account.handle,
        createdAt: iso(created),
        readAliases: Enum.map(LegacyFollowTargets.aliases(canonical), &("follower:" <> &1)),
        targetType: "profile",
        targetId: canonical,
        boardId: nil,
        threadId: nil
      }
    ]
  end

  defp project(["content", sequence, _, _], dids) do
    row =
      cached({:sequence, sequence}, fn -> Repo.get(HostedContent, String.to_integer(sequence)) end)

    if row && public?(row, MapSet.new()) do
      parent_id = row.payload["parentPostId"] || row.payload["parent_post_id"]
      root_id = row.thread_id || row.payload["targetId"]
      parent = find_public(parent_id)
      root = find_public(root_id)

      target =
        if row.entity_type == "reaction", do: find_public(row.payload["targetId"]), else: root

      mentions = row.payload["mentionDids"] || row.payload["mention_dids"] || []
      mentioned = is_list(mentions) and Enum.any?(Enum.take(mentions, 10), &(&1 in dids))

      type =
        cond do
          row.entity_type == "reaction" ->
            if target && target.author_did in dids, do: "reaction"

          mentioned ->
            "mention"

          parent && parent.author_did in dids ->
            "reply_to_post"

          (root && root.author_did in dids) || participated?(root_id, dids, row.created_at) ->
            "reply_to_thread"

          true ->
            nil
        end

      if type && target do
        prefix = if type in ~w(reply_to_post reply_to_thread), do: "reply", else: type

        navigation =
          if target.entity_type in ~w(post comment),
            do: find_public(target.thread_id || target.payload["targetId"]) || target,
            else: target

        [
          %{
            id: prefix <> ":" <> row.entity_id,
            type: type,
            actorDid: canonical(row.author_did),
            actorHandle: row.author_handle,
            createdAt: DateTime.to_iso8601(row.created_at),
            readAliases:
              if(type == "reaction",
                do: [],
                else: ["reply:" <> row.entity_id, "mention:" <> row.entity_id]
              ),
            targetType: navigation.entity_type,
            targetId: navigation.entity_id,
            boardId: navigation.board_id,
            threadId: navigation.thread_id || navigation.entity_id
          }
        ]
      else
        []
      end
    else
      []
    end
  end

  defp find_public(id) when is_binary(id) do
    case content_rows(id) do
      [row] -> if public?(row, MapSet.new()), do: row
      _ -> nil
    end
  end

  defp find_public(_), do: nil

  defp public?(row, seen) do
    key = {row.entity_type, row.entity_id}

    if MapSet.size(seen) >= 6 or MapSet.member?(seen, key) do
      false
    else
      seen = MapSet.put(seen, key)

      board_ok =
        if row.board_id do
          case cached({:board, row.board_id}, fn ->
                 AnsibleRelay.ForumHost.PostingGate.get_board(row.board_id)
               end) do
            %{
              content_visibility: "public",
              access_policy: %{"read" => %{"requirement" => "public"}}
            } ->
              true

            _ ->
              false
          end
        else
          true
        end

      parent_id =
        if row.entity_type in ~w(post comment reaction),
          do: row.payload["targetId"] || row.thread_id

      parent_ok =
        if is_binary(parent_id) and parent_id != row.entity_id do
          case content_rows(parent_id) do
            [parent] -> public?(parent, seen)
            _ -> false
          end
        else
          row.entity_type not in ~w(post comment reaction)
        end

      reply_parent_id = row.payload["parentPostId"] || row.payload["parent_post_id"]

      reply_parent_ok =
        if is_binary(reply_parent_id) do
          case content_rows(reply_parent_id)
               |> Enum.filter(&(&1.entity_type in ~w(post comment))) do
            [parent] -> public?(parent, seen)
            _ -> false
          end
        else
          true
        end

      not row.deleted and row.visibility == "public" and row.sig_verified and board_ok and
        parent_ok and reply_parent_ok and
        row.payload["encrypted"] != true and not Map.has_key?(row.payload, "ciphertext") and
        not is_nil(
          cached({:visible_content, row.entity_type, row.entity_id}, fn ->
            Queries.content(row.entity_type, row.entity_id)
          end)
        )
    end
  end

  defp canonical(did), do: cached({:canonical, did}, fn -> LegacyFollowTargets.canonical(did) end)

  defp preload_content(page) do
    sequences = for ["content", sequence, _, _] <- page, do: String.to_integer(sequence)

    unless sequences == [] do
      rows = Repo.all(from(c in HostedContent, where: c.sequence in ^sequences))
      for row <- rows, do: remember({:sequence, to_string(row.sequence)}, row)
      graph = load_content_graph(rows, MapSet.new(Enum.map(rows, & &1.entity_id)), 6)

      visible =
        Queries.visible_content_rows(graph) |> Map.new(&{{&1.entity_type, &1.entity_id}, &1})

      for row <- graph do
        remember(
          {:visible_content, row.entity_type, row.entity_id},
          visible[{row.entity_type, row.entity_id}]
        )
      end
    end
  end

  defp load_content_graph(rows, _seen, 0), do: rows

  defp load_content_graph(rows, seen, depth) do
    for {id, grouped} <- Enum.group_by(rows, & &1.entity_id),
        do:
          remember(
            {:content_rows, id},
            Enum.filter(grouped, &(&1.entity_type in ~w(thread post comment murmur note)))
          )

    ids =
      rows
      |> Enum.flat_map(fn row ->
        [
          row.thread_id,
          row.payload["targetId"],
          row.payload["parentPostId"],
          row.payload["parent_post_id"]
        ]
      end)
      |> Enum.filter(&(is_binary(&1) and not MapSet.member?(seen, &1)))
      |> Enum.uniq()

    if ids == [] do
      rows
    else
      parents =
        Repo.all(
          from(c in HostedContent,
            where: c.entity_id in ^ids and c.entity_type in ~w(thread post comment murmur note)
          )
        )

      for id <- ids,
          do: remember({:content_rows, id}, Enum.filter(parents, &(&1.entity_id == id)))

      load_content_graph(rows ++ parents, Enum.reduce(ids, seen, &MapSet.put(&2, &1)), depth - 1)
    end
  end

  defp remember(key, value) do
    Process.put(@read_cache, Map.put(Process.get(@read_cache), key, value))
  end

  defp participated?(nil, _, _), do: false

  defp participated?(root_id, dids, created_at) do
    cached({:participants, root_id, dids}, fn ->
      Repo.all(
        from(c in HostedContent,
          where:
            c.author_did in ^dids and c.thread_id == ^root_id and
              c.entity_type in ~w(post comment)
        )
      )
    end)
    |> Enum.any?(fn own ->
      DateTime.compare(own.created_at, created_at) == :lt and public?(own, MapSet.new())
    end)
  end

  defp content_rows(id) do
    cached({:content_rows, id}, fn ->
      Repo.all(
        from(c in HostedContent,
          where: c.entity_id == ^id and c.entity_type in ~w(thread post comment murmur note)
        )
      )
    end)
  end

  # Only reuse reads inside one projection call. Never retain visibility,
  # moderation or signature decisions between requests (including failures).
  defp with_read_cache(fun) do
    previous = Process.put(@read_cache, %{})

    try do
      fun.()
    after
      if is_nil(previous),
        do: Process.delete(@read_cache),
        else: Process.put(@read_cache, previous)
    end
  end

  defp cached(key, load) do
    case Process.get(@read_cache) do
      nil ->
        load.()

      cache ->
        case Map.fetch(cache, key) do
          {:ok, value} ->
            value

          :error ->
            value = load.()
            # A nested lookup may have populated additional entries.
            Process.put(@read_cache, Map.put(Process.get(@read_cache), key, value))
            value
        end
    end
  end

  defp cursor(nil), do: {:ok, nil, ""}

  defp cursor(value) when is_binary(value) and byte_size(value) < 2048 do
    with {:ok, json} <- Base.url_decode64(value, padding: false),
         {:ok, %{"at" => at, "key" => key}} when is_binary(key) and is_binary(at) <-
           Jason.decode(json),
         {:ok, date, _} <- DateTime.from_iso8601(at) do
      {:ok, DateTime.to_naive(date), key}
    else
      _ -> {:error, :invalid_cursor}
    end
  end

  defp cursor(_), do: {:error, :invalid_cursor}

  defp encode_cursor([_, _, at, key]),
    do: Jason.encode!(%{at: iso(at), key: key}) |> Base.url_encode64(padding: false)

  defp iso(%NaiveDateTime{} = at),
    do: at |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_iso8601()

  defp iso(%DateTime{} = at), do: DateTime.to_iso8601(at)
end
