defmodule AnsibleRelay.PrivateAuthors do
  @moduledoc "Personal home sources only. Never publish a follow, issue a grant or notify an author."
  import Ecto.Query
  alias AnsibleRelay.{Repo, HostedPublicActors}

  defp sources(id) do
    from(s in "private_author_subscriptions", where: s.account_id == type(^id, :binary_id))
  end

  def list(id), do: Repo.all(from(s in sources(id), select: s.author_did))

  def change(account, did, value) do
    source = from(s in sources(account.id), where: s.author_did == ^did)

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
            [%{account_id: Ecto.UUID.dump!(account.id), author_did: did}], on_conflict: :nothing)

          {:ok, true}
        else
          :missing
        end
    end
  end
end
