defmodule AnsibleRelay.ReadModel.Engagement do
  @moduledoc """
  One snapshot of target eligibility, replies and latest reactions. Only
  summaries and policy references cross the DB boundary for native rows.
  """
  import Ecto.Query
  alias AnsibleRelay.{LegacyContentMigration, Repo}
  alias AnsibleRelay.Db.HostedContent

  # Never return provisional counts if a policy or legacy check excludes a
  # contributor. Recompute with an explicit allow-list BEFORE deduplication,
  # so a hidden newer reaction cannot displace a visible one.
  def batch([], _, _), do: %{}

  def batch(pairs, viewer, public_boards) do
    {types, ids} = pairs |> Enum.uniq() |> Enum.unzip()
    args = [types, ids, viewer]
    [boards, legacy, stats] = aggregate(args, nil, nil)
    allowed = public_boards.(boards)
    verified = verify(legacy)

    stats =
      if Enum.all?(boards, &MapSet.member?(allowed, &1)) and length(verified) == length(legacy) do
        stats
      else
        [_, _, filtered] = aggregate(args, MapSet.to_list(allowed), verified)
        filtered
      end

    Map.new(stats, fn [type, id, replies, kinds, mine] ->
      reaction =
        case mine do
          nil ->
            nil

          [key, version, kind] ->
            %{id: key, revision: version, authorDid: viewer, reactionType: kind}
        end

      {{type, id},
       %{
         entity_type: type,
         entity_id: id,
         engagement_loaded: true,
         comment_count: replies,
         reaction_counts: kinds,
         reaction_count: Enum.sum(Map.values(kinds)),
         my_reaction: reaction
       }}
    end)
  end

  defp verify([]), do: []

  defp verify(ids) do
    from(c in HostedContent, where: c.publication_id in ^ids)
    |> Repo.all()
    |> LegacyContentMigration.current_items()
    |> Enum.reject(&is_nil/1)
    |> Enum.map(& &1.publication_id)
  end

  # Narrow the indexed candidates before materializing. Keep reply aliases
  # distinct per child, and normalize like only after choosing the latest row.
  defp aggregate(args, boards, legacy) do
    sql = """
    WITH candidates AS (
      SELECT c.sequence, c.entity_type, c.entity_id, c.board_id, c.publication_id,
             c.signature_format = 'elix.legacy-op.v1' OR jsonb_exists(c.signed_document,'legacy_source') AS imported,
             true AS root, NULL::text AS author_did, NULL::text AS thread_id, NULL::jsonb AS payload
      FROM unnest($1::text[], $2::text[]) AS requested(kind,id)
      JOIN hosted_contents c ON c.entity_type=requested.kind AND c.entity_id=requested.id
      WHERE c.entity_type <> 'follow' AND NOT c.deleted AND c.sig_verified AND c.visibility IN ('public','unlisted')
      UNION ALL
      SELECT sequence, entity_type, entity_id, board_id, publication_id,
             signature_format = 'elix.legacy-op.v1' OR jsonb_exists(signed_document,'legacy_source'),
             false, author_did, thread_id, payload
      FROM hosted_contents
      WHERE NOT deleted AND sig_verified AND visibility='public'
        AND entity_type IN ('post','comment','reaction')
        AND (thread_id = ANY($2) OR payload->>'targetId' = ANY($2)
          OR payload->>'parentPostId' = ANY($2) OR payload->>'parent_post_id' = ANY($2))
    ), visible AS (
      SELECT c.* FROM candidates c
      WHERE NOT EXISTS (SELECT FROM forum_host_moderation_actions a
        WHERE a.target_ref=c.entity_id AND a.action='remove_post_from_board')
        AND ($4::text[] IS NULL OR c.board_id IS NULL OR c.board_id=ANY($4))
        AND ($5::text[] IS NULL OR NOT c.imported OR c.publication_id=ANY($5))
    ), replies AS (
      SELECT ref.id, count(*) AS n FROM visible c
      CROSS JOIN LATERAL (SELECT DISTINCT unnest(ARRAY[c.thread_id,c.payload->>'targetId',
        c.payload->>'parentPostId',c.payload->>'parent_post_id']) AS id) ref
      WHERE NOT root AND entity_type IN ('post','comment') AND ref.id=ANY($2)
      GROUP BY ref.id
    ), latest AS (
      SELECT DISTINCT ON (1,2,3) payload->>'targetType' AS t, payload->>'targetId' AS id, author_did,
        entity_id, publication_id,
        CASE WHEN payload->>'reactionType'='like' THEN 'thumbsUp' ELSE payload->>'reactionType' END AS kind
      FROM visible WHERE NOT root AND entity_type='reaction'
        AND payload->>'reactionType' IN ('like','thumbsUp','happy','sad','angry')
      ORDER BY 1,2,3,sequence DESC
    ), reactions AS (
      SELECT t,id,jsonb_object_agg(kind,n) AS kinds FROM
        (SELECT t,id,kind,count(*) AS n FROM latest GROUP BY t,id,kind) counts GROUP BY t,id
    )
    SELECT ARRAY(SELECT DISTINCT board_id FROM visible WHERE board_id IS NOT NULL),
           ARRAY(SELECT DISTINCT publication_id FROM visible WHERE imported),
           coalesce(jsonb_agg(jsonb_build_array(v.entity_type,v.entity_id,coalesce(r.n,0),
             coalesce(a.kinds,'{}'), CASE WHEN m.entity_id IS NOT NULL
               THEN jsonb_build_array(m.entity_id,m.publication_id,m.kind) END)), '[]')
    FROM visible v
    LEFT JOIN replies r ON r.id=v.entity_id
    LEFT JOIN reactions a ON a.t=v.entity_type AND a.id=v.entity_id
    LEFT JOIN latest m ON m.t=v.entity_type AND m.id=v.entity_id AND m.author_did=$3::text
    WHERE v.root
    """

    %{rows: [row]} = Repo.query!(sql, args ++ [boards, legacy])
    row
  end
end
