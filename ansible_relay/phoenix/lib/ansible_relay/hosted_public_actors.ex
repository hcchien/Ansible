defmodule AnsibleRelay.HostedPublicActors do
  @moduledoc "Public V3 account discovery, independent of legacy profile Ops."
  import Ecto.Query
  alias AnsibleRelay.{Repo, HostedQualifications, ReputationTier}
  alias AnsibleRelay.Db.{HostedAccount, HostedContent}

  def search(params) do
    term =
      params
      |> Map.get("q", "")
      |> String.trim()
      |> String.trim_leading("@")
      |> String.slice(0, 200)

    pattern = "%" <> escape_like(term) <> "%"
    limit = page_limit(params["limit"])

    query =
      from([a, p] in public_accounts(),
        where:
          ilike(a.handle, ^pattern) or ilike(fragment("?->>'displayName'", p.payload), ^pattern),
        order_by: [asc: a.handle],
        limit: ^(limit + 1)
      )

    query =
      case params["reader"] do
        did when is_binary(did) and did != "" -> from([a, _] in query, where: a.did != ^did)
        _ -> query
      end

    query =
      case decode_cursor(params["cursor"]) do
        nil -> query
        handle -> from([a, _] in query, where: a.handle > ^handle)
      end

    rows = Repo.all(query)
    items = rows |> Enum.take(limit) |> Enum.map(&present/1)
    more = length(rows) > limit
    cursor = if more, do: Base.url_encode64(List.last(items).handle, padding: false)
    %{items: items, has_more: more, next_cursor: cursor}
  end

  def profile(did) do
    did = AnsibleRelay.LegacyFollowTargets.canonical(did)

    case Repo.one(from([a, _] in public_accounts(), where: a.did == ^did)) do
      nil -> legacy_profile(did)
      row -> present(row)
    end
  end

  # A migrated public byline is not an account claim. Use the same proof,
  # moderation and board checks as the timeline; never read private profile Ops.
  defp legacy_profile(did) do
    case AnsibleRelay.ReadModel.Queries.public_byline(did) do
      nil ->
        nil

      handle ->
        %{
          did: did,
          handle: handle,
          display_name: handle,
          bio: nil,
          avatar_url: nil,
          trust_tier: 0,
          reputation_tier: "basic",
          public_credentials: [],
          reason: "public_byline"
        }
    end
  end

  defp public_accounts do
    from(a in HostedAccount,
      left_join: p in HostedContent,
      on:
        p.entity_type == "profile" and p.entity_id == a.did and p.author_did == a.did and
          p.deleted == false and p.sig_verified == true and p.visibility == "public",
      select: {struct(a, [:did, :handle, :verification_grants]), p.payload}
    )
  end

  defp present({account, payload}) do
    account = HostedQualifications.effective(account)
    payload = payload || %{}

    # An explicit public allowlist: never serialize the account, its grants,
    # login identifiers, keys, or arbitrary profile payload fields.
    %{
      did: account.did,
      handle: account.handle,
      display_name: public_string(payload["displayName"]) || account.handle,
      bio: public_string(payload["bio"]),
      avatar_url: public_string(payload["avatarUrl"]),
      trust_tier: account.trust_tier,
      reputation_tier: ReputationTier.from_trust_tier(account.trust_tier),
      public_credentials: [],
      reason: "hosted_account"
    }
  end

  defp public_string(value) when is_binary(value), do: value
  defp public_string(_), do: nil
  defp page_limit(value) when is_integer(value), do: value |> max(1) |> min(50)

  defp page_limit(value) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} -> page_limit(number)
      _ -> 20
    end
  end

  defp page_limit(_), do: 20

  defp decode_cursor(value) when is_binary(value) do
    case Base.url_decode64(value, padding: false) do
      {:ok, handle} -> if String.valid?(handle), do: handle
      _ -> nil
    end
  end

  defp decode_cursor(_), do: nil

  defp escape_like(value) do
    value
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end
end
