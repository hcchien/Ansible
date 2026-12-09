defmodule AnsibleRelay.HostedQualifications do
  @moduledoc """
  Server-held verification grants, independent of login/session lifetime.
  Only trusted verification results and authenticated lifecycle events mutate
  grants. Reads derive effective tier/attributes without extending validity.
  No credentials, raw identity, or nullifiers are stored here.
  """
  import Ecto.Query
  alias AnsibleRelay.{Repo, ReputationTier}
  alias AnsibleRelay.Db.HostedAccount

  @sources ~w(oauth_google oauth_github sms_otp passport_nfc tw_fido legacy)
  @attributes ~w(twn_citizen age_18_plus)

  def effective(%HostedAccount{} = account, now \\ DateTime.utc_now()) do
    active =
      (account.verification_grants || %{})
      |> Map.values()
      |> Enum.filter(&active?(&1, now))

    tier = Enum.reduce(active, 0, fn grant, tier -> max(tier, grant["tier"] || 0) end)

    attributes =
      active
      |> Enum.filter(&(&1["tier"] == 2))
      |> Enum.flat_map(fn grant ->
        (grant["attributes"] || %{})
        |> Enum.filter(fn {name, validity} -> name in @attributes and active?(validity, now) end)
        |> Enum.map(&elem(&1, 0))
      end)
      |> Enum.uniq()
      |> Enum.sort()

    %{account | trust_tier: tier, verified_attributes: attributes}
  end

  def current(did) do
    case Repo.get_by(HostedAccount, did: did) do
      nil -> nil
      account -> effective(account)
    end
  end

  # Used by session responses as well as authorization, so an old account struct
  # cannot resurrect a qualification revoked since the login ceremony began.
  def refresh(%HostedAccount{did: did}), do: current(did)

  def grant(did, source, tier, opts \\ []) do
    with :ok <- validate_source_tier(source, tier),
         {:ok, expiry} <- expiry(Keyword.get(opts, :expires_at)),
         {:ok, attributes} <- attribute_grants(tier, opts, expiry) do
      record = %{
        "tier" => tier,
        "status" => "active",
        "verified_at" => DateTime.to_iso8601(DateTime.utc_now()),
        "expires_at" => expiry,
        "attributes" => attributes
      }

      mutate(did, fn grants ->
        # A fresh real verification supersedes the unscoped historical grant.
        grants =
          cond do
            source == "legacy" -> %{}
            get_in(grants, ["legacy", "tier"]) in 1..tier -> Map.delete(grants, "legacy")
            true -> grants
          end

        Map.put(grants, source, record)
      end)
    end
  end

  def clear(did), do: mutate(did, fn _ -> %{} end)

  def invalidate(did, source, status, attribute \\ nil)

  def invalidate(did, source, status, attribute)
      when source in @sources and status in ["revoked", "suspended"] and
             (is_nil(attribute) or attribute in @attributes) do
    mutate(did, fn grants ->
      # Historical qualifications cannot be attributed to a verification source;
      # invalidate that fallback conservatively on an authenticated source event.
      keys = if source == "legacy", do: [source], else: [source, "legacy"]

      Enum.reduce(keys, grants, fn key, acc ->
        case acc[key] do
          nil ->
            acc

          record ->
            record =
              if is_nil(attribute) do
                Map.put(record, "status", status)
              else
                attrs = record["attributes"] || %{}

                attrs =
                  if Map.has_key?(attrs, attribute),
                    do: Map.update!(attrs, attribute, &Map.put(&1, "status", status)),
                    else: attrs

                Map.put(record, "attributes", attrs)
              end

            Map.put(acc, key, record)
        end
      end)
    end)
  end

  def invalidate(_, _, _, _), do: {:error, :invalid_qualification_status}

  def failure_details(%HostedAccount{} = account) do
    statuses =
      (account.verification_grants || %{})
      |> Map.values()
      |> Enum.flat_map(fn grant -> [grant | Map.values(grant["attributes"] || %{})] end)
      |> Enum.map(&status(&1, DateTime.utc_now()))
      |> Enum.reject(&(&1 == "active"))
      |> Enum.uniq()
      |> Enum.sort()

    %{
      qualification_failures: statuses,
      next_action:
        if("suspended" in statuses, do: "contact_support", else: "verify_qualification")
    }
  end

  defp mutate(did, change) do
    Repo.transaction(fn ->
      account = Repo.one(from(a in HostedAccount, where: a.did == ^did, lock: "FOR UPDATE"))
      if is_nil(account), do: Repo.rollback(:not_found)
      grants = change.(account.verification_grants || %{})
      effective = effective(%{account | verification_grants: grants})

      updated =
        account
        |> HostedAccount.changeset(%{
          verification_grants: grants,
          trust_tier: effective.trust_tier,
          verified_attributes: effective.verified_attributes
        })
        |> Repo.update!()

      # Display metadata only; write authorization uses current grants directly.
      AnsibleRelay.HostedContentStore.sync_author_tier(did, updated.trust_tier)
      updated
    end)
    |> tap(fn
      {:ok, account} ->
        AnsibleRelay.DidAccountCache.put(account.did, account.public_key_hex, account.handle,
          reputation_tier: ReputationTier.from_trust_tier(account.trust_tier),
          signing_algorithm: "ed25519",
          key_version: account.key_version
        )

      _ ->
        :ok
    end)
  end

  defp validate_source_tier(source, tier) do
    if (source in ~w(oauth_google oauth_github sms_otp) and tier == 1) or
         (source in ~w(passport_nfc tw_fido) and tier == 2) or
         (source == "legacy" and tier in [1, 2]),
       do: :ok,
       else: {:error, :invalid_verification_result}
  end

  defp attribute_grants(tier, opts, default_expiry) do
    attrs = Keyword.get(opts, :verified_attributes, [])
    expiries = Keyword.get(opts, :attribute_expires_at, %{})

    if not is_list(attrs) or not is_map(expiries) or
         Enum.any?(attrs, &(&1 not in @attributes)) or (tier < 2 and attrs != []) do
      {:error, :invalid_verification_result}
    else
      Enum.reduce_while(attrs, {:ok, %{}}, fn attr, {:ok, acc} ->
        case expiry(Map.get(expiries, attr, default_expiry)) do
          {:ok, until} ->
            {:cont, {:ok, Map.put(acc, attr, %{"status" => "active", "expires_at" => until})}}

          error ->
            {:halt, error}
        end
      end)
    end
  end

  defp expiry(nil), do: {:ok, nil}
  defp expiry(%DateTime{} = time), do: {:ok, DateTime.to_iso8601(time)}

  defp expiry(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, time, _} -> expiry(time)
      _ -> {:error, :invalid_verification_expiry}
    end
  end

  defp expiry(_), do: {:error, :invalid_verification_expiry}

  defp active?(record, now), do: status(record, now) == "active"
  defp status(%{"status" => "active", "expires_at" => nil}, _now), do: "active"

  defp status(%{"status" => "active", "expires_at" => value}, now) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, time, _} -> if(DateTime.compare(time, now) == :gt, do: "active", else: "expired")
      _ -> "invalid"
    end
  end

  defp status(%{"status" => value}, _now) when value in ["revoked", "suspended"], do: value
  defp status(_, _), do: "invalid"
end
