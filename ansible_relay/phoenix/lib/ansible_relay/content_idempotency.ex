defmodule AnsibleRelay.ContentIdempotency do
  @moduledoc """
  Idempotency-Key support for `POST /api/v3/content`.

  Scope is `(account_id, idempotency_key)`. A key is 1..255 visible ASCII
  characters (`0x21`..`0x7E`); UUID v4 (what Web and Flutter send) is accepted.
  Records live 72 hours. Only successful publications are recorded, inside the
  same `HostedContentStore.write/3` transaction that stores the content, so a
  failed request never leaves a key behind and can be retried with the same key.

  Concurrency uses a transaction-scoped advisory lock per (account, key):
  `pg_try_advisory_xact_lock`. A concurrent request with the same key gets
  `409 idempotency_in_progress` instead of waiting, and a crashed request
  releases the lock with its transaction, so no permanent placeholder exists.

  Lock order inside the write transaction: follow mapping table (follow only)
  -> hosted_accounts FOR SHARE -> idempotency advisory lock -> idempotency row
  -> entity advisory lock -> content row.
  """

  alias AnsibleRelay.{HostedCustody, Repo}

  @ttl_seconds 72 * 60 * 60
  @max_key_bytes 255
  @path "/api/v3/content"
  @cleanup_batch 1_000

  def ttl_seconds, do: @ttl_seconds
  def max_key_bytes, do: @max_key_bytes

  @doc "Reads and validates the Idempotency-Key header. `:none` when absent."
  def fetch_key(conn) do
    case Plug.Conn.get_req_header(conn, "idempotency-key") do
      [] -> :none
      [key] -> if valid_key?(key), do: {:ok, key}, else: {:error, :invalid_idempotency_key}
      _duplicate -> {:error, :invalid_idempotency_key}
    end
  end

  def valid_key?(key) when is_binary(key) do
    byte_size(key) in 1..@max_key_bytes and
      key |> :binary.bin_to_list() |> Enum.all?(&(&1 in 0x21..0x7E))
  end

  def valid_key?(_), do: false

  @doc """
  Request fingerprint, computed from the client request BEFORE the server
  assigns a random `entity_id`. Missing `entity_id` is hashed as null.

  Hashes method, path, entity_type, entity_id, the payload after the same
  string decoding and boardId/threadId/targetDid alias normalisation that
  `HostedContentStore.write/3` applies (minus the top-level `createdAt`),
  `draft_id` (lower-cased) and `draft_revision`, as canonical JSON
  (sorted keys) with SHA-256.
  """
  def fingerprint(params) do
    payload =
      case decode_payload(params["payload"] || %{}) do
        {:ok, map} -> map |> normalize_aliases() |> Map.delete("createdAt")
        :error -> %{"__invalid_payload__" => params["payload"]}
      end

    draft_id =
      case params["draft_id"] do
        id when is_binary(id) -> String.downcase(id)
        other -> other
      end

    canonical =
      HostedCustody.canonical_publication(%{
        "method" => "POST",
        "path" => @path,
        "entity_type" => params["entity_type"],
        "entity_id" => params["entity_id"],
        "payload" => payload,
        "draft_id" => draft_id,
        "draft_revision" => params["draft_revision"]
      })

    :crypto.hash(:sha256, canonical)
  end

  defp decode_payload(map) when is_map(map), do: {:ok, map}

  defp decode_payload(value) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _ -> :error
    end
  end

  defp decode_payload(_), do: :error

  # Mirrors HostedContentStore.normalize_keys/1 for alias pairs that do not conflict.
  defp normalize_aliases(payload) do
    Enum.reduce(
      [{"boardId", "board_id"}, {"threadId", "thread_id"}, {"targetDid", "target_did"}],
      payload,
      fn {canonical, alias_key}, map ->
        cond do
          Map.has_key?(map, canonical) ->
            Map.delete(map, alias_key)

          Map.has_key?(map, alias_key) ->
            map |> Map.delete(alias_key) |> Map.put(canonical, map[alias_key])

          true ->
            map
        end
      end
    )
  end

  @doc """
  Called inside the write transaction after the account row is locked.
  Returns `:new` when the caller should publish, `{:replay, status, body}`,
  or `{:error, reason}` (the caller rolls back).
  """
  def begin(account_id, key, hash) do
    %{rows: [[locked]]} =
      Repo.query!("SELECT pg_try_advisory_xact_lock(hashtextextended($1, 0))", [
        "content-idempotency:" <> account_id <> ":" <> key
      ])

    if locked do
      lookup(account_id, key, hash)
    else
      {:error, :idempotency_in_progress}
    end
  end

  defp lookup(account_id, key, hash) do
    result =
      Repo.query!(
        """
        SELECT request_hash, response_status, response_body, purged_at IS NOT NULL,
               expires_at <= (now() AT TIME ZONE 'utc')
        FROM content_idempotency_keys
        WHERE account_id = $1 AND idempotency_key = $2
        FOR UPDATE
        """,
        [dump_uuid(account_id), key]
      )

    case result.rows do
      [] ->
        :new

      [[_hash, _status, _body, _purged, true]] ->
        # Expired but not yet cleaned up: behaves as if it never existed.
        Repo.query!(
          "DELETE FROM content_idempotency_keys WHERE account_id = $1 AND idempotency_key = $2",
          [dump_uuid(account_id), key]
        )

        :new

      [[stored_hash, _status, _body, _purged, false]] when stored_hash != hash ->
        {:error, :idempotency_key_reused}

      [[_hash, _status, _body, true, false]] ->
        {:replay, 409, %{"error" => "content_deleted"}}

      [[_hash, status, body, false, false]] ->
        {:replay, status, {:raw_json, body}}
    end
  end

  @doc "Records a successful publication receipt. Same transaction as the write."
  def record(account_id, key, hash, status, body, row) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    expires = DateTime.add(now, @ttl_seconds, :second)
    body = Jason.encode!(body)

    # Serialize with the removal triggers so a concurrent moderation action
    # cannot miss this receipt.
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
      "content-idempotency-receipt:" <> row.entity_id
    ])

    Repo.query!(
      """
      INSERT INTO content_idempotency_keys
        (account_id, idempotency_key, request_hash, response_status, response_body,
         entity_type, entity_id, publication_id, created_at, expires_at)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
      """,
      [
        dump_uuid(account_id),
        key,
        hash,
        status,
        body,
        row.entity_type,
        row.entity_id,
        row.publication_id,
        now,
        expires
      ]
    )

    Repo.query!(
      """
      UPDATE content_idempotency_keys
      SET response_status = NULL, response_body = NULL,
          purged_at = (now() AT TIME ZONE 'utc')
      WHERE account_id = $1 AND idempotency_key = $2
        AND EXISTS (
          SELECT 1 FROM forum_host_moderation_actions m
          WHERE m.target_ref = $3
            AND (
              m.action = 'remove_post_from_board'
              OR (m.action = 'hide_context_note' AND $4 = 'context_note')
            )
        )
      """,
      [dump_uuid(account_id), key, row.entity_id, row.entity_type]
    )

    :ok
  end

  @doc """
  Read-only status of one account's submission. Observes pg_locks instead of
  taking the write lock, so a lookup cannot make a concurrent POST return 409.
  """
  def submission(account, key) do
    %{rows: rows} =
      Repo.query!(
        """
        WITH lock_key AS (
          SELECT hashtextextended($3, 0) AS h
        ),
        active AS (
          SELECT EXISTS (
            SELECT 1 FROM pg_locks l, lock_key
            WHERE l.locktype = 'advisory'
              AND l.objsubid = 1
              AND l.granted
              AND l.database = (SELECT oid FROM pg_database WHERE datname = current_database())
              AND l.classid::bigint = ((lock_key.h >> 32) & 4294967295)
              AND l.objid::bigint = (lock_key.h & 4294967295)
          ) AS busy
        )
        SELECT k.idempotency_key IS NOT NULL, k.response_status, k.response_body,
               k.entity_type, k.entity_id,
               k.purged_at IS NOT NULL OR NOT EXISTS (
                 SELECT 1 FROM hosted_contents c
                 WHERE c.entity_type = k.entity_type
                   AND c.entity_id = k.entity_id
                   AND c.deleted = false
                   AND c.author_did = $4
               ),
               active.busy
        FROM active
        LEFT JOIN content_idempotency_keys k
          ON k.account_id = $1 AND k.idempotency_key = $2
         AND k.expires_at > (now() AT TIME ZONE 'utc')
        """,
        [
          dump_uuid(account.id),
          key,
          "content-idempotency:" <> account.id <> ":" <> key,
          account.did
        ]
      )

    case rows do
      [[true, _status, _body, _type, _id, true, _busy]] ->
        {200, %{"status" => "deleted"}}

      [[true, status, body, type, id, false, _busy]] ->
        receipt = Jason.decode!(body)

        {200,
         Map.merge(receipt, %{
           "status" => "completed",
           "http_status" => status,
           "entity_type" => type,
           "entity_id" => id
         })}

      [[false, _, _, _, _, _, true]] ->
        {200, %{"status" => "in_progress"}}

      _ ->
        {404, %{"status" => "not_found"}}
    end
  end

  @doc "Deletes expired records in SKIP LOCKED batches. Returns the number deleted."
  def cleanup(batch \\ @cleanup_batch) do
    cleanup_loop(batch, 0)
  end

  defp cleanup_loop(batch, total) do
    %{num_rows: n} =
      Repo.query!(
        """
        DELETE FROM content_idempotency_keys
        WHERE (account_id, idempotency_key) IN (
          SELECT account_id, idempotency_key FROM content_idempotency_keys
          WHERE expires_at <= (now() AT TIME ZONE 'utc')
          LIMIT $1
          FOR UPDATE SKIP LOCKED
        )
        """,
        [batch]
      )

    if n < batch, do: total + n, else: cleanup_loop(batch, total + n)
  end

  defp dump_uuid(id) do
    case Ecto.UUID.dump(id) do
      {:ok, bin} -> bin
      :error -> id
    end
  end
end
