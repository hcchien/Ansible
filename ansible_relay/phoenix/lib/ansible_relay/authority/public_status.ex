defmodule AnsibleRelay.Authority.PublicStatus do
  @moduledoc """
  Minimal current Relay status for an already-public operation. Completeness and
  receipt ordering are Relay assertions, not independent witness guarantees.
  No credential list or private credential fields are published.
  """
  import Ecto.Query
  alias AnsibleRelay.{Repo, Db.WebauthnCredential}

  def for_operation(op, chain) do
    %{
      version: 1,
      superseded: superseded?(op),
      did: op.author_did,
      state:
        if(
          chain != [] or
            (String.starts_with?(op.author_did, "did:key:") and
               not AnsibleRelay.Identity.AnchorStore.frozen?(op.author_did)),
          do: "active",
          else: "unavailable"
        ),
      checked_at: DateTime.to_iso8601(DateTime.utc_now()),
      credential: credential_status(op)
    }
  end

  # Prevent late retries from restoring an older edit, profile or follow after a
  # newer mutation/deletion. This is a projection hint, never an author proof.
  defp superseded?(%{log_id: log} = op) when is_integer(log) do
    Repo.exists?(
      from(o in AnsibleRelay.Db.Op,
        where:
          o.author_did == ^op.author_did and o.entity_type == ^op.entity_type and
            o.entity_id == ^op.entity_id and o.id > ^log
      )
    )
  end

  defp superseded?(_), do: false

  @doc false
  # For the current legacy projection only. Recheck mutable authority on
  # every request without reconstructing public export evidence per item.
  def for_read_page(ops) do
    authors = ops |> Enum.map(& &1.author_did) |> Enum.uniq()
    active = AnsibleRelay.Identity.AnchorStore.active_public_authors(authors)
    ids = Enum.map(ops, & &1.entity_id)

    latest =
      Repo.all(
        from(o in AnsibleRelay.Db.Op,
          where: o.entity_id in ^ids,
          group_by: [o.author_did, o.entity_type, o.entity_id],
          select: {{o.author_did, o.entity_type, o.entity_id}, max(o.id)}
        )
      )
      |> Map.new()

    pairs = Enum.map(ops, &{&1, credential_id(&1)})
    raw_ids = for {_, id} <- pairs, is_binary(id), do: id

    credentials =
      if raw_ids == [],
        do: %{},
        else:
          Repo.all(
            from(c in WebauthnCredential,
              where: c.credential_id in ^raw_ids,
              select: {c.credential_id, struct(c, [:did, :revoked_at])}
            )
          )
          |> Map.new()

    statuses(pairs, active, latest, credentials)
  end

  @doc false
  def for_snapshot(ops, active, latest, credentials) do
    statuses(Enum.map(ops, &{&1, credential_id(&1)}), active, latest, credentials)
  end

  defp statuses(pairs, active, latest, credentials) do
    Map.new(pairs, fn {op, id} ->
      key = {op.author_did, op.entity_type, op.entity_id}

      {op.log_id,
       %{
         superseded: latest[key] != op.log_id,
         state: if(MapSet.member?(active, op.author_did), do: "active", else: "unavailable"),
         credential: credential_status(op, id, credentials[id])
       }}
    end)
  end

  defp credential_status(op) do
    id = credential_id(op)
    credential_status(op, id, id && Repo.get(WebauthnCredential, id))
  end

  defp credential_id(op) do
    with {:ok, bytes} <- Base.decode64(op.payload),
         {:ok, %{"web_author_proof" => proof}} when is_map(proof) <- Jason.decode(bytes),
         id when is_binary(id) <- proof["credential_id"],
         {:ok, raw_id} <- Base.url_decode64(id, padding: false) do
      raw_id
    else
      _ -> nil
    end
  end

  defp credential_status(_, nil, _), do: nil

  defp credential_status(op, raw_id, credential) do
    hash = :crypto.hash(:sha256, raw_id) |> Base.encode16(case: :lower)

    case credential do
      %WebauthnCredential{did: did, revoked_at: at} when did == op.author_did ->
        %{
          credential_hash: hash,
          state: if(at, do: "revoked", else: "active"),
          revoked_at: at && DateTime.to_iso8601(at)
        }

      _ ->
        %{credential_hash: hash, state: "unknown"}
    end
  end
end
