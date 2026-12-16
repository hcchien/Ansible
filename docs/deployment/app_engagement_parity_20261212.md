# App engagement parity — 2026-12-12

Status: implemented and tested in source. This change has not yet been built
or uploaded as a new TestFlight release; installed build 2026121104 is unchanged.

| Web behavior | Native V3 implementation |
| --- | --- |
| Matching home/board cards | Shared `V3PostCard`, rounded surface and common spacing |
| Reply icon and numeric count, including zero | Shared `V3ReactionActions`, no visible Reply label |
| Reaction icon and server count | Current public aggregate counts parsed from Core |
| Selected reaction color | Colored emoji and selected background in popup choices |
| Click selected reaction to cancel | Signed DELETE with current publication revision |
| Click another reaction to switch | Signed PATCH of the existing reaction |
| No separate remove action | Removed from V3 and the legacy shared picker |
| Working reply entry | Card opens detail; detail icon opens a public reply draft |

Viewer hints accompany public explore, board, thread, search and profile reads.
The DTO retains only the viewer's existing public reaction summary for current
selection and mutation revision. Home already identifies the current reader.
Details filter out reaction entities from the reply list. Returning from detail
refreshes the feed, so reaction and reply counts are read back from the server.

Reply drafts remain in memory until explicit Publish, preserve text on error,
and cannot be published under an account different from the account that opened
the draft. Reaction menus similarly reject actions after an account switch.

## Constitution Review

Existing hosted-custody authorization, session lifecycle, signing, ownership,
revision checks, board policy and qualifications remain authoritative. Public
count/selection hints do not grant write access. No private content migration,
identity proof, nullifier, ranking or moderation behavior changes. Legacy signed
reaction storage continues to use its existing path; the picker gesture changes.

## Validation

55 Flutter tests pass across engagement actions, legacy reactions, timeline
client, V3 editorial UI, thin client, session lifecycle, notifications and OAuth
composer. Tests cover POST/PATCH/DELETE/POST, revision preservation, no count
change on failure, all public read viewer hints, explicit reply publication and
account-switch draft protection. Phone layout previews were regenerated and
visually inspected. Static analysis of the changed App surfaces is clean.

Run from `ansible_node/app`:

```sh
flutter test test/v3_engagement_actions_test.dart test/reaction_bar_test.dart \
  test/app_view_timeline_client_test.dart test/v3_editorial_redesign_test.dart \
  test/v3_thin_client_test.dart test/v3_native_lifecycle_test.dart \
  test/v3_notifications_test.dart test/v3_oauth_composer_ui_test.dart
```
