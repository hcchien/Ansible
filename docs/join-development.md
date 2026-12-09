# Join Development

Welcome. This guide is the starting point for contributors to Elix / Tris-Aura
(**V3 — Pragmatic Low-Friction Architecture**). It explains how to choose a
first task, find the right service, and make a change without weakening the
project's privacy, minimal-disclosure, anti-Sybil, and Credible Exit
guarantees.

## Start Here

1. Read the root [README](../README.md) and
   **[ARCHITECTURE_AND_ROADMAP_V3.md](ARCHITECTURE_AND_ROADMAP_V3.md)** (the V3
   Single Source of Truth) for the product and service map.
2. Follow [Developer Onboarding](getting-started-dev.md) to install toolchains
   and run the services locally.
3. Read the component README before changing its code.
4. Check [ROADMAP](ROADMAP.md) before choosing work that spans services.

For a small first contribution, prefer a focused test, documentation correction,
accessibility/localization improvement, or a bug confined to one component.
Avoid combining a UI change, protocol change, and data migration in the same
first patch.

## Service Map (V3)

| Area | Start directory | Use it for |
|---|---|---|
| Web First frontend | `ansible_distribution_frontend` | SSR/SPA public views, OG previews, Turnstile auth, progressive Lv.1/Lv.2 verification funnel, cross-device QR handoff |
| Native App (Thin Client) | `ansible_node/app` | Flutter iOS/Android client transitioning in V3 Phase 1 to stateless AppView reads, Relay JSON writes, and App Attest / Play Integrity |
| Elix Core API (Modular Monolith — Write, Auth & Read Plane) | `ansible_relay/phoenix` | Single Phoenix service unifying `ClientIntegrityVerifier`, `hosted_custody` server-signed `did:elix` ops, `min_post_tier` (`0`/`1`/`2`), moderation & public Audit Logs, AND zero-lag Read Plane (`/api/v1/explore`, `/api/v1/home`, `/api/v1/board-feed`, `/api/v1/thread/:id`, `/api/v1/search`) |
| Standalone AppView (Archived / Later) | `ansible_appview/phoenix` | Consolidated into `ansible_relay/phoenix` in V3; retained only for post-PMF multi-AppView scale-out |
| Verification & Nullifier Service | `ansible_issuer/go` | Isolated verification boundary: VoIP-filtered SMS OTP (`Lv.1`), Passport NFC / future TW FidO (`Lv.2`), domain-separated `verified_nullifiers`, 90-day transfer cooldown |
| Passport proof verifier | `ansible_zkpassport_verifier` | Pinned ZKPassport proof verification only; never issues credentials or stores raw passport fields |
| Shared Dart / Rust core (V3 Phase 1 cleanup / Later) | `ansible_core/`, `ansible_rust_core/` | V2 local Drift sync & VC wallet UI are being frozen/removed for public surfaces in V3 Phase 1; `did:elix` primitives remain for protocol conformance & Later self-custody |

The active V3 architecture and roadmap live in
[ARCHITECTURE_AND_ROADMAP_V3.md](ARCHITECTURE_AND_ROADMAP_V3.md) (superseding
the V2-era [service_architecture_plan.md](architecture/service_architecture_plan.md)).

## Pick Work Safely

Before starting, search for an existing spec, plan, test, or implementation
that owns the behaviour. Keep the change in that boundary unless the task is
explicitly cross-service.

Changes involving any of the following require the constitution gate before
implementation: identity, custody, storage, sync, verification, nullifiers,
client integrity, federation, moderation, ranking, community governance, Relay,
Forum Host, Issuer, or AppView.

Read both documents and include a `Constitution Review` section in a new or
changed spec/plan:

- [Engineering Constitution V2.0](superpowers/specs/2026-05-24-tris-aura-engineering-constitution-design.md)
- [Current Compliance Review](superpowers/specs/2026-05-24-engineering-constitution-compliance-review.md)

The core V3 constitutional defaults are simple: raw legal identity, phone
numbers, passport/chip data, provider assertions, biometrics, user-held private
keys, and private content must NEVER be persisted in databases or enter Relay /
AppView payloads, normal logs, or federation. `hosted_custody` must be
explicitly labeled, existing V2 `self_custody` accounts must never be silently
downgraded, and `verified_nullifiers` must stay domain-separated and isolated
inside the Verification Service boundary. When unsure, stop at the boundary and
ask for a design decision rather than adding a fallback.

## Local Development Loop

Use the smallest relevant loop first. The full commands and database setup are
in [Developer Onboarding](getting-started-dev.md).

```bash
# List supported workflows.
make help

# Run all suites when your environment supports every toolchain.
make test

# Re-generate Rust↔Dart bindings after Rust FFI API or Drift schema changes.
./setup_codegen.sh
```

Typical focused checks:

```bash
cd ansible_node/app && flutter test
cd ansible_rust_core && cargo test
cd ansible_relay/phoenix && MIX_ENV=test mix test
cd ansible_appview/phoenix && MIX_ENV=test mix test
cd ansible_issuer/go && go test ./...
cd ansible_zkpassport_verifier && pnpm test
```

Run only checks that cover your patch while iterating, then run the broader
relevant suite before handoff. State any toolchain or environment limitation
plainly; do not replace a failed security-sensitive test with an unverified
claim.

## Passport NFC / ZKPassport Work

Passport NFC is optional and currently `Beta`. The authoritative design is
[Embedded ZKPassport Issuance Design](superpowers/specs/2026-07-23-embedded-zkpassport-issuance-design.md).

- Raw passport material stays on the device.
- The Go Issuer owns challenges, duplicate-binding policy, and VC issuance.
- `ansible_zkpassport_verifier` verifies pinned proofs and public inputs, but
  cannot issue a credential.
- Unknown/mismatched proof material, bad holder or challenge bindings, replay,
  expiry, unavailable verification, and duplicate active bindings must fail
  closed.
- Production requires IAM-only Cloud Run invocation by the Issuer service
  account. The current generic verifier deployment exception is a documented
  production blocker; do not treat it as an approved deployment pattern.

The retired Relay Phase-1 Groth16 anchor flow and its
`ZkpVerificationKeys` configuration are not the current Passport NFC verifier.

## Before You Hand Off a Change

- Keep the patch focused and do not overwrite unrelated local work.
- Add or update tests for behaviour changes; update the relevant architecture,
  spec, or runbook when the system boundary changes.
- Run formatting and targeted tests; report exactly what you ran and what was
  not runnable.
- Explain user-visible, security, storage, and migration effects in the change
  description.
- Never commit secrets, production credentials, raw identity data, or generated
  local build output.

If the work changes a public API, storage schema, signing format, credential
claim, or privacy boundary, ask for review before treating it as a routine
implementation task.
