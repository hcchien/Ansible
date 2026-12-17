defmodule AnsibleRelay.ConsensusWitnessTest do
  use ExUnit.Case, async: true

  alias AnsibleRelay.Consensus.Witness

  test "requires a fresh reply signed for this request and accepting only requested subjects" do
    secret = :binary.copy(<<1>>, 32)
    did = "did:elix:z" <> String.duplicate("a", 52)
    other_did = "did:elix:z" <> String.duplicate("b", 51) <> "a"
    raw = Jason.encode!(%{nonce: "request", issued_at: 100, active: [did]})

    sign = fn body ->
      :crypto.mac(:hmac, :sha256, secret, "elix:cv:consensus-response:v1:" <> body)
      |> Base.url_encode64(padding: false)
    end

    assert Witness.verify_response(raw, sign.(raw), secret, "request", [did], 100) ==
             {:ok, MapSet.new([did])}

    assert Witness.verify_response(raw, sign.(raw), secret, "different", [did], 100) == :error
    assert Witness.verify_response(raw, sign.(raw), secret, "request", [did], 116) == :error
    assert Witness.verify_response(raw, sign.(raw), secret, "request", [other_did], 100) == :error

    assert Witness.verify_response(raw <> " ", sign.(raw), secret, "request", [did], 100) ==
             :error

    negative = Jason.encode!(%{nonce: "request", issued_at: 100, active: []})

    assert Witness.verify_response(negative, sign.(negative), secret, "request", [did], 100) ==
             {:ok, MapSet.new()}
  end
end
