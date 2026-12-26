defmodule AnsibleRelay.LegacyClaimTest do
  use ExUnit.Case, async: false
  use Plug.Test
  import Ecto.Query

  alias AnsibleRelay.{
    Repo,
    IdentityCache,
    OpStore,
    HostedCustody,
    PrivateAuthors,
    ClientIntegrity,
    LegacyClaim
  }

  alias AnsibleRelay.Identity.AnchorStore
  alias AnsibleRelay.Db.{LegacyAccountMapping, IdentityAccountFreeze, ReadFollowEdge}
  alias AnsibleRelay.Web.Router
  alias AnsibleRelay.ReadModel.Queries

  defmodule Attestation do
    def verify(%{"platform" => platform}, %{action: action}, _) do
      {:ok, %{platform: platform, action: action, verdict: "APP_ATTEST_VERIFIED"}}
    end
  end

  defp sign(key, msg),
    do: :crypto.sign(:eddsa, :none, msg, [key, :ed25519]) |> Base.encode16(case: :lower)

  defp account do
    id = System.unique_integer([:positive])

    {:ok, a} =
      HostedCustody.register(%{
        handle: "claim_#{id}",
        auth_method: "email",
        auth_subject: "claim-#{id}@example.test"
      })

    a
  end

  defp publish(c, type, id, payload) do
    op = %{
      op_id: "claim-#{System.unique_integer([:positive])}",
      author_did: c.did,
      entity_type: type,
      entity_id: id,
      op_type: "insert",
      payload: Base.encode64(Jason.encode!(payload)),
      received_at: "2026-09-01T01:02:03Z"
    }

    assert {:ok, _} =
             OpStore.append(
               Map.put(
                 op,
                 :signature,
                 sign(c.key, HostedCustody.canonical_op_signing_payload(op))
               )
             )
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    saved = Application.fetch_env(:ansible_relay, :client_integrity)

    on_exit(fn ->
      case saved do
        {:ok, v} -> Application.put_env(:ansible_relay, :client_integrity, v)
        :error -> Application.delete_env(:ansible_relay, :client_integrity)
      end
    end)

    Application.put_env(:ansible_relay, :client_integrity,
      enabled: true,
      verifiers: %{"ios_app_attest" => Attestation}
    )

    {pub, key} = :crypto.generate_key(:eddsa, :ed25519)
    hex = Base.encode16(pub, case: :lower)
    handle = "claim#{System.unique_integer([:positive])}.elix.cool"
    did = AnsibleRelay.DidElix.derive(hex, handle)

    a = %{
      "type" => "io.trisaura.identity.anchor",
      "schema_version" => 1,
      "did" => did,
      "handle" => handle,
      "identity_key" => hex,
      "also_known_as" => [],
      "custody_class" => "software",
      "devices" => [],
      "prev_anchor_cid" => nil,
      "reason" => "initial",
      "created_at" => "2026-06-13T09:00:00.000Z"
    }

    AnchorStore.submit(Map.put(a, "sig", sign(key, AnchorStore.canonical_body(a))))
    assert {:ok, _} = AnchorStore.get_chain(did)
    IdentityCache.put(did, hex, handle)
    target = account()
    {:ok, s} = HostedCustody.create_session(target, "ios", "ios_app_attest")
    c = %{did: did, key: key, target: target, token: s.token}
    publish(c, "profile", "profile-#{did}", %{"handle" => handle})
    publish(c, "note", "legacy-note", %{"content" => "original", "visibility" => "public"})
    c
  end

  defp post(c, body) do
    conn =
      conn(:post, "/api/v3/legacy-claim", Jason.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer " <> c.token)
      |> Router.call(Router.init([]))

    Jason.decode!(conn.resp_body)
  end

  defp start(c), do: post(c, %{step: "start", source_did: c.did, target_did: c.target.did})

  defp signed(c, p) do
    assert p["step"] in ["preview", "apply"], inspect(p)

    msg =
      Enum.join(
        [
          "elix.legacy-account-claim.v1"
          | Enum.map(~w(step source_did target_did nonce expires_at snapshot), &Map.fetch!(p, &1))
        ],
        "\n"
      )

    {:ok, ch} = ClientIntegrity.issue_challenge("ios_app_attest", "legacy_claim")

    Map.merge(p, %{
      "signature" => sign(c.key, msg),
      "client_integrity" => %{"platform" => "ios_app_attest", "challenge_id" => ch.challenge_id}
    })
  end

  defp preview(c), do: post(c, signed(c, start(c)))

  test "only the current session can preview and confirm, preserving private readers without events",
       c do
    reader = account()

    old_only = account()

    for owner <- [reader, old_only, c.target] do
      Repo.insert_all("private_author_subscriptions", [
        %{account_id: Ecto.UUID.dump!(owner.id), author_did: c.did}
      ])
    end

    assert {:ok, true} = PrivateAuthors.change(reader, c.target.did, true)
    p = preview(c)
    assert %{"step" => "apply", "publications" => 1} = p
    assert Repo.get(LegacyAccountMapping, c.did) == nil
    assert length(PrivateAuthors.list(reader.id)) == 2
    proof = signed(c, p)
    assert %{"step" => "complete"} = post(c, proof)
    assert %{"error" => "expired_or_replayed"} = post(c, proof)
    assert [%{source_did: id}] = LegacyClaim.receipts(c.target.did)
    assert id == c.did

    status =
      conn(:get, "/api/v3/legacy-claim")
      |> put_req_header("authorization", "Bearer " <> c.token)
      |> Router.call(Router.init([]))

    assert status.status == 200
    assert get_resp_header(status, "cache-control") == ["private, no-store"]

    assert %{"claims" => [%{"source_did" => ^id}], "target_did" => target} =
             Jason.decode!(status.resp_body)

    assert target == c.target.did
    refute status.resp_body =~ reader.did
    refute status.resp_body =~ old_only.did
    assert PrivateAuthors.list(old_only.id) == [c.target.did]
    assert PrivateAuthors.list(reader.id) == [c.target.did]
    assert PrivateAuthors.list(c.target.id) == []
    assert Repo.aggregate(ReadFollowEdge, :count) == 0
    assert AnsibleRelay.HostedPublicActors.profile(c.did).did == c.target.did

    assert [%{entity_id: "legacy-note"}] =
             AnsibleRelay.ReadModel.Queries.for_authors([c.did, c.target.did]).items

    assert Repo.all(from(s in "private_author_subscriptions", select: s.author_did)) ==
             [c.target.did, c.target.did]

    assert {:ok, false} = PrivateAuthors.change(old_only, c.target.did, false)

    Repo.insert_all("private_author_subscriptions", [
      %{account_id: Ecto.UUID.dump!(reader.id), author_did: c.did}
    ])

    assert PrivateAuthors.list(reader.id) == [c.target.did]
    assert {:ok, true} = PrivateAuthors.change(reader, c.did, :read)
    assert {:ok, false} = PrivateAuthors.change(reader, c.did, false)
    AnsibleRelay.AbuseDetector.reset()
    assert %{"step" => "complete"} = preview(c)
    assert PrivateAuthors.list(reader.id) == []
  end

  test "claimed comments remain in the thread, never standalone feed entries", c do
    reader = account()

    publish(c, "comment", "legacy-comment", %{
      "threadId" => "legacy-note",
      "targetId" => "legacy-note",
      "content" => "reply-only-marker"
    })

    Repo.insert_all("private_author_subscriptions", [
      %{account_id: Ecto.UUID.dump!(reader.id), author_did: c.did}
    ])

    assert %{"publications" => 2} = review = preview(c)
    assert %{"step" => "complete"} = post(c, signed(c, review))
    authors = PrivateAuthors.list(reader.id)
    assert authors == [c.target.did]

    for page <- [
          Queries.explore(),
          Queries.personal_home(reader, limit: 1),
          Queries.for_authors([c.did]),
          Queries.for_authors(authors)
        ] do
      assert [%{entity_id: "legacy-note", comment_count: 1}] = page.items
      refute page.has_more
    end

    assert Queries.search("reply-only-marker").posts == []
    assert %{thread_id: "legacy-note"} = Queries.content("comment", "legacy-comment")

    assert Enum.any?(
             Queries.thread_feed("legacy-note").items,
             &(&1.entity_id == "legacy-comment")
           )
  end

  test "wrong key, wrong account, replay, missing integrity and expiry fail closed", c do
    p = start(c)
    {:ok, s} = HostedCustody.create_session(c.target, "ios", "ios_app_attest")
    assert %{"error" => "expired_or_replayed"} = post(%{c | token: s.token}, signed(c, p))
    assert %{"error" => "claim_not_available"} = post(c, Map.put(p, "target_did", account().did))

    assert %{"error" => "invalid_source_proof"} =
             post(c, Map.put(signed(c, p), "signature", String.duplicate("0", 128)))

    assert %{"error" => "expired_or_replayed"} = post(c, signed(c, p))
    AnsibleRelay.AbuseDetector.reset()
    assert %{"error" => _} = post(c, Map.delete(signed(c, start(c)), "client_integrity"))
    proof = signed(c, start(c))
    Repo.update_all(from(ch in "legacy_claim_challenges"), set: [expires_at: 0])
    assert %{"error" => "expired_or_replayed"} = post(c, proof)
    assert Repo.get(LegacyAccountMapping, c.did) == nil
  end

  test "snapshot changes and freezes cannot partially commit", c do
    proof = signed(c, preview(c))
    publish(c, "note", "later", %{"content" => "later"})
    assert %{"error" => "snapshot_changed"} = post(c, proof)
    AnsibleRelay.AbuseDetector.reset()
    second = signed(c, preview(c))
    Repo.insert!(%IdentityAccountFreeze{did: c.did, frozen_at: DateTime.utc_now()})
    assert %{"error" => "source_not_active"} = post(c, second)
    assert Repo.get(LegacyAccountMapping, c.did) == nil
  end
end
