defmodule AnsibleRelay.LegacyAccountDataMigration do
  @moduledoc """
  Bounded, operator-only V2 handle -> V3 account data snapshot. Never grants
  authentication, credential, moderation or private-content authority.
  """
  import Ecto.Query

  alias AnsibleRelay.{
    Repo,
    LegacyContentMigration,
    HostedCustody,
    HostedQualifications,
    LegacyFollowTargets,
    SigVerifier
  }

  alias AnsibleRelay.Db.{
    DidAccount,
    IdentityAnchor,
    HostedAccount,
    HostedContent,
    LegacyAccountMapping,
    PublicReadItem,
    Op,
    ReadFollowEdge
  }

  @content_types ~w(thread post comment murmur note context_note)
  @limit 10_000

  def run(opts) do
    handle = Keyword.fetch!(opts, :v2_handle)
    target_id = Keyword.fetch!(opts, :v3_id)
    consent = Keyword.get(opts, :consent_ref)
    apply? = Keyword.get(opts, :apply, false)
    claim = Keyword.get(opts, :claim)

    Repo.transaction(
      fn ->
        unless is_binary(handle) and byte_size(handle) in 1..255 and
                 is_binary(target_id) and byte_size(target_id) in 1..255,
               do: Repo.rollback(:invalid_mapping_parameters)

        unless is_binary(consent) and byte_size(consent) in 1..200,
          do: Repo.rollback(:consent_reference_required)

        Repo.query!("SET LOCAL lock_timeout = '5s'")
        Repo.query!("SET LOCAL statement_timeout = '60s'")
        # An online preview cannot block writers. Apply recomputes the full
        # fingerprint under the same locks as the operator path.
        if apply? or is_nil(claim) do
          # Serialize with legacy adoption, V3 CRUD and synchronous follow projection.
          Repo.query!("LOCK TABLE ops IN SHARE MODE")
          Repo.query!("LOCK TABLE hosted_contents IN SHARE ROW EXCLUSIVE MODE")
          Repo.query!("LOCK TABLE forum_host_boards IN SHARE MODE")
          Repo.query!("LOCK TABLE legacy_account_mappings IN SHARE ROW EXCLUSIVE MODE")
          Repo.query!("LOCK TABLE read_follow_edges IN SHARE ROW EXCLUSIVE MODE")
          Repo.query!("LOCK TABLE did_accounts, identity_anchors IN SHARE MODE")

          Repo.query!(
            "LOCK TABLE identity_account_freezes, verified_dids, webauthn_credentials, forum_host_moderation_actions IN SHARE MODE"
          )

          if claim, do: Repo.query!("LOCK TABLE did_elix_migrations IN SHARE MODE")
        end

        target = target!(target_id)
        sources = sources!(handle)
        if claim, do: AnsibleRelay.LegacyClaim.authorize!(claim, sources, target)
        mappings = bounded(from(m in LegacyAccountMapping, order_by: m.source_did))
        completed = Enum.filter(mappings, &(&1.source_handle == handle))

        cond do
          Enum.any?(
            mappings,
            &(&1.source_did in sources and
                  (&1.target_did != target.did or &1.source_handle != handle))
          ) ->
            Repo.rollback(:mapping_conflict)

          target.did in sources or
              Enum.any?(
                mappings,
                &(&1.source_did == target.did or
                      &1.target_did in sources)
              ) ->
            Repo.rollback(:mapping_chain_or_cycle)

          completed != [] ->
            unless Enum.sort(Enum.map(completed, & &1.source_did)) == sources and
                     Enum.all?(completed, &(&1.target_did == target.did)),
                   do: Repo.rollback(:completed_mapping_differs)

            %{
              mode: "already_completed",
              source_dids: sources,
              target_did: target.did,
              original_summary: hd(completed).summary
            }

          true ->
            plan = plan(sources, target, mappings)

            fingerprint =
              digest(
                {handle, sources, target.did, target.handle, target.public_key_hex,
                 target.key_version, target.trust_tier, consent, mappings, plan}
              )

            if apply? and Keyword.get(opts, :expected_fingerprint) != fingerprint,
              do: Repo.rollback(:dry_run_fingerprint_mismatch)

            summary = %{
              mode: if(apply?, do: "apply", else: "dry_run"),
              v2_handle: handle,
              source_dids: sources,
              target_did: target.did,
              target_handle: target.handle,
              fingerprint: fingerprint,
              publications: Enum.frequencies_by(plan.content, & &1.attrs.entity_type),
              outgoing_follows: length(plan.outgoing),
              follow_projections: length(plan.follows),
              skipped: plan.skipped,
              outside_scope: plan.outside_scope
            }

            if apply? do
              now = DateTime.utc_now()

              for source <- sources do
                Repo.insert!(%LegacyAccountMapping{
                  source_did: source,
                  source_handle: handle,
                  target_did: target.did,
                  consent_ref: consent,
                  fingerprint: fingerprint,
                  summary: Jason.decode!(Jason.encode!(summary)),
                  completed_at: now
                })
              end

              AnsibleRelay.PrivateAuthors.retarget!(sources, target)

              for item <- plan.content do
                row =
                  item.existing ||
                    %HostedContent{}
                    |> HostedContent.changeset(item.attrs)
                    |> Repo.insert!()
                    |> Repo.reload!()

                LegacyContentMigration.data_mapping_link!(row, target, consent)
              end

              for follow <- plan.outgoing, do: save_follow!(follow, target, consent)

              for follow <- plan.follows do
                # Drop only projections covered by the verified snapshot. Never
                # rewrite the source author's operation or signing authority.
                from(e in ReadFollowEdge,
                  where:
                    e.follower_did in ^follow.original_followers and
                      e.author_did in ^follow.original_targets
                )
                |> Repo.delete_all()

                LegacyFollowTargets.project(
                  follow.follower,
                  follow.target,
                  follow.deleted,
                  follow.created_at
                )
              end
            end

            summary
        end
      end,
      timeout: 120_000
    )
  end

  defp target!(id) do
    query =
      if String.starts_with?(id, "did:") do
        from(a in HostedAccount, where: a.did == ^id)
      else
        case Ecto.UUID.cast(id) do
          {:ok, uuid} -> from(a in HostedAccount, where: a.id == ^uuid)
          _ -> Repo.rollback(:target_account_not_found)
        end
      end

    case Repo.one(from(a in query, lock: "FOR SHARE")) do
      %HostedAccount{custody_class: "hosted_custody", exported_at: nil} = account ->
        HostedQualifications.effective(account)

      _ ->
        Repo.rollback(:target_must_be_hosted_account)
    end
  end

  defp sources!(handle) do
    registered = bounded(from(a in DidAccount, where: a.handle == ^handle, select: a.did))
    anchors = bounded(from(a in IdentityAnchor, where: a.handle == ^handle, select: a.did))

    profiles =
      bounded(
        from(p in PublicReadItem,
          where: p.entity_type == "profile" and fragment("?->>'handle'", p.payload) == ^handle
        )
      )

    verified_profiles =
      Enum.flat_map(profiles, fn row ->
        case LegacyContentMigration.data_mapping_attributes(row) do
          {:ok, _} -> [row.author_did]
          _ -> []
        end
      end)

    previous =
      Repo.all(
        from(m in LegacyAccountMapping,
          where: m.source_handle == ^handle,
          select: m.source_did
        )
      )

    sources = Enum.uniq(registered ++ anchors ++ verified_profiles ++ previous) |> Enum.sort()
    if sources == [], do: Repo.rollback(:source_handle_not_found)
    if length(sources) > @limit, do: Repo.rollback(:mapping_scan_limit_exceeded)

    # Resolve exact current source names; never trust an arbitrary supplied DID.
    unless Enum.all?(sources, fn did ->
             did in previous or LegacyContentMigration.data_mapping_handle(did) == handle
           end),
           do: Repo.rollback(:source_handle_mismatch)

    if Repo.exists?(from(a in HostedAccount, where: a.did in ^sources)),
      do: Repo.rollback(:source_is_already_hosted)

    sources
  end

  defp plan(sources, target, mappings) do
    rows =
      bounded(
        from(r in PublicReadItem,
          where: r.author_did in ^sources,
          order_by: r.log_id
        )
      )

    destination =
      bounded(
        from(c in HostedContent,
          where: c.author_did == ^target.did,
          order_by: c.sequence
        )
      )

    {content, skipped} =
      Enum.reduce(rows, {[], %{}}, fn row, {items, counts} ->
        if row.entity_type in @content_types do
          case content_candidate(row, target) do
            {:ok, item} -> {[item | items], counts}
            {:skip, reason} -> {items, count(counts, reason)}
          end
        else
          {items, counts}
        end
      end)

    {reactions, skipped} = reaction_candidates(rows, destination, target, skipped)
    {follows, outgoing, follow_skips, follow_snapshot} = follow_plan(sources, target, mappings)

    %{
      content: Enum.sort_by(content ++ reactions, & &1.attrs.publication_id),
      follows: follows,
      outgoing: outgoing,
      skipped: Map.merge(skipped, follow_skips, fn _, a, b -> a + b end),
      outside_scope:
        rows
        |> Enum.reject(&(&1.entity_type in (@content_types ++ ~w(reaction follow))))
        |> Enum.frequencies_by(& &1.entity_type),
      # Bind even excluded and existing states; no source/target mutation may
      # slip between the reviewed dry-run and apply.
      snapshot: {rows, destination, follow_snapshot}
    }
  end

  defp content_candidate(row, target) do
    existing = Repo.get_by(HostedContent, entity_type: row.entity_type, entity_id: row.entity_id)

    cond do
      existing && existing.author_did == target.did ->
        {:skip, "already_owned_by_target"}

      existing &&
          (existing.author_did != row.author_did or
             existing.signature_format != LegacyContentMigration.signature_format()) ->
        {:skip, "existing_v3_content"}

      row.op_type == "delete" ->
        {:skip, "deleted"}

      true ->
        case LegacyContentMigration.data_mapping_attributes(row) do
          {:ok, attrs} ->
            if existing && LegacyContentMigration.current_item(existing) == nil,
              do: {:skip, "stale_adopted_content"},
              else: {:ok, %{attrs: attrs, existing: existing}}

          {:error, reason} ->
            {:skip, Atom.to_string(reason)}
        end
    end
  end

  defp reaction_candidates(rows, destination, target, skipped) do
    native = Enum.filter(destination, &(&1.entity_type == "reaction"))
    unknown_tombstone = Enum.any?(native, &(&1.deleted and is_nil(&1.payload["targetId"])))

    {routed, missing} =
      rows
      |> Enum.filter(&(&1.entity_type == "reaction"))
      |> Enum.split_with(
        &(is_binary(&1.payload["targetType"]) and is_binary(&1.payload["targetId"]))
      )

    skipped =
      if missing == [],
        do: skipped,
        else: Map.put(skipped, "reaction_missing_target_metadata", length(missing))

    routed
    |> Enum.group_by(&{&1.payload["targetType"], &1.payload["targetId"]})
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.reduce({[], skipped}, fn {key, group}, {items, counts} ->
      latest = Enum.max_by(group, & &1.log_id)

      counts =
        Map.update(counts, "superseded_v2_reaction", length(group) - 1, &(&1 + length(group) - 1))

      reason =
        cond do
          unknown_tombstone ->
            "v3_reaction_tombstone_unknown_target"

          Enum.any?(native, &({&1.payload["targetType"], &1.payload["targetId"]} == key)) ->
            "existing_v3_reaction"

          true ->
            nil
        end

      case if(reason, do: {:skip, reason}, else: content_candidate(latest, target)) do
        {:ok, item} -> {[item | items], counts}
        {:skip, reason} -> {items, count(counts, reason)}
      end
    end)
  end

  defp follow_plan(sources, target, mappings) do
    aliases = Map.new(mappings, &{&1.source_did, &1.target_did})
    aliases = Enum.reduce(sources, aliases, &Map.put(&2, &1, target.did))
    canonical = fn did -> Map.get(aliases, did, did) end
    relevant = Enum.uniq(sources ++ [target.did])

    keys =
      from(o in Op,
        where:
          o.entity_type == "follow" and
            (o.author_did in ^relevant or o.entity_id in ^relevant or
               fragment("relay_read_payload(?)->>'targetDid'", o.payload) in ^relevant or
               fragment("relay_read_payload(?)->>'target_did'", o.payload) in ^relevant),
        distinct: true,
        select: %{author_did: o.author_did, entity_id: o.entity_id}
      )

    # Keep the complete history of each matching pair, including partial
    # updates/deletes that omit the target. Do not scan other users' graphs.
    ops =
      bounded(
        from(o in Op,
          join: key in subquery(keys),
          on: o.author_did == key.author_did and o.entity_id == key.entity_id,
          where: o.entity_type == "follow",
          order_by: o.id
        )
      )

    hosted =
      bounded(
        from(c in HostedContent,
          where:
            c.entity_type == "follow" and
              (c.author_did in ^relevant or c.entity_id in ^relevant),
          order_by: c.sequence
        )
      )

    # Fold by signer + entity, not the global public-content view.
    legacy =
      ops
      |> Enum.group_by(&{&1.author_did, &1.entity_id})
      |> Enum.map(fn {_, history} -> follow_history(history) end)

    current = Enum.map(hosted, &hosted_follow/1)

    selected =
      Enum.filter(legacy ++ current, fn state ->
        state.author in relevant or state.target in relevant
      end)

    groups =
      Enum.group_by(selected, fn state ->
        # Previously mapped sources are not signer aliases. Late V2 writes by
        # another old account must not change that user's V3 relationships.
        follower = if state.author in sources, do: target.did, else: state.author
        {follower, canonical.(state.target)}
      end)

    {follows, outgoing, skipped} =
      groups
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.reduce({[], [], %{}}, fn {{follower, target_did}, group}, {edges, writes, counts} ->
        # An existing V3 decision takes precedence over every legacy alias,
        # including deletion and an unverified/corrupt latest record.
        winner =
          Enum.max_by(group, fn state ->
            {if(state.kind == :hosted and state.author == follower, do: 1, else: 0),
             if(state.kind == :hosted and state.target == target_did, do: 1, else: 0),
             state.order}
          end)

        cond do
          not winner.valid ->
            {edges, writes, count(counts, "invalid_or_private_follow")}

          follower == target_did ->
            edge = follow_edge(group, winner, follower, target_did, true, aliases)
            {[edge | edges], writes, count(counts, "self_follow")}

          true ->
            edge = follow_edge(group, winner, follower, target_did, winner.deleted, aliases)

            create? =
              winner.author in sources and follower == target.did and
                not Enum.any?(group, &(&1.kind == :hosted and &1.author == target.did))

            writes = if create?, do: [Map.put(edge, :source, winner) | writes], else: writes
            {[edge | edges], writes, counts}
        end
      end)

    existing_edges =
      bounded(
        from(e in ReadFollowEdge,
          where: e.follower_did in ^relevant or e.author_did in ^relevant,
          order_by: [e.follower_did, e.author_did]
        )
      )

    {follows, outgoing, skipped, {ops, hosted, existing_edges}}
  end

  defp follow_edge(group, winner, follower, target, deleted, aliases) do
    target_aliases = for {source, ^target} <- aliases, do: source

    %{
      follower: follower,
      target: target,
      deleted: deleted,
      created_at: winner.created_at,
      original_followers: Enum.uniq([follower | Enum.map(group, & &1.author)]),
      original_targets: Enum.uniq([target | target_aliases ++ Enum.map(group, & &1.target)])
    }
  end

  defp follow_history(history) do
    latest = List.last(history)
    payloads = Enum.map(history, &decode(&1.payload))
    payload = Enum.reduce(payloads, %{}, &Map.merge(&2, &1))
    target = payload["targetDid"] || payload["target_did"] || latest.entity_id
    proofs = Enum.map(history, &LegacyContentMigration.verify_mapping_op/1)

    valid =
      hd(history).op_type == "insert" and is_binary(target) and
        String.starts_with?(target, "did:") and public_follow?(payload) and
        Enum.all?(history, &(&1.op_type in ~w(insert update delete))) and
        Enum.all?(proofs, &match?({:ok, _}, &1)) and
        Enum.all?(payloads, fn p ->
          (p["targetDid"] || p["target_did"] || target) == target and
            (not Map.has_key?(p, "targetDid") or not Map.has_key?(p, "target_did") or
               p["targetDid"] == p["target_did"])
        end)

    %{
      author: latest.author_did,
      target: target,
      deleted: latest.op_type == "delete",
      kind: :legacy,
      visibility: Map.get(payload, "visibility", "public"),
      valid: valid,
      order: {DateTime.to_unix(latest.inserted_at, :microsecond), latest.id},
      created_at: hd(history).received_at || hd(history).inserted_at,
      proofs:
        Enum.zip(history, proofs)
        |> Enum.map(fn {op, proof} ->
          %{
            document: %{
              author_did: op.author_did,
              entity_type: op.entity_type,
              entity_id: op.entity_id,
              op_id: op.op_id,
              op_type: op.op_type,
              payload: op.payload
            },
            signature: op.signature,
            public_key_hex:
              case proof do
                {:ok, key} -> key
                _ -> nil
              end
          }
        end)
    }
  end

  defp hosted_follow(row) do
    doc = row.signed_document

    valid = public_follow?(row.payload) and valid_hosted_follow_proof?(row, doc)

    %{
      author: row.author_did,
      target: row.entity_id,
      deleted: row.deleted,
      kind: :hosted,
      visibility: row.visibility,
      valid: valid,
      order: {DateTime.to_unix(row.updated_at, :microsecond), row.sequence},
      created_at: row.created_at,
      proofs: [%{document: doc, signature: row.signature, public_key_hex: row.public_key_hex}]
    }
  end

  defp valid_hosted_follow_proof?(%{signature_format: "elix.publication.v1"} = row, doc) do
    is_map(doc) and
      doc["author_did"] == row.author_did and doc["entity_id"] == row.entity_id and
      doc["entity_type"] == "follow" and doc["deleted"] == row.deleted and
      doc["payload"] == row.payload and doc["publication_id"] == row.publication_id and
      doc["revision"] == row.revision and
      SigVerifier.verify_identity(
        "ed25519",
        row.public_key_hex,
        HostedCustody.canonical_publication(doc),
        row.signature
      )
  end

  # Initial V3 cutover adopted hosted Ops with their original signature format.
  defp valid_hosted_follow_proof?(%{signature_format: "elix.op.v1"} = row, doc) do
    is_map(doc) and doc["author_did"] == row.author_did and
      doc["entity_id"] == row.entity_id and doc["entity_type"] == "follow" and
      doc["op_id"] == row.publication_id and is_binary(doc["payload"]) and
      doc["op_type"] == "delete" == row.deleted and
      if(row.deleted, do: %{}, else: decode(doc["payload"])) == row.payload and
      SigVerifier.verify_identity(
        "ed25519",
        row.public_key_hex,
        HostedCustody.canonical_op_signing_payload(doc),
        row.signature
      )
  end

  defp valid_hosted_follow_proof?(_, _), do: false

  defp save_follow!(edge, account, consent) do
    visibility = edge.source.visibility
    payload = %{"targetDid" => edge.target, "visibility" => visibility}
    publication_id = "pub_" <> Ecto.UUID.generate()

    document = %{
      "type" => "elix.publication.v1",
      "publication_id" => publication_id,
      "author_did" => account.did,
      "entity_type" => "follow",
      "entity_id" => edge.target,
      "revision" => 1,
      "deleted" => edge.deleted,
      "payload" => payload,
      "created_at" => DateTime.to_iso8601(edge.created_at),
      "published_at" => DateTime.to_iso8601(DateTime.utc_now()),
      "key_version" => account.key_version,
      "custody_class" => account.custody_class,
      "legacy_source" => %{
        "type" => "elix.legacy-follow-link.v1",
        "consent_ref" => consent,
        "author_did" => edge.source.author,
        "target_did" => edge.source.target,
        "proofs" => edge.source.proofs
      }
    }

    signature =
      case HostedCustody.sign_publication(account, document) do
        {:ok, sig} -> sig
        {:error, reason} -> Repo.rollback(reason)
      end

    unless SigVerifier.verify_identity(
             "ed25519",
             account.public_key_hex,
             HostedCustody.canonical_publication(document),
             signature
           ),
           do: Repo.rollback(:hosted_signing_verification_failed)

    %HostedContent{}
    |> HostedContent.changeset(%{
      publication_id: publication_id,
      entity_type: "follow",
      entity_id: edge.target,
      author_did: account.did,
      author_handle: account.handle,
      payload: payload,
      visibility: visibility,
      deleted: edge.deleted,
      created_at: edge.created_at,
      trust_tier: account.trust_tier,
      reputation_tier: AnsibleRelay.ReputationTier.from_trust_tier(account.trust_tier),
      signed_document: document,
      signature: signature,
      signature_format: "elix.publication.v1",
      public_key_hex: account.public_key_hex,
      key_version: account.key_version
    })
    |> Repo.insert!()
  end

  defp public_follow?(payload) do
    # V2 follow/unfollow builders use federated visibility. Keep that scope
    # on the imported relationship; anonymous content feeds exclude follows.
    Map.get(payload, "visibility", "public") in ["public", "federated"] and
      payload["encrypted"] != true and not Map.has_key?(payload, "ciphertext")
  end

  defp decode(value) do
    case Jason.decode(value) do
      {:ok, map} when is_map(map) ->
        map

      _ ->
        with {:ok, json} <- Base.decode64(value),
             {:ok, map} when is_map(map) <- Jason.decode(json),
             do: map,
             else: (_ -> %{"encrypted" => true})
    end
  end

  defp bounded(query) do
    rows = Repo.all(from(r in query, limit: ^(@limit + 1)))
    if length(rows) > @limit, do: Repo.rollback(:mapping_scan_limit_exceeded)
    rows
  end

  defp count(counts, reason), do: Map.update(counts, reason, 1, &(&1 + 1))

  defp digest(term),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(term)) |> Base.encode16(case: :lower)
end
