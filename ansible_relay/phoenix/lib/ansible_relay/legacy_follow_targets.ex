defmodule AnsibleRelay.LegacyFollowTargets do
  @moduledoc "Follow target aliases only. Never resolve a signer, session or owner through this module."
  import Ecto.Query
  alias AnsibleRelay.Repo
  alias AnsibleRelay.Db.{LegacyAccountMapping, ReadFollowEdge}

  def canonical(did) when is_binary(did) do
    case Repo.get(LegacyAccountMapping, did) do
      nil -> did
      mapping -> mapping.target_did
    end
  end

  def canonical(did), do: did

  def canonical_list([]), do: []

  def canonical_list(dids) do
    mapped =
      Repo.all(
        from(m in LegacyAccountMapping,
          where: m.source_did in ^dids,
          select: {m.source_did, m.target_did}
        )
      )
      |> Map.new()

    Enum.map(dids, &Map.get(mapped, &1, &1)) |> Enum.uniq()
  end

  def aliases(did) do
    target = canonical(did)

    [
      target
      | Repo.all(
          from(m in LegacyAccountMapping,
            where: m.target_did == ^target,
            select: m.source_did
          )
        )
    ]
    |> Enum.uniq()
  end

  def project(follower, target, deleted, created_at) do
    canonical = canonical(target)
    targets = aliases(canonical)

    from(e in ReadFollowEdge, where: e.follower_did == ^follower and e.author_did in ^targets)
    |> Repo.delete_all()

    unless deleted or follower == canonical do
      Repo.insert!(
        %ReadFollowEdge{follower_did: follower, author_did: canonical, created_at: created_at},
        on_conflict: :nothing,
        conflict_target: [:follower_did, :author_did]
      )
    end

    :ok
  end
end
