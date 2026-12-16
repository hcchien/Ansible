defmodule AnsibleRelay.ExploreLookupTest do
  use ExUnit.Case, async: false
  alias AnsibleRelay.{Repo, ForumHost.PostingGate, ForumHost.Store}

  test "batch lookup preserves canonical, hosted and composite resolution with one board query" do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)

    boards =
      for i <- 1..10 do
        {:ok, b} =
          Store.create_board(%{
            intent_id: Ecto.UUID.generate(),
            author_did: "did:elix:test",
            title: "Explore #{i}",
            description: "",
            tags: [],
            posting_policy: %{"min_post_tier" => 0}
          })

        b
      end

    ids =
      Enum.flat_map(boards, fn b ->
        [
          b.hosted_board_id,
          to_string(b.board_id),
          "node_#{b.board_id}",
          "node_#{b.hosted_board_id}"
        ]
      end) ++ ["missing", "unknown_0"]

    expected = Map.new(ids, &{&1, PostingGate.get_board(&1)})
    ref = make_ref()

    handler = fn _, _, meta, pid ->
      if meta.source == "forum_host_boards", do: send(pid, :board_read)
    end

    :telemetry.attach(ref, [:ansible_relay, :repo, :query], handler, self())
    on_exit(fn -> :telemetry.detach(ref) end)
    actual = PostingGate.get_boards(ids)
    for {id, board} <- expected, do: assert(actual[id] == board)
    assert_received :board_read
    refute_received :board_read

    b = hd(boards)
    next = b.access_policy_version + 1

    Repo.insert!(%AnsibleRelay.Db.ForumHostBoardPolicyVersion{
      hosted_board_id: b.hosted_board_id,
      version: next,
      policy_hash: "fixture",
      actor_did: "did:elix:test",
      effective_at: DateTime.add(DateTime.utc_now(), -1),
      canonical_policy: %{
        "access_policy" => b.access_policy,
        "content_visibility" => b.content_visibility,
        "federation_policy" => b.federation_policy
      }
    })

    refreshed = PostingGate.get_boards(ids)
    assert refreshed[b.hosted_board_id].access_policy_version == next
    assert refreshed["node_#{b.board_id}"] == refreshed[b.hosted_board_id]
    assert PostingGate.get_board(b.hosted_board_id).access_policy_version == next
  end
end
