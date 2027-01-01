defmodule AnsibleRelay.Web.Router do
  use Plug.Router
  plug(Plug.Logger)
  plug(:put_cors_headers)
  plug(AnsibleRelay.Web.Plugs.RequireProtocolVersion)
  plug(:match)

  plug(Plug.Parsers,
    parsers: [:json],
    length: 8_000_000,
    pass: ["application/json"],
    json_decoder: Jason,
    body_reader: {AnsibleRelay.Web.RawBodyReader, :read_body, []}
  )

  plug(:dispatch)

  options _ do
    send_resp(conn, 204, "")
  end

  # Liveness: cheap, no I/O — safe for a fast TCP/startup probe.
  get "/health" do
    send_json(conn, 200, %{
      status: "ok",
      relay: "ansible_relay",
      version: "0.1.0",
      content_storage: "direct"
    })
  end

  # Readiness: cheap DB ping so a dead/exhausted pool reports unhealthy and the
  # load balancer stops routing to this instance. Kept separate from /health so
  # the liveness probe never fails on a transient DB blip.
  get "/readyz" do
    case db_ready?() do
      :ok ->
        send_json(conn, 200, %{status: "ready", relay: "ansible_relay"})

      {:error, reason} ->
        send_json(conn, 503, %{status: "unavailable", reason: reason})
    end
  end

  # Phase 0 — Observability baseline (G17): Prometheus metrics scrape target.
  # Deliberately outside /api/* so the protocol-version plug never gates it.
  get "/metrics" do
    conn
    |> Plug.Conn.put_resp_content_type("text/plain; version=0.0.4")
    |> Plug.Conn.send_resp(200, AnsibleRelay.Metrics.render())
  end

  # Phase 0 — API versioning: advertise the protocol versions this relay
  # speaks so clients can detect upgrade requirements before they break.
  get "/api/v1/meta" do
    send_json(conn, 200, %{
      service: "ansible_relay",
      version: "0.1.0",
      protocol: AnsibleRelay.Protocol.advertisement()
    })
  end

  get "/api/v1/discovery" do
    AnsibleRelay.Web.Controllers.RelayDiscoveryController.show(conn, conn.query_params)
  end

  # ActivityPub discovery and relay-owned actor endpoints
  get "/.well-known/webfinger" do
    AnsibleRelay.Web.Controllers.ActivityPubController.webfinger(conn, conn.query_params)
  end

  # OS universal-link association files (outbound sharing loop). Fail-closed:
  # 404 until the app identifiers are configured via environment variables.
  get "/.well-known/apple-app-site-association" do
    AnsibleRelay.Web.Controllers.AppAssociationController.apple(conn, %{})
  end

  # Apple also probes the pre-iOS-9.3 root path; serve the same document.
  get "/apple-app-site-association" do
    AnsibleRelay.Web.Controllers.AppAssociationController.apple(conn, %{})
  end

  get "/.well-known/assetlinks.json" do
    AnsibleRelay.Web.Controllers.AppAssociationController.android(conn, %{})
  end

  get "/users/:actor" do
    AnsibleRelay.Web.Controllers.ActivityPubController.actor(conn, %{"actor" => actor})
  end

  post "/users/:actor/inbox" do
    AnsibleRelay.Web.Controllers.ActivityPubController.inbox(conn, %{"actor" => actor})
  end

  get "/users/:actor/outbox" do
    AnsibleRelay.Web.Controllers.ActivityPubController.outbox(conn, %{"actor" => actor})
  end

  get "/users/:actor/followers" do
    AnsibleRelay.Web.Controllers.ActivityPubController.followers(conn, %{"actor" => actor})
  end

  get "/objects/:publication_id" do
    AnsibleRelay.Web.Controllers.ActivityPubController.object(conn, %{
      "publication_id" => publication_id
    })
  end

  get "/api/v1/federation/inbound" do
    AnsibleRelay.Web.Controllers.ActivityPubController.inbound_delta(conn, conn.query_params)
  end

  # Self-certifying identity anchor (the legacy ZKP challenge/anchor flow was
  # retired in favour of did:elix + this self-certifying object).
  get "/api/v1/identity/rotation/capabilities" do
    send_resp(conn, 200, Jason.encode!(%{"supersedes_pending_recovery" => true}))
  end

  post "/api/v1/identity/rotation/safe" do
    if conn.body_params["reason"] == "rotation" do
      AnsibleRelay.Web.Controllers.IdentityAnchorController.submit(conn, conn.body_params)
    else
      send_resp(conn, 422, Jason.encode!(%{"error" => "invalid_rotation"}))
    end
  end

  post "/api/v1/identity/anchor" do
    AnsibleRelay.Web.Controllers.IdentityAnchorController.submit(conn, conn.body_params)
  end

  post "/api/v1/identity/anchor/promote" do
    AnsibleRelay.Web.Controllers.IdentityAnchorController.promote(conn, conn.body_params)
  end

  post "/api/v1/identity/anchor/veto" do
    AnsibleRelay.Web.Controllers.IdentityAnchorController.veto(conn, conn.body_params)
  end

  post "/api/v1/identity/recovery-codes" do
    AnsibleRelay.Web.Controllers.IdentityRecoveryController.configure_codes(
      conn,
      conn.body_params
    )
  end

  get "/api/v1/identity/recovery-codes/:did/status" do
    AnsibleRelay.Web.Controllers.IdentityRecoveryController.code_status(conn, %{"did" => did})
  end

  post "/api/v1/identity/recovery-code/recover" do
    AnsibleRelay.Web.Controllers.IdentityRecoveryController.recover_with_code(
      conn,
      conn.body_params
    )
  end

  get "/api/v1/identity/anchor/:did/devices" do
    AnsibleRelay.Web.Controllers.IdentityRecoveryController.devices(conn, %{"did" => did})
  end

  get "/api/v1/identity/anchor/:did/audit" do
    AnsibleRelay.Web.Controllers.IdentityRecoveryController.audit(conn, %{"did" => did})
  end

  # NOTE: declared before the :did route so "pending" is not captured as a DID
  # path segment (Plug matches in definition order).
  get "/api/v1/identity/anchor/:did/pending" do
    AnsibleRelay.Web.Controllers.IdentityAnchorController.pending(conn, %{"did" => did})
  end

  get "/api/v1/identity/chain/:did" do
    AnsibleRelay.Web.Controllers.IdentityAnchorController.chain(conn, %{"did" => did})
  end

  post "/api/v1/identity/migration" do
    AnsibleRelay.Web.Controllers.IdentityMigrationController.submit(conn, conn.body_params)
  end

  get "/api/v1/identity/migration/:legacy_did" do
    AnsibleRelay.Web.Controllers.IdentityMigrationController.show(conn, %{
      "legacy_did" => legacy_did
    })
  end

  get "/api/v1/identity/anchor/:did" do
    AnsibleRelay.Web.Controllers.IdentityAnchorController.show(conn, %{"did" => did})
  end

  # did:elix resolution → projected W3C DID document (layered identity).
  get "/api/v1/identity/did/:did" do
    AnsibleRelay.Web.Controllers.IdentityAnchorController.resolve_did(conn, %{"did" => did})
  end

  get "/1.0/identifiers/:did" do
    AnsibleRelay.Web.Controllers.IdentityAnchorController.resolve_universal(conn, %{
      "did" => did
    })
  end

  get "/api/v1/identity/public-key/:did" do
    AnsibleRelay.Web.Controllers.IdentityController.public_key(conn, %{"did" => did})
  end

  get "/api/v1/identity/handle/:did" do
    AnsibleRelay.Web.Controllers.IdentityController.handle(conn, %{"did" => did})
  end

  # Portable issuer re-verification: the issuer-signed VC that earned this
  # DID's tier. Consumers re-verify the issuer proof themselves — the relay
  # is availability, not the trust root.
  get "/api/v1/identity/attestation/:did" do
    AnsibleRelay.Web.Controllers.IdentityController.attestation(conn, %{"did" => did})
  end

  # DNS handle verification (Phase 4.3): does this custom-domain handle
  # prove control by this DID (TXT _atproto.<handle> or /.well-known)?
  get "/api/v1/identity/verify-handle" do
    AnsibleRelay.Web.Controllers.IdentityController.verify_handle(conn, conn.query_params)
  end

  # Phase 2 — Op ingestion
  post "/api/v1/ops" do
    AnsibleRelay.Web.Controllers.OpsController.ingest(conn, conn.body_params)
  end

  # Federation — signed publication intents for relay-managed distribution
  post "/api/v1/publication-intents" do
    AnsibleRelay.Web.Controllers.PublicationIntentController.create(conn, conn.body_params)
  end

  put "/api/v1/fediverse/preferences" do
    AnsibleRelay.Web.Controllers.FediversePreferenceController.update(conn, conn.body_params)
  end

  post "/api/v1/fediverse/account/delete" do
    AnsibleRelay.Web.Controllers.FediverseAccountController.delete(conn, conn.body_params)
  end

  get "/api/v1/context-notes" do
    send_json(
      conn,
      200,
      AnsibleRelay.PublicReads.context_notes(
        conn.query_params["target_ref"] || "",
        conn.query_params
      )
    )
  end

  get "/api/v1/boards/:board_id/external" do
    send_json(conn, 200, AnsibleRelay.PublicExternalReads.for_board(board_id, conn.query_params))
  end

  # Native public profile & actor discovery reads backed by this Relay.
  # (`/api/v1/explore`, `/api/v1/search`, `/api/v1/thread/:thread_id`, and
  # `POST /api/v1/timeline` are served by the V3 Unified Read Plane below.)
  get "/api/v1/search/actors" do
    AnsibleRelay.Web.Controllers.PublicReadsController.show(conn, :actors, conn.query_params)
  end

  get "/api/v1/suggest/follows" do
    AnsibleRelay.Web.Controllers.PublicReadsController.show(conn, :suggest, conn.query_params)
  end

  get "/api/v1/profiles/:did" do
    AnsibleRelay.Web.Controllers.PublicReadsController.show(
      conn,
      :profile,
      Map.put(conn.query_params, "did", did)
    )
  end

  get "/api/v1/content/:type/:id" do
    AnsibleRelay.Web.Controllers.PublicReadsController.show(
      conn,
      :content,
      Map.put(Map.put(conn.query_params, "id", id), "type", type)
    )
  end

  # Phase 2 — Delta pull (cursor-based)
  get "/api/v1/ops/delta" do
    AnsibleRelay.Web.Controllers.OpsController.delta(conn, conn.query_params)
  end

  get "/api/v1/follows/requests/:target_did" do
    AnsibleRelay.Web.Controllers.FollowController.requests(conn, %{"target_did" => target_did})
  end

  get "/api/v1/follows/relationship" do
    AnsibleRelay.Web.Controllers.FollowController.relationship(conn, conn.query_params)
  end

  get "/api/v1/followers/:author_did/ops/delta" do
    AnsibleRelay.Web.Controllers.FollowController.protected_delta(
      conn,
      author_did,
      conn.query_params
    )
  end

  get "/api/v1/forum-host/boards/:board_id/ops/delta" do
    AnsibleRelay.Web.Controllers.OpsController.board_delta(conn, board_id, conn.query_params)
  end

  # Phase 2.3 — Signed snapshot: consumers fold this then apply the delta after
  # snapshot.cursor to rebuild a read model without replaying full op history.
  get "/api/v1/ops/snapshot" do
    AnsibleRelay.Web.Controllers.OpsController.snapshot(conn, conn.query_params)
  end

  # Forum Host — hosted-board discovery and creation
  get "/api/v1/forum-host" do
    AnsibleRelay.Web.Controllers.ForumHostController.info(conn, conn.query_params)
  end

  get "/api/v1/forum-host/boards" do
    AnsibleRelay.Web.Controllers.ForumHostController.boards(conn, conn.query_params)
  end

  get "/api/v1/forum-host/boards/created-by/:did" do
    AnsibleRelay.Web.Controllers.ForumHostController.boards_created_by(conn, did)
  end

  get "/api/v1/discover/boards" do
    AnsibleRelay.Web.Controllers.ForumHostController.discover_boards(conn, conn.query_params)
  end

  # Public thread metadata for shared-link previews (outbound sharing loop).
  get "/api/v1/forum-host/threads/:thread_id/preview" do
    AnsibleRelay.Web.Controllers.ForumHostController.thread_preview(conn, thread_id)
  end

  get "/api/v1/forum-host/announcements" do
    AnsibleRelay.Web.Controllers.ForumHostController.announcements(conn, conn.query_params)
  end

  post "/api/v1/forum-host/boards" do
    AnsibleRelay.Web.Controllers.ForumHostController.create_board(conn, conn.body_params)
  end

  # Signed-intent hosted-board update (creator-only board management).
  post "/api/v1/forum-host/boards/:board_id/update" do
    AnsibleRelay.Web.Controllers.ForumHostController.update_board(
      conn,
      board_id,
      conn.body_params
    )
  end

  post "/api/v1/forum-host/boards/:board_id/policy" do
    AnsibleRelay.Web.Controllers.ForumHostController.update_board_policy(
      conn,
      board_id,
      conn.body_params
    )
  end

  get "/api/v1/forum-host/boards/:board_id/access-requirements" do
    AnsibleRelay.Web.Controllers.ForumHostController.access_requirements(conn, board_id)
  end

  get "/api/v1/forum-host/boards/:board_id/policy-history" do
    AnsibleRelay.Web.Controllers.ForumHostController.policy_history(conn, board_id)
  end

  post "/api/v1/forum-host/boards/:board_id/presentation/options" do
    AnsibleRelay.Web.Controllers.ForumHostController.presentation_options(
      conn,
      board_id,
      conn.body_params
    )
  end

  post "/api/v1/forum-host/boards/:board_id/presentation/verify" do
    AnsibleRelay.Web.Controllers.ForumHostController.verify_presentation(
      conn,
      board_id,
      conn.body_params
    )
  end

  post "/api/v1/forum-host/boards/:board_id/encryption/device-keys" do
    AnsibleRelay.Web.Controllers.PrivateBoardController.register_device(
      conn,
      board_id,
      conn.body_params
    )
  end

  get "/api/v1/forum-host/boards/:board_id/encryption/device-keys" do
    AnsibleRelay.Web.Controllers.PrivateBoardController.devices(conn, board_id)
  end

  post "/api/v1/forum-host/boards/:board_id/encryption/epochs" do
    AnsibleRelay.Web.Controllers.PrivateBoardController.activate_epoch(
      conn,
      board_id,
      conn.body_params
    )
  end

  get "/api/v1/forum-host/boards/:board_id/encryption/epochs/current/envelope" do
    AnsibleRelay.Web.Controllers.PrivateBoardController.current_envelope(conn, board_id)
  end

  post "/api/v1/forum-host/boards/:board_id/encryption/device-keys/:device_key_id/revoke" do
    AnsibleRelay.Web.Controllers.PrivateBoardController.revoke_device(
      conn,
      board_id,
      device_key_id
    )
  end

  post "/api/v1/forum-host/web/threads" do
    AnsibleRelay.Web.Controllers.ForumHostController.create_web_thread(conn, conn.body_params)
  end

  post "/api/v1/web-publication/challenges" do
    AnsibleRelay.Web.Controllers.WebPublicationController.challenge(conn, conn.body_params)
  end

  post "/api/v1/web-publication/operations" do
    AnsibleRelay.Web.Controllers.WebPublicationController.create(conn, conn.body_params)
  end

  get "/api/v1/web-publication/operations/:operation_id" do
    AnsibleRelay.Web.Controllers.WebPublicationController.show(conn, operation_id)
  end

  # Polls belong to a hosted board thread. Casting a vote deliberately shares
  # the board's posting/VC gate, so a board cannot expose voting to identities
  # that may not speak there.
  get "/api/v1/forum-host/boards/:board_id/polls/:poll_id" do
    AnsibleRelay.Web.Controllers.ForumHostPollController.show(conn, board_id, poll_id)
  end

  post "/api/v1/forum-host/boards/:board_id/polls/:poll_id/votes" do
    AnsibleRelay.Web.Controllers.ForumHostPollController.create(
      conn,
      board_id,
      poll_id,
      conn.body_params
    )
  end

  get "/api/v1/forum-host/boards/:board_id/deliberations" do
    AnsibleRelay.Web.Controllers.ForumHostDeliberationController.index(conn, board_id)
  end

  post "/api/v1/forum-host/boards/:board_id/deliberations" do
    AnsibleRelay.Web.Controllers.ForumHostDeliberationController.create(
      conn,
      board_id,
      conn.body_params
    )
  end

  get "/api/v1/forum-host/boards/:board_id/deliberations/:deliberation_id" do
    AnsibleRelay.Web.Controllers.ForumHostDeliberationController.show(
      conn,
      board_id,
      deliberation_id
    )
  end

  post "/api/v1/forum-host/boards/:board_id/deliberations/:deliberation_id/statements" do
    AnsibleRelay.Web.Controllers.ForumHostDeliberationController.create_statement(
      conn,
      board_id,
      deliberation_id,
      conn.body_params
    )
  end

  put "/api/v1/forum-host/boards/:board_id/deliberations/:deliberation_id/statements/:statement_id/vote" do
    AnsibleRelay.Web.Controllers.ForumHostDeliberationController.vote(
      conn,
      board_id,
      deliberation_id,
      statement_id,
      conn.body_params
    )
  end

  delete "/api/v1/forum-host/boards/:board_id/deliberations/:deliberation_id/statements/:statement_id/vote" do
    AnsibleRelay.Web.Controllers.ForumHostDeliberationController.withdraw_vote(
      conn,
      board_id,
      deliberation_id,
      statement_id,
      conn.body_params
    )
  end

  get "/api/v1/forum-host/boards/:board_id/deliberations/:deliberation_id/report" do
    AnsibleRelay.Web.Controllers.ForumHostDeliberationController.report(
      conn,
      board_id,
      deliberation_id
    )
  end

  post "/api/v1/forum-host/boards/:board_id/deliberations/:deliberation_id/responses/mine" do
    AnsibleRelay.Web.Controllers.ForumHostDeliberationController.viewer_responses(
      conn,
      board_id,
      deliberation_id,
      conn.body_params
    )
  end

  post "/api/v1/forum-host/boards/:board_id/deliberations/:deliberation_id/exports" do
    AnsibleRelay.Web.Controllers.ForumHostDeliberationController.export(
      conn,
      board_id,
      deliberation_id,
      conn.body_params
    )
  end

  # Forum Host — content reporting (signed-intent and web-session rails)
  post "/api/v1/forum-host/reports" do
    AnsibleRelay.Web.Controllers.ForumHostController.create_report(conn, conn.body_params)
  end

  post "/api/v1/forum-host/community-notes/:note_id/ratings" do
    AnsibleRelay.Web.Controllers.ForumHostController.rate_context_note(
      conn,
      note_id,
      conn.body_params
    )
  end

  get "/api/v1/forum-host/community-notes/statuses" do
    AnsibleRelay.Web.Controllers.ForumHostController.context_note_statuses(
      conn,
      conn.query_params
    )
  end

  get "/api/v1/forum-host/community-notes/:note_id/status" do
    AnsibleRelay.Web.Controllers.ForumHostController.context_note_status(conn, note_id)
  end

  post "/api/v1/forum-host/web/reports" do
    AnsibleRelay.Web.Controllers.ForumHostController.create_web_report(conn, conn.body_params)
  end

  # First-party safety intake. A block/report creates an operator-visible,
  # reason-coded record but never applies a global identity restriction.
  post "/api/v1/safety/reports" do
    AnsibleRelay.Web.Controllers.SafetyReportController.create(conn, conn.body_params)
  end

  # Forum Host — moderation console (board moderators only)
  get "/api/v1/forum-host/web/moderation/reports" do
    AnsibleRelay.Web.Controllers.ForumHostController.list_web_moderation_reports(
      conn,
      conn.query_params
    )
  end

  post "/api/v1/forum-host/web/moderation/actions" do
    AnsibleRelay.Web.Controllers.ForumHostController.create_web_moderation_action(
      conn,
      conn.body_params
    )
  end

  get "/api/v1/forum-host/web/moderation/actions" do
    AnsibleRelay.Web.Controllers.ForumHostController.list_web_moderation_actions(
      conn,
      conn.query_params
    )
  end

  # Forum Host — public, reason-coded moderation state for a board
  get "/api/v1/forum-host/boards/:board_id/moderation-state" do
    AnsibleRelay.Web.Controllers.ForumHostController.board_moderation_state(conn, board_id)
  end

  # App-mediated web sessions
  post "/api/v1/web-sessions/challenges" do
    AnsibleRelay.Web.Controllers.WebSessionController.create_challenge(conn, conn.body_params)
  end

  get "/api/v1/web-sessions/challenges/:id" do
    AnsibleRelay.Web.Controllers.WebSessionController.poll_challenge(conn, %{
      "challenge_id" => id
    })
  end

  post "/api/v1/web-sessions/approve" do
    AnsibleRelay.Web.Controllers.WebSessionController.approve(conn, conn.body_params)
  end

  post "/api/v1/web-sessions/reject" do
    AnsibleRelay.Web.Controllers.WebSessionController.reject(conn, conn.body_params)
  end

  post "/api/v1/web-sessions/revoke" do
    AnsibleRelay.Web.Controllers.WebSessionController.revoke(conn, conn.body_params)
  end

  get "/api/v1/web-sessions" do
    AnsibleRelay.Web.Controllers.WebSessionController.list(conn, conn.query_params)
  end

  get "/api/v1/web-sessions/me" do
    AnsibleRelay.Web.Controllers.WebSessionController.me(conn, conn.req_headers)
  end

  # Encrypted messenger relay
  post "/api/v1/messenger/devices" do
    AnsibleRelay.Web.Controllers.MessengerController.publish_device(conn, conn.body_params)
  end

  post "/api/v1/messenger/pre-keys" do
    AnsibleRelay.Web.Controllers.MessengerController.publish_pre_keys(conn, conn.body_params)
  end

  get "/api/v1/messenger/devices/:subject_did" do
    AnsibleRelay.Web.Controllers.MessengerController.devices(conn, %{
      "subject_did" => subject_did
    })
  end

  get "/api/v1/messenger/pre-key-bundles/:subject_did" do
    AnsibleRelay.Web.Controllers.MessengerController.pre_key_bundle(conn, %{
      "subject_did" => subject_did
    })
  end

  post "/api/v1/messenger/messages" do
    AnsibleRelay.Web.Controllers.MessengerController.send_message(conn, conn.body_params)
  end

  get "/api/v1/messenger/messages" do
    AnsibleRelay.Web.Controllers.MessengerController.mailbox(conn, conn.query_params)
  end

  post "/api/v1/messenger/messages/:message_id/ack" do
    AnsibleRelay.Web.Controllers.MessengerController.ack(
      conn,
      Map.put(conn.body_params, "message_id", message_id)
    )
  end

  # Phase B notifications — push token registry (signed; wake payloads are
  # content-free by construction)
  post "/api/v1/push/tokens" do
    AnsibleRelay.Web.Controllers.PushController.register(conn, conn.body_params)
  end

  post "/api/v1/push/tokens/unregister" do
    AnsibleRelay.Web.Controllers.PushController.unregister(conn, conn.body_params)
  end

  # V2 — Passkeys Identity
  post "/api/v2/identity/register" do
    AnsibleRelay.Web.Controllers.IdentityV2Controller.register(conn, conn.body_params)
  end

  post "/api/v2/identity/anchor" do
    AnsibleRelay.Web.Controllers.IdentityV2Controller.anchor(conn, conn.body_params)
  end

  post "/api/v2/identity/rotate-key" do
    AnsibleRelay.Web.Controllers.IdentityV2Controller.rotate_key(conn, conn.body_params)
  end

  post "/api/v2/webauthn/register/options" do
    AnsibleRelay.Web.Controllers.WebauthnSyncController.registration_options(
      conn,
      conn.body_params
    )
  end

  post "/api/v2/webauthn/register/finish" do
    AnsibleRelay.Web.Controllers.WebauthnSyncController.finish_registration(
      conn,
      conn.body_params
    )
  end

  post "/api/v2/webauthn/authenticate/options" do
    AnsibleRelay.Web.Controllers.WebauthnSyncController.authentication_options(
      conn,
      conn.body_params
    )
  end

  post "/api/v2/webauthn/authenticate/exchange" do
    AnsibleRelay.Web.Controllers.WebauthnSyncController.exchange(conn, conn.body_params)
  end

  get "/api/v2/webauthn/credentials" do
    AnsibleRelay.Web.Controllers.WebauthnSyncController.list_credentials(
      conn,
      conn.query_params
    )
  end

  post "/api/v2/webauthn/credentials/:credential_id/revoke" do
    AnsibleRelay.Web.Controllers.WebauthnSyncController.revoke_credential(
      conn,
      credential_id,
      conn.body_params
    )
  end

  # V2 — Reputation / VP presentation
  post "/api/v2/reputation/present" do
    AnsibleRelay.Web.Controllers.ReputationController.present(conn, conn.body_params)
  end

  post "/api/v2/profile/credentials/present" do
    AnsibleRelay.Web.Controllers.ReputationController.present_public_profile_credential(
      conn,
      conn.body_params
    )
  end

  # V3 — P0 Client Integrity Gate & Low-Friction Hosted Custody API
  post "/api/v3/internal/verification/status" do
    AnsibleRelay.Web.Controllers.VerificationStatusController.update(conn, conn.body_params)
  end

  post "/api/v3/auth/community-status" do
    AnsibleRelay.Web.Controllers.ClientIntegrityController.community_status(conn, conn.body_params)
  end

  post "/api/v3/auth/community-authorization" do
    AnsibleRelay.Web.Controllers.ClientIntegrityController.community_authorization(conn, conn.body_params)
  end

  post "/api/v1/integrity/challenges" do
    AnsibleRelay.Web.Controllers.ClientIntegrityController.create_challenge(
      conn,
      conn.body_params
    )
  end

  post "/api/v3/auth/register" do
    AnsibleRelay.Web.Controllers.V3AuthController.register(conn, conn.body_params)
  end

  post "/api/v3/auth/login" do
    AnsibleRelay.Web.Controllers.V3AuthController.login(conn, conn.body_params)
  end

  post "/api/v3/auth/passkey/register/options" do
    AnsibleRelay.Web.Controllers.V3AuthController.passkey_register_options(conn, conn.body_params)
  end

  post "/api/v3/auth/passkey/register/verify" do
    AnsibleRelay.Web.Controllers.V3AuthController.passkey_register_verify(conn, conn.body_params)
  end

  post "/api/v3/auth/passkey/login/options" do
    AnsibleRelay.Web.Controllers.V3AuthController.passkey_login_options(conn, conn.body_params)
  end

  post "/api/v3/auth/passkey/login/verify" do
    AnsibleRelay.Web.Controllers.V3AuthController.passkey_login_verify(conn, conn.body_params)
  end

  post "/api/v3/auth/email/start" do
    AnsibleRelay.Web.Controllers.V3AuthController.email_start(conn, conn.body_params)
  end

  post "/api/v3/auth/email/verify" do
    AnsibleRelay.Web.Controllers.V3AuthController.email_verify(conn, conn.body_params)
  end

  get "/api/v3/auth/me" do
    AnsibleRelay.Web.Controllers.V3AuthController.me(conn, conn.query_params)
  end

  get "/api/v3/board-subscriptions" do
    AnsibleRelay.Web.Controllers.BoardSubscriptionsController.index(conn, conn.query_params)
  end

  post "/api/v3/board-subscriptions" do
    AnsibleRelay.Web.Controllers.BoardSubscriptionsController.update(conn, conn.body_params)
  end

  get "/api/v3/legacy-claim" do
    AnsibleRelay.Web.Controllers.LegacyClaimController.call(conn, :status)
  end

  post "/api/v3/legacy-claim" do
    AnsibleRelay.Web.Controllers.LegacyClaimController.call(conn, :claim)
  end

  post "/api/v3/private-authors" do
    AnsibleRelay.Web.Controllers.BoardSubscriptionsController.author(conn, conn.body_params)
  end

  get "/api/v3/home" do
    AnsibleRelay.Web.Controllers.ReadPlaneController.private_home(conn, conn.query_params)
  end

  get "/api/v3/notifications" do
    AnsibleRelay.Web.Controllers.V3NotificationsController.index(conn, conn.query_params)
  end

  post "/api/v3/push/tokens" do
    AnsibleRelay.Web.Controllers.V3NotificationsController.register(conn, conn.body_params)
  end

  post "/api/v3/push/tokens/unregister" do
    AnsibleRelay.Web.Controllers.V3NotificationsController.unregister(conn, conn.body_params)
  end

  post "/api/v3/auth/logout" do
    AnsibleRelay.Web.Controllers.V3AuthController.logout(conn, conn.body_params)
  end

  post "/api/v3/ops" do
    AnsibleRelay.Web.Controllers.V3OpsController.create_op(conn, conn.body_params)
  end

  post "/api/v3/content" do
    AnsibleRelay.Web.Controllers.V3OpsController.create_content(conn, conn.body_params)
  end

  get "/api/v3/safety/cases" do
    AnsibleRelay.Web.Controllers.SafetyReportController.review(conn, :list)
  end

  post "/api/v3/safety/decisions" do
    AnsibleRelay.Web.Controllers.SafetyReportController.review(conn, :decide)
  end

  post "/api/v3/safety/reports" do
    AnsibleRelay.Web.Controllers.SafetyReportController.create_hosted(conn, conn.body_params)
  end

  # "submissions" is not a content entity type.
  get "/api/v3/content/submissions" do
    AnsibleRelay.Web.Controllers.V3OpsController.show_submission(conn, nil)
  end

  get "/api/v3/content/submissions/:idempotency_key" do
    AnsibleRelay.Web.Controllers.V3OpsController.show_submission(conn, idempotency_key)
  end

  get "/api/v3/content/:entity_type/:entity_id" do
    AnsibleRelay.Web.Controllers.V3OpsController.show_content(conn, %{
      "entity_type" => entity_type,
      "entity_id" => entity_id
    })
  end

  patch "/api/v3/content/:entity_type/:entity_id" do
    AnsibleRelay.Web.Controllers.V3OpsController.update_content(
      conn,
      Map.merge(conn.body_params, %{"entity_type" => entity_type, "entity_id" => entity_id})
    )
  end

  delete "/api/v3/content/:entity_type/:entity_id" do
    AnsibleRelay.Web.Controllers.V3OpsController.delete_content(
      conn,
      Map.merge(conn.body_params, %{"entity_type" => entity_type, "entity_id" => entity_id})
    )
  end

  match "/api/v3/boards/:board_id/companions/:post" do
    AnsibleRelay.Companions.call(conn, board_id, post)
  end

  match "/api/v3/boards/:board_id/taste/*parts" do
    AnsibleRelay.Taste.call(conn, board_id, parts)
  end

  get "/api/v3/discussion-pilots" do
    # Only advertise readable first-party boards. Every operation checks again.
    consensus = AnsibleRelay.Consensus.boards()
    taste = AnsibleRelay.Taste.boards()
    companions = AnsibleRelay.Companions.boards()
    allowed = Enum.uniq(consensus ++ taste ++ companions)
    boards = for id <- allowed,
                 b = AnsibleRelay.PublicBoardAccess.board(id, allowed),
                 not is_nil(b) do
      %{id: id, board_id: to_string(b.board_id), consensus: id in consensus, taste: id in taste, taste_domains: AnsibleRelay.Taste.domains(id), companions: id in companions}
    end
    conn |> Plug.Conn.put_resp_header("cache-control", "no-store") |> send_json(200, %{boards: boards})
  end

  get "/api/v3/deliberations/highlights" do
    conn
    |> Plug.Conn.put_resp_header("cache-control", "no-store")
    |> send_json(200, AnsibleRelay.Consensus.highlights())
  end

  get "/api/v3/deliberations/featured" do
    AnsibleRelay.Consensus.call(conn, nil, ["featured"])
  end

  get "/api/v3/deliberations" do
    AnsibleRelay.Consensus.call(conn, nil, [])
  end

  match "/api/v3/boards/:board_id/deliberations/*parts" do
    if board_id == AnsibleRelay.Consensus.public_id(),
      do: send_json(conn,404,%{code: "not_found"}),
      else: AnsibleRelay.Consensus.call(conn, board_id, parts)
  end

  match "/api/v3/public-deliberations/*parts" do
    AnsibleRelay.Consensus.call(conn, AnsibleRelay.Consensus.public_id(), parts)
  end

  post "/api/v3/boards" do
    AnsibleRelay.Web.Controllers.V3OpsController.create_board(conn, conn.body_params)
  end

  post "/api/v3/boards/:board_id/polls/:poll_id/votes" do
    AnsibleRelay.Web.Controllers.ForumHostPollController.create_hosted(
      conn,
      board_id,
      poll_id,
      conn.body_params
    )
  end

  # V3 Phase 2 / V3.1 — Progressive Verification Funnel (OAuth Lv.1 / SMS / Passport Lv.2)
  post "/api/v3/verify/oauth/start" do
    AnsibleRelay.Web.Controllers.V3VerificationController.oauth_start(conn, conn.body_params)
  end

  post "/api/v3/verify/oauth/complete" do
    AnsibleRelay.Web.Controllers.V3VerificationController.oauth_complete(conn, conn.body_params)
  end

  post "/api/v3/verify/sms/start" do
    AnsibleRelay.Web.Controllers.V3VerificationController.sms_start(conn, conn.body_params)
  end

  post "/api/v3/verify/sms/complete" do
    AnsibleRelay.Web.Controllers.V3VerificationController.sms_complete(conn, conn.body_params)
  end

  post "/api/v3/verify/passport/challenge" do
    AnsibleRelay.Web.Controllers.V3VerificationController.passport_challenge(
      conn,
      conn.body_params
    )
  end

  post "/api/v3/verify/passport/complete" do
    AnsibleRelay.Web.Controllers.V3VerificationController.passport_complete(
      conn,
      conn.body_params
    )
  end

  # V3 Unified Read Plane (Modular Monolith — replaces standalone AppView polling)
  post "/api/v1/engagement" do
    AnsibleRelay.Web.Controllers.ReadPlaneController.engagement(conn, conn.body_params)
  end

  get "/api/v1/explore" do
    AnsibleRelay.Web.Controllers.ReadPlaneController.explore(conn, conn.query_params)
  end

  get "/api/v1/home" do
    AnsibleRelay.Web.Controllers.ReadPlaneController.home(conn, conn.query_params)
  end

  post "/api/v1/timeline" do
    AnsibleRelay.Web.Controllers.ReadPlaneController.timeline(conn, conn.body_params)
  end

  get "/api/v1/board-feed" do
    AnsibleRelay.Web.Controllers.ReadPlaneController.board_feed(conn, conn.query_params)
  end

  get "/api/v1/thread/:thread_id" do
    AnsibleRelay.Web.Controllers.ReadPlaneController.thread_feed(
      conn,
      Map.put(conn.query_params, "thread_id", thread_id)
    )
  end

  get "/api/v1/search" do
    AnsibleRelay.Web.Controllers.ReadPlaneController.search(conn, conn.query_params)
  end

  get "/api/v1/boards/:board_id/audit-log" do
    AnsibleRelay.Web.Controllers.ReadPlaneController.board_audit_log(
      conn,
      Map.put(conn.query_params, "board_id", board_id)
    )
  end

  # XRPC — AT Protocol
  post "/xrpc/com.atproto.repo.createRecord" do
    AnsibleRelay.Web.Controllers.XrpcController.create_record(conn, conn.body_params)
  end

  get "/xrpc/com.atproto.identity.resolveHandle" do
    AnsibleRelay.Web.Controllers.XrpcController.resolve_handle(conn, conn.query_params)
  end

  match _ do
    send_json(conn, 404, %{error: "not_found"})
  end

  # Cheap round-trip to Postgres. A short timeout means a stuck pool reports
  # unhealthy quickly rather than hanging the readiness probe.
  defp db_ready? do
    case AnsibleRelay.Repo.query("SELECT 1", [], timeout: 2_000) do
      {:ok, _} -> :ok
      {:error, _} -> {:error, "database_unavailable"}
    end
  rescue
    _ -> {:error, "database_unavailable"}
  catch
    :exit, _ -> {:error, "database_unavailable"}
  end

  defp send_json(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(status, Jason.encode!(body))
  end

  defp put_cors_headers(conn, _opts) do
    case allowed_web_origin(conn) do
      nil ->
        conn

      origin ->
        conn
        |> Plug.Conn.put_resp_header("access-control-allow-origin", origin)
        |> Plug.Conn.put_resp_header("access-control-allow-methods", "GET, POST, OPTIONS")
        |> Plug.Conn.put_resp_header(
          "access-control-allow-headers",
          "authorization, content-type, idempotency-key"
        )
        |> Plug.Conn.put_resp_header("access-control-expose-headers", "idempotency-replayed, retry-after")
        |> Plug.Conn.put_resp_header("access-control-allow-credentials", "true")
        |> Plug.Conn.put_resp_header("access-control-max-age", "600")
        |> Plug.Conn.put_resp_header("vary", "origin")
    end
  end

  defp allowed_web_origin(conn) do
    allowed_origins =
      Application.get_env(:ansible_relay, :web_allowed_origins, [
        "http://localhost:5173",
        "http://127.0.0.1:5173"
      ])

    case Plug.Conn.get_req_header(conn, "origin") do
      [origin | _] ->
        if origin in allowed_origins, do: origin

      _ ->
        nil
    end
  end
end
