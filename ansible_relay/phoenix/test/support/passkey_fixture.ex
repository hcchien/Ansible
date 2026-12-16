defmodule AnsibleRelay.PasskeyFixture do
  @moduledoc "Synthetic WebAuthn authenticator for V3 integration tests."
  defp b64(x), do: Base.url_encode64(x, padding: false)
  defp bytes(x), do: %CBOR.Tag{tag: :bytes, value: x}

  def build_registration_credential(challenge_b64, origin \\ "https://elix.cool") do
    {<<4, x::binary-size(32), y::binary-size(32)>>, priv_key} =
      :crypto.generate_key(:ecdh, :secp256r1)

    cred_id = :crypto.strong_rand_bytes(32)
    cose = CBOR.encode(%{1 => 2, 3 => -7, -1 => 1, -2 => bytes(x), -3 => bytes(y)})

    # UP + UV + AT flags (0x45), sign_count = 0, aaguid = 16 zero bytes
    auth_data =
      :crypto.hash(:sha256, "elix.cool") <>
        <<0x45, 0::32, 0::128, byte_size(cred_id)::16>> <> cred_id <> cose

    attestation =
      CBOR.encode(%{"fmt" => "none", "attStmt" => %{}, "authData" => bytes(auth_data)})

    client_data =
      Jason.encode!(%{
        type: "webauthn.create",
        challenge: challenge_b64,
        origin: origin,
        crossOrigin: false
      })

    credential = %{
      "id" => b64(cred_id),
      "rawId" => b64(cred_id),
      "type" => "public-key",
      "response" => %{
        "attestationObject" => b64(attestation),
        "clientDataJSON" => b64(client_data),
        "transports" => ["hybrid", "internal"]
      }
    }

    %{cred_id: cred_id, priv_key: priv_key, credential: credential}
  end

  def build_assertion_credential(
        cred_id,
        priv_key,
        challenge_b64,
        sign_count,
        origin \\ "https://elix.cool"
      ) do
    client_data =
      Jason.encode!(%{
        type: "webauthn.get",
        challenge: challenge_b64,
        origin: origin,
        crossOrigin: false
      })

    # UP + UV flags (0x05)
    auth_data = :crypto.hash(:sha256, "elix.cool") <> <<0x05, sign_count::32>>

    signature =
      :crypto.sign(:ecdsa, :sha256, auth_data <> :crypto.hash(:sha256, client_data), [
        priv_key,
        :secp256r1
      ])

    %{
      "id" => b64(cred_id),
      "rawId" => b64(cred_id),
      "type" => "public-key",
      "response" => %{
        "authenticatorData" => b64(auth_data),
        "clientDataJSON" => b64(client_data),
        "signature" => b64(signature)
      }
    }
  end
end
