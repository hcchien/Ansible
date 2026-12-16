defmodule AnsibleRelay.LegacyContentMigration do
  @moduledoc """
  Explicit adoption of already-public legacy publications into V3 current reads.
  Account linking is a separate explicit operator action; source ops stay intact.
  The signature covers the original operation, not the derived merged payload.
  """
  import Ecto.Query

  alias AnsibleRelay.{
    Repo,
    PublicReads,
    ReputationTier,
    SigVerifier,
    HostedCustody,
    HostedQualifications
  }

  alias AnsibleRelay.Db.{
    HostedContent,
    HostedAccount,
    PublicReadItem,
    Op,
    VerifiedDid,
    DidAccount,
    IdentityAnchor
  }

  @format "elix.legacy-op.v1"
  @types ~w(thread post murmur note comment)
  @max_rows 10_000

  def signature_format, do: @format

  @doc false
  def data_mapping_attributes(row), do: attributes(row)

  @doc false
  def data_mapping_link!(row, target, consent), do: link_item!(row, target, consent)

  @doc false
  def data_mapping_handle(did), do: author_handle(did)

  @doc false
  def verify_mapping_op(op) do
    key =
      Enum.find(author_keys(op.author_did), fn {algorithm, key} ->
        SigVerifier.verify_identity(
          algorithm,
          key,
          HostedCustody.canonical_op_signing_payload(document(op)),
          op.signature
        )
      end)

    evidence =
      AnsibleRelay.Web.Controllers.OpsController.public_evidence(%{
        op_id: op.op_id,
        author_did: op.author_did,
        entity_type: op.entity_type,
        entity_id: op.entity_id,
        op_type: op.op_type,
        payload: op.payload,
        signature: op.signature,
        schema_version: op.schema_version,
        received_at: op.received_at && DateTime.to_iso8601(op.received_at)
      })

    if key && PublicReads.mapping_authority_valid?(evidence),
      do: {:ok, elem(key, 1)},
      else: {:error, :invalid_source_proof}
  end

  def run(opts \\ []) do
    apply? = Keyword.get(opts, :apply, false)
    expected = Keyword.get(opts, :expected_fingerprint)

    Repo.transaction(
      fn ->
        # No legacy or hosted writer can race the snapshot and insertion. Keep
        # this bounded and fail rather than holding a long production lock.
        Repo.query!("SET LOCAL lock_timeout = '5s'")
        Repo.query!("SET LOCAL statement_timeout = '60s'")
        Repo.query!("LOCK TABLE ops IN SHARE MODE")
        Repo.query!("LOCK TABLE hosted_contents IN SHARE ROW EXCLUSIVE MODE")
        Repo.query!("LOCK TABLE forum_host_boards IN SHARE MODE")

        rows =
          Repo.all(
            from(r in PublicReadItem,
              where: r.entity_type in ^@types,
              order_by: r.log_id,
              limit: ^(@max_rows + 1)
            )
          )

        if length(rows) > @max_rows, do: Repo.rollback(:legacy_scan_limit_exceeded)

        {candidates, skipped} =
          Enum.reduce(rows, {[], %{}}, fn row, {items, counts} ->
            cond do
              Repo.exists?(
                from(c in HostedContent,
                  where: c.entity_type == ^row.entity_type and c.entity_id == ^row.entity_id
                )
              ) ->
                {items, increment(counts, :already_present)}

              row.op_type == "delete" ->
                {items, increment(counts, :deleted)}

              true ->
                case attributes(row) do
                  {:ok, attrs} -> {[attrs | items], counts}
                  {:error, reason} -> {items, increment(counts, reason)}
                end
            end
          end)

        # Historical items retain relative publication order. New publications
        # remain on the ordinary V3 path after this transaction commits.
        candidates =
          Enum.sort_by(
            candidates,
            &{DateTime.to_unix(&1.created_at, :microsecond), &1.publication_id}
          )

        fingerprint =
          :crypto.hash(:sha256, :erlang.term_to_binary(candidates)) |> Base.encode16(case: :lower)

        if apply? and expected != fingerprint, do: Repo.rollback(:dry_run_fingerprint_mismatch)

        if apply? do
          Enum.each(candidates, fn attrs ->
            %HostedContent{} |> HostedContent.changeset(attrs) |> Repo.insert!()
          end)
        end

        %{
          mode: if(apply?, do: "apply", else: "dry_run"),
          scanned: length(rows),
          eligible: length(candidates),
          inserted: if(apply?, do: length(candidates), else: 0),
          by_type: Enum.frequencies_by(candidates, & &1.entity_type),
          by_board: Enum.frequencies_by(candidates, &(&1.board_id || "standalone")),
          skipped: skipped,
          fingerprint: fingerprint
        }
      end,
      timeout: 120_000
    )
  end

  @link_type "elix.legacy-account-link.v1"

  @doc "Operator-only, user-requested ownership link of exact legacy DIDs."
  def link_account(opts) do
    sources = Keyword.fetch!(opts, :source_dids) |> Enum.uniq() |> Enum.sort()
    source_handle = Keyword.fetch!(opts, :source_handle)
    target_did = Keyword.fetch!(opts, :target_did)
    target_handle = Keyword.fetch!(opts, :target_handle)
    consent = Keyword.fetch!(opts, :consent_ref)
    apply? = Keyword.get(opts, :apply, false)

    Repo.transaction(
      fn ->
        Repo.query!("SET LOCAL lock_timeout = '5s'")
        Repo.query!("SET LOCAL statement_timeout = '60s'")
        Repo.query!("LOCK TABLE ops IN SHARE MODE")
        Repo.query!("LOCK TABLE hosted_contents IN SHARE ROW EXCLUSIVE MODE")
        Repo.query!("LOCK TABLE forum_host_boards IN SHARE MODE")

        target =
          Repo.one(
            from(a in HostedAccount,
              where: a.did == ^target_did and a.handle == ^target_handle,
              lock: "FOR SHARE"
            )
          )

        unless match?(%HostedAccount{custody_class: "hosted_custody"}, target),
          do: Repo.rollback(:target_account_mismatch)

        unless sources != [] and Enum.all?(sources, &(is_binary(&1) and &1 != target_did)) and
                 is_binary(source_handle) and source_handle != "" and
                 Enum.all?(sources, &(author_handle(&1) == source_handle)),
               do: Repo.rollback(:source_account_mismatch)

        unless is_binary(consent) and byte_size(consent) in 1..200,
          do: Repo.rollback(:consent_reference_required)

        target = HostedQualifications.effective(target)

        rows =
          Repo.all(
            from(c in HostedContent,
              where: c.author_did in ^sources and c.entity_type in ^@types,
              order_by: c.sequence,
              limit: ^(@max_rows + 1)
            )
          )

        if length(rows) > @max_rows, do: Repo.rollback(:legacy_scan_limit_exceeded)

        {candidates, skipped} =
          Enum.split_with(rows, fn row ->
            row.signature_format == @format and row.author_handle == source_handle and
              not row.deleted and row.visibility == "public" and current_item(row) != nil
          end)

        fingerprint =
          :crypto.hash(
            :sha256,
            :erlang.term_to_binary(
              {sources, source_handle, target_did, target_handle, consent,
               Map.take(target, [:public_key_hex, :key_version, :trust_tier]), candidates}
            )
          )
          |> Base.encode16(case: :lower)

        if apply? and Keyword.get(opts, :expected_fingerprint) != fingerprint,
          do: Repo.rollback(:dry_run_fingerprint_mismatch)

        already =
          Repo.aggregate(
            from(c in HostedContent,
              where:
                c.author_did == ^target_did and
                  fragment("?->'legacy_source'->>'author_did'", c.signed_document) in ^sources
            ),
            :count
          )

        if apply?, do: Enum.each(candidates, &link_item!(&1, target, consent))

        %{
          mode: if(apply?, do: "apply", else: "dry_run"),
          source_dids: sources,
          source_handle: source_handle,
          target_did: target_did,
          target_handle: target_handle,
          eligible: length(candidates),
          linked: if(apply?, do: length(candidates), else: 0),
          skipped: length(skipped),
          already_linked: already,
          by_type: Enum.frequencies_by(candidates, & &1.entity_type),
          fingerprint: fingerprint
        }
      end,
      timeout: 120_000
    )
  end

  defp link_item!(row, target, consent) do
    source = %{
      "type" => @link_type,
      "reason" => "user_requested_account_link",
      "consent_ref" => consent,
      "author_did" => row.author_did,
      "author_handle" => row.author_handle,
      "publication_id" => row.publication_id,
      "signed_document" => row.signed_document,
      "signature" => row.signature,
      "signature_format" => row.signature_format,
      "public_key_hex" => row.public_key_hex
    }

    document = %{
      "type" => "elix.publication.v1",
      "publication_id" => "pub_" <> Ecto.UUID.generate(),
      "author_did" => target.did,
      "entity_type" => row.entity_type,
      "entity_id" => row.entity_id,
      "revision" => row.revision + 1,
      "deleted" => false,
      "payload" => row.payload,
      "created_at" => DateTime.to_iso8601(row.created_at),
      "published_at" => DateTime.to_iso8601(DateTime.utc_now()),
      "key_version" => target.key_version,
      "custody_class" => target.custody_class,
      "legacy_source" => source
    }

    case HostedCustody.sign_publication(target, document) do
      {:ok, signature} ->
        unless SigVerifier.verify_identity(
                 "ed25519",
                 target.public_key_hex,
                 HostedCustody.canonical_publication(document),
                 signature
               ),
               do: Repo.rollback(:hosted_signing_verification_failed)

        row
        |> HostedContent.changeset(%{
          publication_id: document["publication_id"],
          revision: document["revision"],
          author_did: target.did,
          author_handle: target.handle,
          trust_tier: target.trust_tier,
          reputation_tier: ReputationTier.from_trust_tier(target.trust_tier),
          signed_document: document,
          signature: signature,
          signature_format: "elix.publication.v1",
          public_key_hex: target.public_key_hex,
          key_version: target.key_version,
          sig_verified: true
        })
        |> Repo.update!()

      {:error, reason} ->
        Repo.rollback(reason)
    end
  end

  def provenance(%HostedContent{signature_format: @format}), do: "legacy_derived_payload"

  def provenance(%HostedContent{signed_document: %{"legacy_source" => _}}),
    do: "legacy_linked_publication"

  def provenance(_), do: "signed_current_publication"

  # Only this legacy format depends on the isolated old read boundary. A
  # subsequent source edit is hidden until an explicit reconciliation; it must
  # never leave a stale public copy of deleted/private/restricted content.
  def current_item(row), do: current_items([row]) |> List.first()

  # Request-local batches only: never cache visibility, source revisions or
  # qualifications across requests. Signature/ownership checks remain intact.
  def current_items(rows) do
    legacy =
      Enum.filter(rows, fn row ->
        row.signature_format == @format or
          Map.has_key?(row.signed_document || %{}, "legacy_source")
      end)

    if legacy == [] do
      rows
    else
      ids = Enum.uniq(Enum.map(legacy, & &1.entity_id))
      sources = Repo.all(from(r in PublicReadItem, where: r.entity_id in ^ids))
      sources = load_ancestors(sources, MapSet.new(ids), 4)
      ids = Enum.map(sources, & &1.entity_id)
      # Window limits preserve the existing 1000-revision fail-closed boundary
      # without fetching an unbounded history for each entity.
      ranked =
        from(o in Op,
          where: o.entity_id in ^ids,
          select: %{id: o.id, rank: over(row_number(), :entity)},
          windows: [entity: [partition_by: [o.entity_type, o.entity_id], order_by: o.id]]
        )

      history =
        from(o in Op,
          join: r in subquery(ranked),
          on: r.id == o.id,
          where: r.rank <= 1001,
          order_by: o.id,
          select: o
        )
        |> Repo.all()

      dids = Enum.map(history, & &1.author_did) |> Enum.uniq()

      verified =
        Repo.all(
          from(d in VerifiedDid,
            where: d.did in ^dids,
            select: {d.did, {d.signing_algorithm, d.public_key_hex}}
          )
        )

      accounts =
        Repo.all(
          from(d in DidAccount,
            where: d.did in ^dids,
            select: {d.did, {d.signing_algorithm, d.public_key_hex}}
          )
        )

      anchors =
        Repo.all(
          from(d in IdentityAnchor,
            where: d.did in ^dids,
            select: {d.did, {d.identity_key_algorithm, d.identity_key}}
          )
        )

      hosted_dids = Enum.map(legacy, & &1.author_did) |> Enum.uniq()

      hosted =
        Repo.all(
          from(h in HostedContent,
            where: h.entity_id in ^ids,
            select:
              struct(h, [
                :entity_id,
                :entity_type,
                :board_id,
                :visibility,
                :sig_verified,
                :deleted,
                :payload
              ])
          )
        )

      context = %{
        sources: Map.new(sources, &{{&1.entity_type, &1.entity_id}, &1}),
        parents: Enum.group_by(sources, & &1.entity_id),
        histories: Enum.group_by(history, &{&1.entity_type, &1.entity_id}),
        keys:
          Enum.group_by(Enum.uniq(verified ++ accounts ++ anchors), &elem(&1, 0), &elem(&1, 1)),
        boards: AnsibleRelay.ForumHost.PostingGate.get_boards(Enum.map(hosted, & &1.board_id)),
        adoption: PublicReads.adoption_items(sources),
        hosted:
          hosted
          |> Map.new(&{{&1.entity_type, &1.entity_id}, &1}),
        accounts:
          Repo.all(from(a in HostedAccount, where: a.did in ^hosted_dids))
          |> Map.new(&{&1.did, HostedQualifications.effective(&1)})
      }

      proofs =
        Map.new(sources, fn row ->
          {{row.entity_type, row.entity_id}, verified_history(row, context)}
        end)

      context = Map.put(context, :proofs, proofs)
      Enum.map(rows, &checked_item(&1, context))
    end
  end

  defp load_ancestors(rows, _seen, 0), do: rows

  defp load_ancestors(rows, seen, depth) do
    ids =
      rows
      |> Enum.flat_map(fn r ->
        p = r.payload || %{}
        [p["targetId"], p["threadId"], p["thread_id"], p["targetEntityId"]]
      end)
      |> Enum.filter(&(is_binary(&1) and not MapSet.member?(seen, &1)))
      |> Enum.uniq()

    if ids == [],
      do: rows,
      else:
        load_ancestors(
          rows ++
            Repo.all(
              from(r in PublicReadItem, where: r.entity_id in ^ids and r.entity_type in ^@types)
            ),
          MapSet.union(seen, MapSet.new(ids)),
          depth - 1
        )
  end

  defp checked_item(%HostedContent{signature_format: @format} = stored, context) do
    row =
      Map.get(context.sources, {stored.entity_type, stored.entity_id})

    with %PublicReadItem{op_id: id} <- row,
         true <- id == stored.publication_id,
         {:ok, attrs} <- attributes(row, context),
         true <-
           attrs.payload == stored.payload and attrs.signed_document == stored.signed_document,
         true <- attrs.author_did == stored.author_did and attrs.signature == stored.signature,
         true <- attrs.board_id == stored.board_id and attrs.thread_id == stored.thread_id do
      %{stored | reputation_tier: attrs.reputation_tier, trust_tier: attrs.trust_tier}
    else
      _ -> nil
    end
  end

  defp checked_item(
         %HostedContent{signed_document: %{"legacy_source" => source} = doc} = stored,
         context
       ) do
    row =
      Map.get(context.sources, {stored.entity_type, stored.entity_id})

    with %{"type" => @link_type, "signature_format" => @format} <- source,
         %PublicReadItem{} <- row,
         true <- row.op_id == source["publication_id"] and row.author_did == source["author_did"],
         {:ok, attrs} <- attributes(row, context),
         true <-
           attrs.payload == stored.payload and attrs.board_id == stored.board_id and
             attrs.thread_id == stored.thread_id and
             DateTime.compare(attrs.created_at, stored.created_at) == :eq,
         true <-
           attrs.signed_document == source["signed_document"] and
             attrs.signature == source["signature"] and
             attrs.public_key_hex == source["public_key_hex"],
         true <-
           stored.signature_format == "elix.publication.v1" and not stored.deleted and
             stored.visibility == "public" and doc["type"] == "elix.publication.v1" and
             doc["author_did"] == stored.author_did and doc["entity_type"] == stored.entity_type and
             doc["entity_id"] == stored.entity_id and
             doc["publication_id"] == stored.publication_id and
             doc["revision"] == stored.revision and doc["payload"] == stored.payload and
             doc["created_at"] == DateTime.to_iso8601(stored.created_at) and
             doc["deleted"] == false and
             doc["key_version"] == stored.key_version and doc["custody_class"] == "hosted_custody",
         true <-
           SigVerifier.verify_identity(
             "ed25519",
             stored.public_key_hex,
             HostedCustody.canonical_publication(doc),
             stored.signature
           ),
         %HostedAccount{} = account <- Map.get(context.accounts, stored.author_did),
         true <-
           account.public_key_hex == stored.public_key_hex and
             account.key_version == stored.key_version do
      %{
        stored
        | trust_tier: account.trust_tier,
          reputation_tier: ReputationTier.from_trust_tier(account.trust_tier)
      }
    else
      _ -> nil
    end
  end

  defp checked_item(row, _context), do: row

  defp adoption_item(row, nil), do: PublicReads.adoption_item(row)
  defp adoption_item(row, context), do: context.adoption[{row.entity_type, row.entity_id}]

  defp parent_rows(id, types, nil),
    do: Repo.all(from(r in PublicReadItem, where: r.entity_id == ^id and r.entity_type in ^types))

  defp parent_rows(id, types, context),
    do: Enum.filter(Map.get(context.parents, id, []), &(&1.entity_type in types))

  defp attributes(row, context \\ nil) do
    with item when is_map(item) <- adoption_item(row, context),
         true <- item.visibility == "public",
         {:ok, proof} <- verified_history(row, context),
         true <- parents_verified?(row, MapSet.new(), 0, context),
         {:ok, created_at} <- publication_time(item.created_at, proof.created_at) do
      payload = item.payload
      # Presentation aliases do not mutate the signed document or source row.
      payload =
        if is_binary(payload["body"]),
          do: Map.put_new(payload, "content", payload["body"]),
          else: payload

      target =
        if row.entity_type == "reaction" do
          reaction_parent(row, context)
        end

      target_item = target && adoption_item(target, context)

      thread_id =
        if target_item,
          do: target_item.thread_id || target.payload["targetId"] || target.entity_id,
          else: item.thread_id || payload["targetId"] || payload["targetEntityId"]

      tier = ReputationTier.to_trust_tier(item.reputation_tier)

      {:ok,
       %{
         publication_id: row.op_id,
         entity_type: row.entity_type,
         entity_id: row.entity_id,
         author_did: row.author_did,
         # This value is only persisted during explicit migration. Read-time
         # validation retains the handle on the stored publication.
         author_handle: if(is_nil(context), do: author_handle(row.author_did)),
         board_id: if(target_item, do: target_item.board_id, else: item.board_id),
         thread_id: thread_id,
         payload: payload,
         visibility: "public",
         deleted: false,
         revision: proof.revisions,
         trust_tier: tier,
         reputation_tier: ReputationTier.from_trust_tier(tier),
         sig_verified: true,
         signed_document: document(row),
         signature: row.signature,
         signature_format: @format,
         public_key_hex: proof.public_key_hex,
         key_version: 1,
         created_at: created_at
       }}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_current_public_content}
    end
  end

  defp parents_verified?(row, seen, depth, context) when depth < 4 do
    if row.entity_type in ~w(post comment reaction context_note) do
      parent_id =
        if row.entity_type == "reaction",
          do: row.payload["targetId"],
          else:
            row.payload["threadId"] || row.payload["thread_id"] ||
              row.payload["targetId"] || row.payload["targetEntityId"]

      if not is_binary(parent_id) or MapSet.member?(seen, parent_id) do
        false
      else
        parent_rows(parent_id, @types, context)
        |> Enum.any?(fn parent ->
          (row.entity_type != "reaction" or
             parent == reaction_parent(row, context)) and
            is_map(adoption_item(parent, context)) and
            hosted_parent_public?(parent, context) and
            match?({:ok, _}, verified_history(parent, context)) and
            parents_verified?(parent, MapSet.put(seen, parent_id), depth + 1, context)
        end)
      end
    else
      true
    end
  end

  defp parents_verified?(_, _, _, _), do: false

  # V2 used UI target categories: ideas/notes are threads and their comments
  # are posts. Resolve only these documented aliases and reject ambiguous IDs.
  # Preserve targetType and the original signed payload byte-for-byte.
  defp reaction_parent(row, context) do
    types =
      case row.payload["targetType"] do
        "thread" -> ~w(thread murmur note)
        "post" -> ~w(post comment)
        _ -> []
      end

    case row.payload["targetId"] do
      id when is_binary(id) ->
        case parent_rows(id, types, context) do
          [parent] -> parent
          _ -> nil
        end

      _ ->
        nil
    end
  end

  # V3 may already have removed/restricted an adopted parent. Its original
  # legacy Op remaining public must not resurrect descendants during mapping.
  defp hosted_parent_public?(parent, context) do
    case if(context,
           do: context.hosted[{parent.entity_type, parent.entity_id}],
           else:
             Repo.get_by(HostedContent,
               entity_type: parent.entity_type,
               entity_id: parent.entity_id
             )
         ) do
      nil ->
        true

      %HostedContent{deleted: false, visibility: "public", sig_verified: true} = current ->
        board_ok =
          if current.board_id do
            case if(context,
                   do: context.boards[current.board_id],
                   else: AnsibleRelay.ForumHost.PostingGate.get_board(current.board_id)
                 ) do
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

        board_ok and current.payload["encrypted"] != true and
          not Map.has_key?(current.payload, "ciphertext")

      _ ->
        false
    end
  end

  defp verified_history(row, %{proofs: proofs}),
    do: Map.fetch!(proofs, {row.entity_type, row.entity_id})

  defp verified_history(row, context) do
    history =
      if context do
        Map.get(context.histories, {row.entity_type, row.entity_id}, [])
      else
        Repo.all(
          from(o in Op,
            where: o.entity_type == ^row.entity_type and o.entity_id == ^row.entity_id,
            order_by: o.id,
            limit: 1001
          )
        )
      end

    if history == [] or length(history) > 1000 do
      {:error, :invalid_history}
    else
      checked =
        Enum.map(history, fn op ->
          message = AnsibleRelay.HostedCustody.canonical_op_signing_payload(document(op))

          key =
            Enum.find(
              if(context,
                do: Map.get(context.keys, op.author_did, []),
                else: author_keys(op.author_did)
              ),
              fn {algorithm, key} ->
                SigVerifier.verify_identity(algorithm, key, message, op.signature)
              end
            )

          {op, key}
        end)

      if Enum.all?(checked, fn {_, key} -> key != nil end) do
        {latest, {_, public_key_hex}} = List.last(checked)

        if latest.op_id == row.op_id do
          {:ok,
           %{
             public_key_hex: public_key_hex,
             revisions: length(history),
             created_at: hd(history).received_at || hd(history).inserted_at
           }}
        else
          {:error, :source_changed}
        end
      else
        {:error, :invalid_signature}
      end
    end
  end

  defp author_keys(did) do
    # Historical keys may verify an already-accepted old signature. Current
    # authority and revocation eligibility are still checked by PublicReads.
    verified =
      Repo.all(
        from(d in VerifiedDid,
          where: d.did == ^did,
          select: {d.signing_algorithm, d.public_key_hex}
        )
      )

    accounts =
      Repo.all(
        from(d in DidAccount,
          where: d.did == ^did,
          select: {d.signing_algorithm, d.public_key_hex}
        )
      )

    anchors =
      Repo.all(
        from(a in IdentityAnchor,
          where: a.did == ^did,
          select: {a.identity_key_algorithm, a.identity_key}
        )
      )

    Enum.uniq(verified ++ accounts ++ anchors)
  end

  defp author_handle(did) do
    case PublicReads.profile(did) do
      %{handle: handle} when is_binary(handle) and handle != "" -> handle
      _ -> Repo.one(from(a in DidAccount, where: a.did == ^did, select: a.handle))
    end
  end

  defp document(row) do
    %{
      "author_did" => row.author_did,
      "entity_type" => row.entity_type,
      "entity_id" => row.entity_id,
      "op_id" => row.op_id,
      "op_type" => row.op_type,
      "payload" => Map.get(row, :signed_payload) || row.payload
    }
  end

  defp publication_time(nil, %DateTime{} = fallback), do: {:ok, fallback}

  defp publication_time(value, _) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} -> {:ok, dt}
      _ -> {:error, :invalid_publication_time}
    end
  end

  defp publication_time(_, _), do: {:error, :invalid_publication_time}
  defp increment(counts, reason), do: Map.update(counts, reason, 1, &(&1 + 1))
end
