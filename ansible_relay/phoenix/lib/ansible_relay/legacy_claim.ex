defmodule AnsibleRelay.LegacyClaim do
  @moduledoc """
  Proof of current V2 control for one hosted destination. Only an expiring
  digest is retained between requests. No source signing authority is moved.
  """
  import Ecto.Query
  alias AnsibleRelay.{Repo, ClientIntegrity, SigVerifier, LegacyAccountDataMigration}
  alias AnsibleRelay.Db.{HostedSession, LegacyAccountMapping, IdentityAnchor}
  alias AnsibleRelay.Identity.{AnchorStore, MigrationStore}

  @platforms %{
    "ios" => {"ios_app_attest", "APP_ATTEST_VERIFIED"},
    "android" => {"android_play_integrity", "MEETS_DEVICE_INTEGRITY"}
  }

  def receipts(target) do
    Repo.all(
      from(m in LegacyAccountMapping,
        where: m.target_did == ^target,
        order_by: [desc: m.completed_at],
        select: %{source_did: m.source_did, completed_at: m.completed_at}
      )
    )
  end

  def request(session, %{"step" => step, "source_did" => source, "target_did" => target} = params)
      when step in ~w(start preview apply) and is_binary(source) and byte_size(source) in 10..255 do
    with true <-
           target == session.did and target != source and
             Regex.match?(~r/^did:elix:[a-zA-Z0-9]+$/, source),
         {platform, verdict} <- @platforms[session.client_type],
         true <- session.integrity_platform == platform,
         {:ok, anchor} <- active(source) do
      if step == "start" do
        {:ok, issue(session, anchor, "preview", "-")}
      else
        with {:ok, payload} <- consume(session, anchor, step, params),
             sig when is_binary(sig) and byte_size(sig) in 128..144 <- params["signature"],
             true <-
               SigVerifier.verify_identity(
                 anchor.identity_key_algorithm || "ed25519",
                 anchor.identity_key,
                 payload,
                 sig
               ),
             {:ok, %{platform: ^platform, verdict: ^verdict, action: "legacy_claim"}} <-
               ClientIntegrity.verify(params["client_integrity"], "legacy_claim") do
          migrate(session, anchor, step, params)
        else
          {:error, reason} -> {:error, reason}
          {:error, _, _} -> {:error, :integrity_required}
          _ -> {:error, :invalid_source_proof}
        end
      end
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :claim_not_available}
    end
  end

  def request(_, _), do: {:error, :invalid_claim}

  defp active(did) do
    with {:ok, ^did} <- MigrationStore.canonical_did_result(did),
         {:ok, _} <- AnchorStore.get_chain(did),
         %IdentityAnchor{} = a <- AnchorStore.active_anchor(did),
         false <-
           Repo.exists?(from(i in IdentityAnchor, where: i.did == ^did and i.state == "pending")) do
      {:ok, a}
    else
      _ -> {:error, :source_not_active}
    end
  end

  defp message(step, source, target, nonce, expiry, snapshot) do
    Enum.join(
      ["elix.legacy-account-claim.v1", step, source, target, nonce, expiry, snapshot],
      "\n"
    )
  end

  defp digest(session, anchor, payload) do
    :crypto.hash(
      :sha256,
      :erlang.term_to_binary({session.token_hash, anchor.anchor_cid, payload})
    )
  end

  defp issue(session, anchor, step, snapshot) do
    now = System.system_time(:second)
    expiry = now + 300
    nonce = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    payload = message(step, anchor.did, session.did, nonce, expiry, snapshot)
    Repo.delete_all(from(c in "legacy_claim_challenges", where: c.expires_at <= ^now))

    Repo.insert_all("legacy_claim_challenges", [
      %{digest: digest(session, anchor, payload), expires_at: expiry}
    ])

    %{
      step: step,
      source_did: anchor.did,
      target_did: session.did,
      nonce: nonce,
      expires_at: expiry,
      snapshot: snapshot
    }
  end

  defp consume(session, anchor, step, %{
         "nonce" => nonce,
         "expires_at" => expiry,
         "snapshot" => snapshot
       })
       when is_binary(nonce) and byte_size(nonce) == 43 and is_integer(expiry) and
              is_binary(snapshot) and byte_size(snapshot) <= 64 do
    payload = message(step, anchor.did, session.did, nonce, expiry, snapshot)
    hash = digest(session, anchor, payload)
    now = System.system_time(:second)

    case Repo.delete_all(
           from(c in "legacy_claim_challenges", where: c.digest == ^hash and c.expires_at > ^now)
         ) do
      {1, _} -> {:ok, payload}
      _ -> {:error, :expired_or_replayed}
    end
  end

  defp consume(_, _, _, _), do: {:error, :invalid_claim}

  # Revalidate the exact current authority and destination inside the mapping
  # transaction. A matching handle or an old alias alone never proves ownership.
  def authorize!({session, anchor, expiry}, sources, target) do
    authorized = Enum.sort([anchor.did | MigrationStore.aliases_for(anchor.did)])
    now = DateTime.utc_now()

    valid =
      Repo.one(
        from(s in HostedSession,
          where:
            s.token_hash == ^session.token_hash and
              s.account_id == ^target.id and s.did == ^target.did and is_nil(s.revoked_at) and
              s.expires_at > ^now,
          select: s.did,
          lock: "FOR SHARE"
        )
      )

    unless valid == target.did and DateTime.to_unix(now) < expiry and
             active(anchor.did) == {:ok, anchor} and
             sources == authorized and
             not Enum.any?([target.did | sources], &AnchorStore.frozen?/1),
           do: Repo.rollback(:claim_conflict)
  end

  defp migrate(session, anchor, step, params) do
    consent =
      "self-claim:v1:" <>
        Base.encode16(:crypto.hash(:sha256, anchor.anchor_cid <> ":" <> session.did),
          case: :lower
        )

    opts = [
      v2_handle: anchor.handle,
      v3_id: session.did,
      consent_ref: consent,
      claim: {session, anchor, params["expires_at"]},
      apply: step == "apply",
      expected_fingerprint: params["snapshot"]
    ]

    case LegacyAccountDataMigration.run(opts) do
      {:ok, %{mode: "already_completed"}} ->
        {:ok, %{step: "complete", target_did: session.did, source_did: anchor.did}}

      {:ok, %{mode: "apply"}} ->
        {:ok, %{step: "complete", target_did: session.did, source_did: anchor.did}}

      {:ok, summary} ->
        challenge = issue(session, anchor, "apply", summary.fingerprint)

        {:ok,
         Map.merge(challenge, %{
           publications: Enum.sum(Map.values(summary.publications)),
           outgoing_follows: summary.outgoing_follows,
           skipped: Enum.sum(Map.values(summary.skipped))
         })}

      {:error, :dry_run_fingerprint_mismatch} ->
        {:error, :snapshot_changed}

      {:error, _} ->
        {:error, :claim_conflict}
    end
  end
end
