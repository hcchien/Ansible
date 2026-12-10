defmodule AnsibleRelay.HostedPublicActorsTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Ecto.Query

  alias AnsibleRelay.{
    Repo,
    HostedCustody,
    HostedContentStore,
    HostedQualifications,
    OpStore,
    IdentityCache
  }

  alias AnsibleRelay.Db.HostedContent
  alias AnsibleRelay.Web.Router

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    :ok
  end

  defp account(handle) do
    {:ok, account} =
      HostedCustody.register(%{
        handle: handle,
        auth_method: "passkey",
        auth_subject: Ecto.UUID.generate()
      })

    account
  end

  defp get(path, params \\ %{}) do
    conn = conn(:get, path <> "?" <> URI.encode_query(params)) |> Router.call(Router.init([]))
    {conn.status, Jason.decode!(conn.resp_body)}
  end

  defp publish(account, payload) do
    assert {:ok, _} =
             HostedContentStore.write(nil, account, %{
               "entity_type" => "profile",
               "entity_id" => account.did,
               "payload" => payload
             })
  end

  test "a new account without a profile Op is searchable and has a public profile" do
    account = account("new_handle")
    assert {200, %{"items" => [actor]}} = get("/api/v1/search/actors", %{"q" => " @NEW_HANDLE "})
    assert actor["did"] == account.did
    assert actor["handle"] == "new_handle"
    assert actor["display_name"] == "new_handle"
    assert {200, ^actor} = get("/api/v1/profiles/#{account.did}")
    assert {200, %{"actors" => [^actor]}} = get("/api/v1/search", %{"q" => "new_handle"})

    assert Enum.sort(Map.keys(actor)) ==
             Enum.sort(
               ~w(did handle display_name bio avatar_url trust_tier reputation_tier public_credentials reason)
             )
  end

  test "legacy-only profile Ops are excluded from search, suggestions and profiles" do
    did = "did:key:legacy-discovery"
    IdentityCache.put(did, String.duplicate("ab", 32), "legacy-discovery")

    assert {:ok, _} =
             OpStore.append(%{
               op_id: Ecto.UUID.generate(),
               author_did: did,
               entity_type: "profile",
               entity_id: did,
               op_type: "insert",
               signature: "accepted-at-ingest",
               received_at: "2026-12-10T00:00:00Z",
               payload:
                 Base.encode64(
                   Jason.encode!(%{
                     "handle" => "legacy.elix.cool",
                     "displayName" => "Legacy",
                     "visibility" => "public"
                   })
                 )
             })

    assert %{did: ^did} = AnsibleRelay.PublicReads.profile(did)
    assert {200, %{"items" => []}} = get("/api/v1/search/actors", %{"q" => "legacy"})
    assert {200, %{"items" => []}} = get("/api/v1/suggest/follows")
    assert {200, %{"actors" => []}} = get("/api/v1/search", %{"q" => "legacy"})
    assert {404, %{"error" => "profile_not_found"}} = get("/api/v1/profiles/#{did}")
  end

  test "signed public V3 profile fields enrich accounts without replacing their identity" do
    account = account("profile_owner")

    publish(account, %{
      "displayName" => "公開名字",
      "bio" => "About",
      "avatarUrl" => "https://example.test/avatar.png",
      "handle" => "spoofed_handle",
      "auth_subject" => "private",
      "credentialTypes" => ["PassportCredential"]
    })

    assert {200, %{"items" => [actor]}} = get("/api/v1/search/actors", %{"q" => "公開名字"})
    assert actor["handle"] == "profile_owner"
    assert actor["bio"] == "About"
    assert actor["public_credentials"] == []
    refute Map.has_key?(actor, "auth_subject")
    assert {200, ^actor} = get("/api/v1/profiles/#{account.did}")
    assert {200, %{"actors" => [^actor]}} = get("/api/v1/search", %{"q" => "公開名字"})
    assert {200, %{"items" => []}} = get("/api/v1/search/actors", %{"q" => "spoofed_handle"})
  end

  test "unlisted, deleted, unsigned and mismatched-owner profile data cannot leak into discovery" do
    account = account("hidden_profile")
    publish(account, %{"displayName" => "SecretName", "bio" => "SecretBio"})

    query =
      from(p in HostedContent, where: p.entity_type == "profile" and p.entity_id == ^account.did)

    for attrs <- [
          [visibility: "unlisted"],
          [visibility: "private"],
          [deleted: true],
          [sig_verified: false],
          [author_did: "did:key:other"]
        ] do
      Repo.update_all(query,
        set: [visibility: "public", deleted: false, sig_verified: true, author_did: account.did]
      )

      Repo.update_all(query, set: attrs)
      assert {200, %{"items" => []}} = get("/api/v1/search/actors", %{"q" => "SecretName"})

      assert {200, %{"bio" => nil, "display_name" => "hidden_profile"}} =
               get("/api/v1/profiles/#{account.did}")
    end
  end

  test "public badges reflect current qualifications including expiry and revocation" do
    account = account("qualified_actor")
    assert {:ok, _} = HostedQualifications.grant(account.did, "passport_nfc", 2)
    assert {200, %{"trust_tier" => 2}} = get("/api/v1/profiles/#{account.did}")
    assert {:ok, _} = HostedQualifications.invalidate(account.did, "passport_nfc", "revoked")

    assert {200, %{"items" => [%{"trust_tier" => 0}]}} =
             get("/api/v1/search/actors", %{"q" => account.handle})

    # Cached tier deliberately stale: reads must evaluate the grant lifetime.
    Repo.update_all(from(a in AnsibleRelay.Db.HostedAccount, where: a.did == ^account.did),
      set: [
        trust_tier: 2,
        verification_grants: %{
          "passport_nfc" => %{
            "tier" => 2,
            "status" => "active",
            "expires_at" => "2020-01-01T00:00:00Z"
          }
        }
      ]
    )

    assert {200, %{"trust_tier" => 0, "reputation_tier" => "basic"}} =
             get("/api/v1/profiles/#{account.did}")

    assert {200, %{"actors" => [%{"trust_tier" => 0}]}} =
             get("/api/v1/search", %{"q" => account.handle})
  end

  test "pagination is stable and suggestions exclude the reader before applying the limit" do
    first = account("page_aaa")
    account("page_bbb")
    account("page_ccc")

    assert {200,
            %{"items" => [%{"handle" => "page_aaa"}], "has_more" => true, "next_cursor" => cursor}} =
             get("/api/v1/search/actors", %{"q" => "page_", "limit" => "1"})

    assert {200, %{"items" => items, "has_more" => false, "next_cursor" => nil}} =
             get("/api/v1/search/actors", %{"q" => "page_", "limit" => "2", "cursor" => cursor})

    assert Enum.map(items, & &1["handle"]) == ["page_bbb", "page_ccc"]

    assert {200, %{"items" => [%{"handle" => "page_bbb"}], "has_more" => true}} =
             get("/api/v1/suggest/follows", %{"reader" => first.did, "limit" => "1"})
  end

  test "wildcards are literal and malformed pagination falls back safely" do
    account("wild_card")
    account("wildxcard")

    assert {200, %{"items" => [%{"handle" => "wild_card"}]}} =
             get("/api/v1/search/actors", %{"q" => "wild_", "limit" => "oops", "cursor" => "!"})

    assert {200, %{"items" => []}} = get("/api/v1/search/actors", %{"q" => "%"})
  end
end
