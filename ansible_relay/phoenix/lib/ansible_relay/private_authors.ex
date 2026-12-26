defmodule AnsibleRelay.PrivateAuthors do
  @moduledoc "Personal home sources only. Never publish a follow, issue a grant or notify an author."
  import Ecto.Query
  alias AnsibleRelay.{Repo, HostedPublicActors}

  defp sources(id) do
    from(s in "private_author_subscriptions", where: s.account_id == type(^id, :binary_id))
  end

  # Also handle preferences written against old links before self-service shipped.
  def list(id), do: Repo.all(author_query(id))

  def author_query(id) do
    from(s in sources(id),
      join: a in AnsibleRelay.Db.HostedAccount,
      on: a.id == s.account_id,
      left_join: m in AnsibleRelay.Db.LegacyAccountMapping,
      on: m.source_did == s.author_did,
      where: coalesce(m.target_did, s.author_did) != a.did,
      distinct: true,
      select: coalesce(m.target_did, s.author_did)
    )
  end

  # Executed only in the mapping transaction. No publication, follower event
  # or list of private readers is returned to the claimant.
  def retarget!(sources, target) do
    Repo.query!(
      """
      WITH previous AS (
        DELETE FROM private_author_subscriptions WHERE author_did = ANY($1::text[])
        RETURNING account_id
      )
      INSERT INTO private_author_subscriptions(account_id,author_did)
      SELECT DISTINCT account_id, $2 FROM previous WHERE account_id <> $3::uuid
      ON CONFLICT DO NOTHING
      """,
      [sources, target.did, Ecto.UUID.dump!(target.id)]
    )
  end

  def change(account, did, value) do
    # Serialize with retarget! so even a stale profile cannot resurrect the alias.
    {:ok, result} =
      Repo.transaction(fn ->
        Repo.query!("LOCK TABLE legacy_account_mappings IN SHARE MODE")
        canonical = AnsibleRelay.LegacyFollowTargets.canonical(did)
        if canonical == account.did, do: :missing, else: change_current(account, canonical, value)
      end)

    result
  end

  defp change_current(account, did, value) do
    aliases = AnsibleRelay.LegacyFollowTargets.aliases(did)
    source = from(s in sources(account.id), where: s.author_did in ^aliases)

    case value do
      :read ->
        {:ok, Repo.exists?(source)}

      false ->
        Repo.delete_all(source)
        {:ok, false}

      true ->
        if HostedPublicActors.profile(did) do
          Repo.insert_all(
            "private_author_subscriptions",
            [%{account_id: Ecto.UUID.dump!(account.id), author_did: did}],
            on_conflict: :nothing
          )

          {:ok, true}
        else
          :missing
        end
    end
  end
end
