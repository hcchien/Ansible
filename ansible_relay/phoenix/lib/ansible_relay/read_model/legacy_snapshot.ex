defmodule AnsibleRelay.ReadModel.LegacySnapshot do
  @moduledoc """
  One PostgreSQL statement snapshot per legacy validation batch. No proof or
  mutable access decision is shared across HTTP requests. Typed record arrays
  keep the independent sets separate without multiplying history by keys.
  """
  alias AnsibleRelay.{Repo, HostedQualifications}

  alias AnsibleRelay.Db.{
    HostedAccount,
    HostedContent,
    IdentityAnchor,
    PublicReadItem,
    Op,
    ForumHostBoard,
    WebauthnCredential
  }

  alias AnsibleRelay.ForumHost.PostingGate
  alias AnsibleRelay.Identity.AnchorStore

  @account_fields ~w(did public_key_hex key_version verification_grants)a
  @parent_fields ~w(entity_type entity_id board_id visibility sig_verified deleted payload)a
  @credential_fields ~w(credential_id did revoked_at)a

  # Only compile-time schema fields go into the SELECT lists. Values are binds.
  columns = fn name, fields -> Enum.map_join(fields, ",", &"#{name}.#{&1}") end

  # The depth limit matches parents_verified?/4. Keep the 1001st operation
  # so verification can reject overlong histories instead of trusting a prefix.
  # The lateral scans use the indexed entity IDs even on sparse pages.
  @sql """
  WITH RECURSIVE stored AS (
    SELECT * FROM hosted_contents WHERE publication_id=ANY($1::text[])
  ), tree AS (
    SELECT r.*,0 AS depth FROM "relay_read_items" r
    WHERE r.entity_id = ANY(ARRAY(SELECT entity_id FROM stored))
    UNION
    SELECT p.*, t.depth+1 FROM tree t
    CROSS JOIN LATERAL (SELECT DISTINCT unnest(ARRAY[t.payload->>'targetId',
      t.payload->>'threadId',t.payload->>'thread_id',t.payload->>'targetEntityId']) AS id) ref
    CROSS JOIN LATERAL (SELECT * FROM relay_read_items WHERE entity_id=ref.id
      AND entity_type IN ('thread','post','murmur','note','comment') OFFSET 0) p
    WHERE t.depth < 4 AND ref.id IS NOT NULL
      AND NOT EXISTS (SELECT FROM stored WHERE entity_id=ref.id)
  ), src AS (
    SELECT DISTINCT ON (log_id) * FROM tree
  ), ids AS (SELECT DISTINCT entity_id FROM src),
  hist AS (
    SELECT * FROM (SELECT o.*, row_number() OVER
      (PARTITION BY o.entity_type,o.entity_id ORDER BY o.id) AS rn
      FROM ids CROSS JOIN LATERAL (SELECT * FROM ops WHERE entity_id=ids.entity_id OFFSET 0) o
      ) ranked WHERE rn<=1001
  ), authors AS (SELECT DISTINCT author_did AS did FROM hist),
  anchors AS (SELECT a.* FROM identity_anchors a JOIN authors USING(did)),
  parents AS (
    SELECT h.* FROM hosted_contents h JOIN ids USING(entity_id)
    WHERE h.entity_type IN ('thread','post','murmur','note','comment')
  ), refs AS (
    SELECT unnest($2::text[]) AS id UNION SELECT board_id FROM parents
    UNION SELECT coalesce(payload->>'boardId',payload->>'board_id') FROM src
  ), names AS (
    SELECT id FROM refs UNION SELECT substring(id FROM position('_' IN id)+1) FROM refs
  ), boards AS (
    SELECT b.* FROM forum_host_boards b WHERE hosted_board_id IN (SELECT id FROM names)
      OR board_id::text IN (SELECT regexp_replace(id,'^[+]?[0]*','') FROM names WHERE id ~ '^[+]?[0-9]+$')
  )
  SELECT
    ARRAY(SELECT ROW(#{columns.("s", HostedContent.__schema__(:fields))}) FROM stored s),
    ARRAY(SELECT ROW(#{columns.("s", PublicReadItem.__schema__(:fields))}) FROM src s),
    ARRAY(SELECT ROW(#{columns.("o", Op.__schema__(:fields))}) FROM hist o ORDER BY o.id),
    ARRAY(SELECT ROW(#{columns.("p", @parent_fields)}) FROM parents p),
    ARRAY(SELECT ROW(#{columns.("a", @account_fields)}) FROM hosted_accounts a
      WHERE did IN (SELECT author_did FROM stored)),
    ARRAY(SELECT ROW(did,alg,key) FROM (
      SELECT did,signing_algorithm alg,public_key_hex key FROM verified_dids JOIN authors USING(did)
      UNION ALL SELECT did,signing_algorithm,public_key_hex FROM did_accounts JOIN authors USING(did)
      UNION ALL SELECT did,identity_key_algorithm,identity_key FROM anchors) k),
    ARRAY(SELECT ROW(#{columns.("a", IdentityAnchor.__schema__(:fields))}) FROM anchors a),
    ARRAY(SELECT did FROM identity_account_freezes JOIN authors USING(did)),
    ARRAY(SELECT ROW(legacy_did,v1_did) FROM did_elix_migrations
      WHERE state='completed' AND (legacy_did IN (SELECT did FROM authors) OR v1_did IN (SELECT did FROM authors))),
    ARRAY(SELECT ROW(a.did,CASE WHEN d.did IS NOT NULL THEN d.reputation_tier ELSE l.reputation_tier END)
      FROM authors a LEFT JOIN did_accounts d ON a.did=d.did
      LEFT JOIN did_elix_migrations m ON m.v1_did=a.did AND m.state='completed'
        AND EXISTS(SELECT FROM anchors x WHERE x.did=a.did AND x.state='active')
      LEFT JOIN did_accounts l ON m.legacy_did=l.did),
    ARRAY(SELECT ROW(target_ref,action,reason_code) FROM forum_host_moderation_actions
      WHERE target_ref IN (SELECT entity_id FROM ids)
      AND action IN ('remove_post_from_board','lock_thread','unlock_thread') ORDER BY id),
    ARRAY(SELECT ROW(#{columns.("c", @credential_fields)}) FROM webauthn_credentials c
      WHERE (c.did,translate(encode(c.credential_id,'base64'),E'+/=\\n','-_')) IN
        (SELECT author_did,rtrim(payload #>> '{web_author_proof,credential_id}','=') FROM src WHERE payload ? 'web_author_proof')),
    ARRAY(SELECT ROW(#{columns.("b", ForumHostBoard.__schema__(:fields))}) FROM boards b),
    ARRAY(SELECT b.hosted_board_id FROM boards b JOIN forum_host_board_policy_versions v
      ON v.hosted_board_id=b.hosted_board_id AND v.version=b.access_policy_version+1
      WHERE v.effective_at <= timezone('UTC',statement_timestamp()) AND v.superseded_at IS NULL),
    ARRAY(SELECT id FROM refs WHERE id IS NOT NULL)
  """

  defp load(schema, rows, fields) do
    Enum.map(rows, fn tuple -> Repo.load(schema, {fields, Tuple.to_list(tuple)}) end)
  end

  def fetch(publications, board_ids) do
    %{
      rows: [
        [
          stored,
          sources,
          history,
          parents,
          accounts,
          keys,
          anchors,
          frozen,
          aliases,
          tiers,
          actions,
          credentials,
          board_rows,
          due,
          refs
        ]
      ]
    } =
      Repo.query!(@sql, [publications, board_ids])

    sources = load(PublicReadItem, sources, PublicReadItem.__schema__(:fields))
    history = load(Op, history, Op.__schema__(:fields))
    anchors = load(IdentityAnchor, anchors, IdentityAnchor.__schema__(:fields))
    dids = Enum.uniq(Enum.map(sources, & &1.author_did))

    active =
      AnchorStore.active_public_authors(dids, MapSet.new(frozen), fn others ->
        Enum.filter(anchors, &(&1.did in others and &1.state in ["active", "superseded"]))
      end)

    boards =
      PostingGate.resolve_boards(refs, fn _, _ ->
        for b <- load(ForumHostBoard, board_rows, ForumHostBoard.__schema__(:fields)),
            do: {b, b.hosted_board_id in due}
      end)

    authors =
      for op <- history, op.op_type == "insert", reduce: %{} do
        map -> Map.put_new(map, {op.entity_type, op.entity_id}, op.author_did)
      end

    context = %{
      authors: authors,
      aliases: Map.new(aliases),
      active: active,
      tiers: Map.new(tiers),
      latest: Map.new(history, &{{&1.author_did, &1.entity_type, &1.entity_id}, &1.id}),
      removed: Map.new(for {ref, "remove_post_from_board", reason} <- actions, do: {ref, reason}),
      locked:
        Map.new(
          for {ref, action, reason} <- actions,
              action in ["lock_thread", "unlock_thread"],
              do: {ref, if(action == "lock_thread", do: reason)}
        ),
      credentials:
        Map.new(
          load(WebauthnCredential, credentials, @credential_fields),
          &{&1.credential_id, &1}
        ),
      histories: Enum.group_by(history, &{&1.entity_type, &1.entity_id}),
      keys: Enum.group_by(keys, &elem(&1, 0), fn {_, alg, key} -> {alg, key} end),
      boards: boards,
      hosted:
        Map.new(
          load(HostedContent, parents, @parent_fields),
          &{{&1.entity_type, &1.entity_id}, &1}
        ),
      accounts:
        Map.new(
          load(HostedAccount, accounts, @account_fields),
          &{&1.did, HostedQualifications.effective(&1)}
        ),
      sources: Map.new(sources, &{{&1.entity_type, &1.entity_id}, &1}),
      parents: Enum.group_by(sources, & &1.entity_id)
    }

    {load(HostedContent, stored, HostedContent.__schema__(:fields)),
     Map.put(context, :adoption, AnsibleRelay.PublicReads.adoption_items(sources, context))}
  end
end
