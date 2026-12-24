defmodule AnsibleRelay.Consensus.Editorial do
  @moduledoc "Private moderator decisions inside the Consensus transaction."
  alias AnsibleRelay.Repo
  alias AnsibleRelay.Consensus.NewsEvidence
  @fields ~w(title prompt context anchor_text seed_statements source_focus)
  @select """
  SELECT d.event_id::text,d.revision,d.body,d.expires_at,
         coalesce(r.version,0),r.edits,r.decision,r.board,r.actor,r.request_digest,r.topic
  FROM editorial.drafts d
  LEFT JOIN LATERAL (SELECT * FROM consensus_draft_reviews v
    WHERE v.event_id=d.event_id AND v.revision=d.revision ORDER BY v.version DESC LIMIT 1) r ON true
  WHERE d.state='needs_review' AND d.expires_at>clock_timestamp()
  """

  defp query(q, args), do: Repo.query!(q, args, log: false).rows

  defp ensure(ok, status \\ 422, reason \\ "invalid_statement") do
    unless ok, do: Repo.rollback({status, reason, %{}})
  end

  def call("list", _, b, a, _, _) do
    rows =
      query(
        @select <>
          """
          AND (r.board IS NULL OR r.board=$1) AND (r.decision IS NULL OR r.decision='save')
          AND NOT EXISTS (SELECT 1 FROM consensus_draft_reviews v WHERE v.event_id=d.event_id AND v.decision='publish')
          ORDER BY d.created_at DESC LIMIT 100
          """,
        [b.hosted_board_id]
      )

    %{
      board: b.title,
      handle: a.handle,
      drafts:
        for(
          [id, rev, d, expiry, n, edits | _] <- rows,
          do: %{
            event: id,
            revision: rev,
            title: (edits || d)["title"],
            version: n,
            expires_at: expiry,
            publisher_count: d["publisher_count"]
          }
        )
    }
  end

  def call(action, p, b, a, actor, publish) when action in ~w(open save reject publish) do
    id = p["event"]
    ensure(is_binary(id) and match?({:ok, ^id}, Ecto.UUID.cast(id)))
    board = b.hosted_board_id
    query("SELECT pg_advisory_xact_lock(hashtext($1))", ["editorial:" <> id])
    row = query(@select <> " AND d.event_id=$1 FOR SHARE OF d", [Ecto.UUID.dump!(id)])
    ensure(row != [], 409, "draft_unavailable")

    [_, rev, d, expiry, n, edits, decision, prior_board, prior_actor, prior_digest, topic] =
      hd(row)

    ensure(rev == p["revision"] and prior_board in [nil, board], 409, "draft_unavailable")

    digest =
      :crypto.hash(:sha256, :erlang.term_to_binary({action, p}, [:deterministic]))
      |> Base.encode16()

    cond do
      actor == prior_actor and prior_digest == digest ->
        %{decision: decision, version: n, topic: topic}

      decision in ["reject", "publish"] or
          query(
            "SELECT 1 FROM consensus_draft_reviews WHERE event_id=$1 AND decision='publish'",
            [Ecto.UUID.dump!(id)]
          ) != [] ->
        Repo.rollback({409, "draft_unavailable", %{}})

      action == "open" ->
        %{
          event: id,
          revision: rev,
          version: n,
          expires_at: expiry,
          fields: edits || Map.take(d, @fields),
          original: Map.take(d, @fields),
          evidence: d["evidence"],
          refs: d["evidence_refs"],
          uncertainty: d["uncertainty"],
          rationale: d["rationale"],
          model: d["model_version"],
          publisher_count: d["publisher_count"],
          handle: a.handle,
          board: b.title,
          related: related(board, d)
        }

      true ->
        ensure(p["version"] == n, 409, "stale_version")
        fields = if action != "reject", do: validate(p["fields"], d, edits)
        reason = if action == "reject", do: text(p["reason"], 500)

        published =
          if action == "publish" do
            ensure(p["consent"] == true and p["handle"] == a.handle, 403, "consent_required")

            ensure(
              d["event"] == id and d["revision"] == rev and d["ai_assisted"] == true,
              409,
              "draft_unavailable"
            )

            links = NewsEvidence.verify!(d)
            query("SELECT pg_advisory_xact_lock(hashtext($1))", ["editorial-title:" <> board])

            ensure(
              query(
                "SELECT 1 FROM consensus_topics WHERE board=$1 AND lower(trim(state->>'title'))=lower($2) LIMIT 1",
                [board, fields["title"]]
              ) == [],
              409,
              "duplicate_topic"
            )

            result =
              publish.(
                Map.merge(Map.delete(fields, "source_focus"), %{
                  "mode" => "consensus_v1",
                  "export_mode" => "aggregates_only",
                  "closes_at" => p["closes_at"],
                  "source_urls" => links,
                  "source_references" => references(d, fields),
                  "intent_id" => "editorial:" <> id
                })
              )

            result["id"]
          end

        ensure(
          query(
            "SELECT 1 FROM editorial.drafts WHERE event_id=$1 AND expires_at>clock_timestamp()",
            [Ecto.UUID.dump!(id)]
          ) != [],
          409,
          "draft_unavailable"
        )

        query(
          """
          INSERT INTO consensus_draft_reviews
          (event_id,revision,version,board,actor,decision,edits,reason,request_digest,topic,inserted_at)
          VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,now())
          """,
          [
            Ecto.UUID.dump!(id),
            rev,
            n + 1,
            board,
            actor,
            action,
            fields,
            reason,
            digest,
            published
          ]
        )

        %{decision: action, version: n + 1, topic: published}
    end
  end

  def call(_, _, _, _, _, _), do: Repo.rollback({404, "not_found", %{}})

  defp related(board, d) do
    urls = Enum.map(d["evidence"], fn {_, s} -> s["url"] end)

    for [id, title] <-
          query(
            """
            SELECT id,state->>'title' FROM consensus_topics WHERE board=$1
            AND (lower(state->>'title')=lower($2) OR (state->'source_urls') ?| $3::text[])
            ORDER BY state->>'created' DESC LIMIT 5
            """,
            [board, d["title"], urls]
          ),
        do: %{id: id, title: title}
  end

  defp text(v, max) do
    ensure(is_binary(v) and String.length(String.trim(v)) in 1..max)
    String.trim(v)
  end

  # Only server-verified articles may supply public URLs and titles.
  # Keep the existing viewpoint wire key for deployed clients.
  defp references(d, fields) do
    focus = Map.new(fields["source_focus"], &{&1["ref"], &1["focus"]})

    for ref <- d["evidence_refs"] do
      article = d["evidence"][ref]
      base = %{"url" => article["url"], "title" => article["text"]}
      if focus[ref], do: Map.put(base, "viewpoint", focus[ref]), else: base
    end
  end

  defp validate_focus(p, d, edits) do
    rows = p["source_focus"]
    refs = d["evidence_refs"]

    # Legacy clients may omit the field only on drafts without any focus yet.
    if not Map.has_key?(p, "source_focus") and is_nil(d["source_focus"]) and
         (edits || %{})["source_focus"] in [nil, []] do
      []
    else
      ensure(is_list(rows) and length(rows) == length(refs), 422, "invalid_focus")

      entries =
        Enum.map(rows, fn row ->
          ensure(is_map(row) and map_size(row) == 2 and row["ref"] in refs, 422, "invalid_focus")
          %{"ref" => row["ref"], "focus" => text(row["focus"], 160)}
        end)

      ensure(Enum.sort(Enum.map(entries, & &1["ref"])) == Enum.sort(refs), 422, "invalid_focus")
      entries
    end
  end

  defp validate(p, d, edits) do
    ensure(
      is_map(p) and Map.keys(p) -- @fields == [] and is_list(p["seed_statements"]) and
        length(p["seed_statements"]) in 3..10
    )

    seeds = Enum.map(p["seed_statements"], &text(&1, 500))
    anchor = text(p["anchor_text"], 500)
    items = [anchor | seeds]
    ensure(length(Enum.uniq(items)) == length(items), 409, "duplicate_statement")

    %{
      "title" => text(p["title"], 160),
      "prompt" => text(p["prompt"], 2000),
      "context" => text(p["context"], 8000),
      "anchor_text" => anchor,
      "seed_statements" => seeds,
      "source_focus" => validate_focus(p, d, edits)
    }
  end
end
