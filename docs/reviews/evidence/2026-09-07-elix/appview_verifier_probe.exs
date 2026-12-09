# Local-only audit: expose the existing private verifier on a renamed copy.
# No application startup, database writes, or remote requests.
source = File.read!("lib/ansible_appview/ingest/folder.ex")
source = source
  |> String.replace("defmodule AnsibleAppview.Ingest.Folder do", "defmodule ElixAuditFolder do")
  |> String.replace("defp verify(op) do", "def verify(op) do")
Code.compile_string(source)

defmodule ElixAuditCanonical do
  def encode(map) when is_map(map) do
    "{" <> (map |> Enum.sort_by(fn {k, _} -> k end) |> Enum.map_join(",", fn {k, v} -> Jason.encode!(k) <> ":" <> encode(v) end)) <> "}"
  end
  def encode(list) when is_list(list), do: "[" <> Enum.map_join(list, ",", &encode/1) <> "]"
  def encode(value), do: Jason.encode!(value)
end

{public_key, private_key} = :crypto.generate_key(:eddsa, :ed25519)
operation = %{"operation_id" => "audit-local-only", "author_did" => "did:elix:audit-unbound-author", "entity_type" => "note", "entity_id" => "audit-entity", "body" => "signed operation body"}
hash = :crypto.hash(:sha256, ElixAuditCanonical.encode(operation)) |> Base.encode16(case: :lower)
receipt = %{"operation_hash" => hash, "public_key_hex" => Base.encode16(public_key, case: :lower), "signature" => :crypto.sign(:eddsa, :none, hash, [private_key, :ed25519]) |> Base.encode16(case: :lower)}
payload = %{"visibility" => "public", "body" => "different projected body", "web_operation" => operation, "web_operation_hash" => hash, "web_host_receipt" => receipt, "web_author_proof" => %{"scheme" => "webauthn-p256-sha256", "user_present" => true, "user_verified" => true, "operation_hash" => hash}}
op = %{"op_id" => "audit-local-only", "author_did" => operation["author_did"], "entity_type" => "note", "entity_id" => "audit-entity", "op_type" => "insert", "payload" => Base.encode64(Jason.encode!(payload)), "signature" => "invalid", "public_key_hex" => "invalid"}
IO.inspect(ElixAuditFolder.verify(op), label: "web receipt with no actual WebAuthn assertion and mismatched body")
control_payload = Base.encode64(Jason.encode!(Map.delete(payload, "web_author_proof")))
IO.inspect(ElixAuditFolder.verify(Map.put(op, "payload", control_payload)), label: "control without web proof")
normal = Map.put(op, "payload", Base.encode64(Jason.encode!(%{"visibility" => "public", "body" => "audit"}))) |> Map.put("public_key_hex", Base.encode16(public_key, case: :lower))
normal = Map.put(normal, "signature", :crypto.sign(:eddsa, :none, AnsibleAppview.SigningPayload.build(normal), [private_key, :ed25519]) |> Base.encode16(case: :lower))
IO.inspect(ElixAuditFolder.verify(normal), label: "arbitrary DID with self-supplied signing key and no anchor")
