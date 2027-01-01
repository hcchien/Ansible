defmodule AnsibleRelay.HostedContentStore do
  @moduledoc "Transactional V3 current-state CRUD with signed publication snapshots."
  import Ecto.Query

  alias AnsibleRelay.{
    Repo,
    HostedCustody,
    HostedQualifications,
    HostedContentPolicy,
    ReputationTier
  }

  alias AnsibleRelay.Db.{HostedAccount, HostedContent}
  alias AnsibleRelay.ContentIdempotency
  alias AnsibleRelay.LegacyFollowTargets

  @types ~w(thread post comment murmur note context_note reaction follow profile)
  @feed_types ~w(thread post comment murmur note context_note)
  @reaction_targets ~w(thread post comment murmur note)

  def feed_types, do: @feed_types

  def reply_recipients(content) do
    target = content.thread_id || content.payload["targetId"]
    parent = content.payload["parentPostId"] || content.payload["parent_post_id"]

    if is_binary(target) do
      from(c in HostedContent,
        where: c.deleted == false and c.author_did != ^content.author_did,
        where:
          (c.thread_id == ^target and c.entity_type in ["post", "comment"]) or
            (c.entity_id == ^target and c.entity_type in ^@feed_types),
        select: c.author_did,
        distinct: true
      )
      |> Repo.all()
      |> then(fn dids ->
        case is_binary(parent) && get("post", parent) do
          %{author_did: did, deleted: false} when did != content.author_did ->
            Enum.uniq([did | dids])

          _ ->
            dids
        end
      end)
    else
      []
    end
  end

  def get(type, id, author \\ nil) do
    query(type, id, author) |> Repo.one()
  end

  defp query("follow", id, author) do
    canonical = LegacyFollowTargets.canonical(id)
    targets = LegacyFollowTargets.aliases(canonical)

    from(c in HostedContent,
      where: c.entity_type == "follow" and c.entity_id in ^targets and c.author_did == ^author,
      order_by: [
        desc: fragment("? = ?", c.entity_id, ^canonical),
        desc: c.updated_at,
        desc: c.sequence
      ],
      limit: 1
    )
  end

  defp query(type, id, _),
    do: from(c in HostedContent, where: c.entity_type == ^type and c.entity_id == ^id)

  # idempotency is nil (unchanged behaviour) or
  # %{key: key, status: success_status, body: receipt_fun} for POST /api/v3/content
  # requests carrying an Idempotency-Key. A replay returns
  # {:ok, {:idempotency_replay, status, body}}.
  def write(conn, account, params, idempotency \\ nil) do
    type = params["entity_type"]
    action = params["action"] || "insert"
    # Fingerprint first: it must see the client entity_id, before a random one is assigned.
    idempotency =
      if idempotency, do: Map.put(idempotency, :hash, ContentIdempotency.fingerprint(params))

    id = params["entity_id"] || if(action == "insert", do: "e_" <> Ecto.UUID.generate())

    with :ok <- enum(type, @types, "entity_type"),
         :ok <- enum(action, ~w(insert update delete), "action"),
         true <- is_binary(id) and byte_size(id) in 1..255,
         {:ok, payload} <- payload(params["payload"] || %{}),
         {:ok, payload} <- normalize_keys(payload) do
      result =
        Repo.transaction(fn ->
          if type == "follow", do: Repo.query!("LOCK TABLE legacy_account_mappings IN SHARE MODE")
          id = if type == "follow", do: LegacyFollowTargets.canonical(id), else: id
          # Lock the account as well as the entity: a qualification invalidation
          # cannot commit between the authorization decision and this write.
          current =
            Repo.one(from(a in HostedAccount, where: a.id == ^account.id, lock: "FOR SHARE"))

          if is_nil(current), do: Repo.rollback(:not_found)
          account = HostedQualifications.effective(current)

          case idempotency &&
                 ContentIdempotency.begin(account.id, idempotency.key, idempotency.hash) do
            {:replay, status, body} ->
              {:idempotency_replay, status, body}

            {:error, reason} ->
              Repo.rollback(reason)

            _new_or_disabled ->
              write_locked(account, type, id, action, payload, params, conn, idempotency)
          end
        end)

      idempotency_result(result, type, action)
    else
      false -> {:error, :invalid_entity_id}
      error -> error
    end
  end

  defp idempotency_result({:ok, {:idempotency_replay, _, _} = replay}, _type, _action),
    do: {:ok, replay}

  defp idempotency_result(result, type, action) do
    case result do
      {:ok, row} ->
        AnsibleRelay.Metrics.inc("elix_hosted_content_writes_total", %{
          entity_type: type,
          action: action
        })

        {:ok, row}

      {:error, reason} when is_tuple(reason) ->
        List.to_tuple([:error | Tuple.to_list(reason)])

      error ->
        error
    end
  end

  defp write_locked(account, type, id, action, payload, params, conn, idempotency) do
    lock_key = if type == "follow", do: "follow:#{account.did}:#{id}", else: "#{type}:#{id}"
    lock(lock_key)
    row = query(type, id, account.did) |> lock("FOR UPDATE") |> Repo.one()

    with :ok <- ownership(row, account.did, action),
         :ok <- expected_revision(row, params["expected_revision"]),
         merged <- merge_payload(row, payload, action),
         {:ok, normalized} <- normalize_context(type, id, account.did, merged, action),
         :ok <-
           HostedContentPolicy.authorize(
             conn,
             account,
             type,
             id,
             action,
             normalized,
             :content
           ),
         :ok <- reaction_unique(type, id, account.did, normalized, action),
         {:ok, saved} <- save(row, account, type, id, action, normalized) do
      update_follow(saved)

      if action == "delete",
        do: ContentIdempotency.purge_deleted(saved.entity_type, saved.entity_id)

      if idempotency && action == "insert" do
        ContentIdempotency.record(
          account.id,
          idempotency.key,
          idempotency.hash,
          idempotency.status,
          idempotency.body.(saved),
          saved
        )
      end

      saved
    else
      {:error, reason} -> Repo.rollback(reason)
      {:error, a, b} -> Repo.rollback({a, b})
      {:error, a, b, c} -> Repo.rollback({a, b, c})
    end
  end

  defp lock(key) do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
      "hosted-content:" <> key
    ])
  end

  defp ownership(nil, _, "insert"), do: :ok
  defp ownership(nil, _, _), do: {:error, :original_content_not_found}

  defp ownership(%{author_did: owner}, did, _) when owner != did,
    do: {:error, :not_original_author}

  defp ownership(%{entity_type: "follow", deleted: true}, _, "insert"), do: :ok

  defp ownership(_, _, "insert"), do: {:error, :entity_exists}
  defp ownership(%{deleted: true}, _, "update"), do: {:error, :content_deleted}
  defp ownership(_, _, _), do: :ok

  defp expected_revision(_, nil), do: :ok
  defp expected_revision(%{revision: rev}, rev), do: :ok
  defp expected_revision(%{publication_id: id}, id), do: :ok
  defp expected_revision(_, _), do: {:error, :revision_conflict}

  defp merge_payload(nil, payload, _), do: payload
  defp merge_payload(row, _, "delete"), do: row.payload
  defp merge_payload(row, payload, _), do: Map.merge(row.payload, payload)

  defp normalize_context(_, _, _, payload, "delete"), do: {:ok, payload}

  defp normalize_context("reaction", _, _, payload, _) do
    type = payload["targetType"]
    id = payload["targetId"]
    target = if type in @reaction_targets and is_binary(id), do: get(type, id)

    case target do
      %HostedContent{deleted: false} = target ->
        {:ok,
         payload
         |> Map.put("boardId", target.board_id)
         |> Map.put(
           "threadId",
           if(type in ["thread", "note", "murmur"], do: id, else: target.thread_id)
         )}

      _ ->
        {:error, :invalid_reaction_target}
    end
  end

  defp normalize_context("profile", id, did, payload, _) do
    if id == did, do: {:ok, payload}, else: {:error, :profile_owner_mismatch}
  end

  defp normalize_context("follow", id, _, payload, _) do
    target = LegacyFollowTargets.canonical(payload["targetDid"] || payload["target_did"] || id)

    if target == id and String.starts_with?(id, "did:"),
      do: {:ok, Map.put(payload, "targetDid", id)},
      else: {:error, :invalid_follow_target}
  end

  defp normalize_context(type, _, _, payload, _) when type in ["post", "comment"] do
    thread_id = payload["threadId"] || payload["thread_id"]

    case thread_id && reply_parent(thread_id) do
      nil when is_nil(thread_id) ->
        {:ok, payload}

      %HostedContent{deleted: false} = parent ->
        # A reply cannot claim a different board than its parent thread.
        supplied = payload["boardId"] || payload["board_id"]

        if supplied && parent.board_id && not same_board?(supplied, parent.board_id) do
          {:error, :thread_board_mismatch}
        else
          {:ok, payload |> Map.put("boardId", parent.board_id) |> Map.put("threadId", thread_id)}
        end

      _ ->
        {:error, :thread_not_found}
    end
  end

  defp normalize_context(_, _, _, payload, _), do: {:ok, payload}

  defp reply_parent(id) do
    # Preserve existing thread identity (including deleted threads). Personal
    # notes and murmurs are also discussion roots, using the same thread feed.
    get("thread", id) ||
      case Repo.all(
             from(c in HostedContent,
               where: c.entity_id == ^id and c.entity_type in ["note", "murmur"],
               limit: 2
             )
           ) do
        [parent] -> parent
        _ -> nil
      end
  end

  defp same_board?(a, a), do: true

  defp same_board?(a, b) do
    alias AnsibleRelay.ForumHost.PostingGate

    case {PostingGate.get_board(a), PostingGate.get_board(b)} do
      {%{board_id: id}, %{board_id: id}} -> true
      _ -> false
    end
  end

  defp reaction_unique("reaction", id, did, payload, action) when action != "delete" do
    target_type = payload["targetType"]
    target_id = payload["targetId"]

    with true <- target_type in @reaction_targets and is_binary(target_id),
         %HostedContent{deleted: false} <- get(target_type, target_id) do
      lock("reaction:#{did}:#{target_type}:#{target_id}")

      duplicate =
        Repo.exists?(
          from(c in HostedContent,
            where:
              c.entity_type == "reaction" and c.author_did == ^did and c.deleted == false and
                c.entity_id != ^id,
            where:
              fragment(
                "?->>'targetType' = ? AND ?->>'targetId' = ?",
                c.payload,
                ^target_type,
                c.payload,
                ^target_id
              )
          )
        )

      if duplicate, do: {:error, :active_reaction_exists}, else: :ok
    else
      _ -> {:error, :invalid_reaction_target}
    end
  end

  defp reaction_unique(_, _, _, _, _), do: :ok

  defp save(row, account, type, id, action, payload) do
    now = DateTime.utc_now()
    revision = if row, do: row.revision + 1, else: 1
    publication_id = "pub_" <> Ecto.UUID.generate()
    deleted = action == "delete"
    body = if deleted, do: %{}, else: payload
    created_at = if row, do: row.created_at, else: now

    document = %{
      "type" => "elix.publication.v1",
      "publication_id" => publication_id,
      "author_did" => account.did,
      "entity_type" => type,
      "entity_id" => id,
      "revision" => revision,
      "deleted" => deleted,
      "payload" => body,
      "created_at" => DateTime.to_iso8601(created_at),
      "published_at" => DateTime.to_iso8601(now),
      "key_version" => account.key_version,
      "custody_class" => account.custody_class
    }

    with {:ok, signature} <- HostedCustody.sign_publication(account, document),
         {:ok, key} <- Base.decode16(account.public_key_hex, case: :mixed),
         {:ok, sig} <- Base.decode16(signature, case: :mixed),
         true <-
           :crypto.verify(:eddsa, :none, HostedCustody.canonical_publication(document), sig, [
             key,
             :ed25519
           ]) do
      attrs = %{
        publication_id: publication_id,
        entity_type: type,
        entity_id: id,
        author_did: account.did,
        author_handle: account.handle,
        board_id: payload["boardId"] || payload["board_id"],
        thread_id: payload["threadId"] || payload["thread_id"],
        payload: body,
        visibility: payload["visibility"] || "public",
        deleted: deleted,
        revision: revision,
        trust_tier: account.trust_tier,
        reputation_tier: ReputationTier.from_trust_tier(account.trust_tier),
        sig_verified: true,
        signature: signature,
        signed_document: document,
        signature_format: "elix.publication.v1",
        public_key_hex: account.public_key_hex,
        key_version: account.key_version,
        created_at: created_at
      }

      (row || %HostedContent{}) |> HostedContent.changeset(attrs) |> Repo.insert_or_update()
    else
      false -> {:error, :hosted_signing_verification_failed}
      error -> error
    end
  end

  defp update_follow(%{entity_type: "follow"} = row) do
    LegacyFollowTargets.project(row.author_did, row.entity_id, row.deleted, row.created_at)
  end

  defp update_follow(_), do: :ok

  def sync_author_tier(did, tier) do
    from(c in HostedContent, where: c.author_did == ^did)
    |> Repo.update_all(
      set: [trust_tier: tier, reputation_tier: ReputationTier.from_trust_tier(tier)]
    )

    :ok
  end

  def receipt(row) do
    %{
      accepted: true,
      publication_id: row.publication_id,
      sequence: row.sequence,
      entity_type: row.entity_type,
      entity_id: row.entity_id,
      author_did: row.author_did,
      revision: row.revision,
      deleted: row.deleted,
      custody_class: "hosted_custody",
      signature: row.signature,
      signed_document: row.signed_document,
      signature_format: row.signature_format,
      public_key_hex: row.public_key_hex,
      key_version: row.key_version
    }
  end

  defp enum(value, valid, field),
    do: if(value in valid, do: :ok, else: {:error, :invalid_enum, field, valid})

  defp payload(map) when is_map(map), do: {:ok, map}

  defp payload(value) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _ -> {:error, :invalid_payload}
    end
  end

  defp payload(_), do: {:error, :invalid_payload}

  defp normalize_keys(payload) do
    Enum.reduce_while(
      [{"boardId", "board_id"}, {"threadId", "thread_id"}, {"targetDid", "target_did"}],
      {:ok, payload},
      fn {canonical, alias_key}, {:ok, map} ->
        value = if Map.has_key?(map, canonical), do: map[canonical], else: map[alias_key]

        cond do
          Map.has_key?(map, canonical) and Map.has_key?(map, alias_key) and
              map[canonical] != map[alias_key] ->
            {:halt, {:error, :invalid_content_context}}

          not is_nil(value) and (not is_binary(value) or byte_size(value) not in 1..255) ->
            {:halt, {:error, :invalid_content_context}}

          Map.has_key?(map, alias_key) ->
            {:cont, {:ok, map |> Map.delete(alias_key) |> Map.put(canonical, value)}}

          true ->
            {:cont, {:ok, map}}
        end
      end
    )
  end
end
