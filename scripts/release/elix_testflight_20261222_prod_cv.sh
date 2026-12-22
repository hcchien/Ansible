#!/bin/bash
# Elix V3 TestFlight release. Run in a normal macOS Terminal with Xcode access.
# Production only. No test identities or mock credentials.
# Stops before building/uploading if analysis or regression tests fail.
set -euo pipefail
export CI=true
export DASH__SUPPRESS_ANALYTICS=true

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP_DIR="$REPO_ROOT/ansible_node/app"
RELEASE_DIR="$REPO_ROOT/deliverables/ios/1.0.17-2026122202"
FLUTTER_BIN="${FLUTTER_BIN:-/opt/homebrew/share/flutter/bin/flutter}"
ARCHIVE_PATH="$APP_DIR/build/ios/archive/Runner.xcarchive"
VERSION=1.0.17
BUILD_NUMBER=2026122202
MODE="${1:-build-and-upload}"
case "$MODE" in
  build-and-upload|--build-only|--upload-only|--verify-only) ;;
  *) printf 'Usage: bash %s [--build-only|--upload-only|--verify-only]\n' "$0" >&2; exit 2 ;;
esac
if [[ $# -gt 1 ]]; then
  printf 'Only one mode is supported.\n' >&2
  exit 2
fi

python3 - "$APP_DIR/config/testflight_prod.json" <<'PY'
import base64, hashlib, json, pathlib, re, sys
path=pathlib.Path(sys.argv[1])
config=json.loads(path.read_text())
prod=json.loads(path.with_name('production.json').read_text())
dev=json.loads(path.with_name('testflight.json').read_text())
genesis=json.loads((path.parents[3]/'tools/trusted_chain/evidence/prod-cv-genesis.json').read_text())
digest=hashlib.sha256(json.dumps(genesis,separators=(',',':')).encode()).digest()
did='did:elix:z'+base64.b32encode(digest).decode().rstrip('=').lower()
if (config.get('ANSIBLE_APP_ENV')!='prod' or config['ANSIBLE_RELAY_BASE_URL']!='https://relay.elix.cool'
    or config['ANSIBLE_FORUM_WEB_BASE_URL']!='https://elix.cool'
    or config['ELIX_CV_ORIGIN']!='https://issuer.elix.cool'
    or config['ANSIBLE_ISSUER_BASE_URL']!=config['ELIX_CV_ORIGIN']
    or config['ELIX_CV_PASSPORT_PILOT'] is not True
    or config['ELIX_CV_ISSUER_DID']!=did or config['ELIX_CV_VERIFY_KEY']!=genesis['genesis_key']
    or not all(re.fullmatch('[a-f0-9]{64}',config[k]) for k in ['ELIX_CV_VERIFY_KEY','ELIX_CV_TRANSPORT_PUBLIC_KEY'])
    or any(dev[k]==config[k] for k in dev if k.startswith('ELIX_CV_'))
    or set(config)!=set(prod)|{'ELIX_CV_PASSPORT_PILOT','ELIX_CV_ORIGIN','ELIX_CV_VERIFY_KEY','ELIX_CV_TRANSPORT_PUBLIC_KEY','ELIX_CV_ISSUER_DID'}
    or any(config.get(k)!=v for k,v in prod.items())):
    raise SystemExit('Unexpected production configuration. Release stopped.')
PY
mkdir -p "$RELEASE_DIR"
cd "$APP_DIR"

# Preserve the exact requested build number during export and upload.
python3 - "$APP_DIR/ios/ExportOptions-TestFlight.plist" "$RELEASE_DIR" <<'PY'
import plistlib, sys
from pathlib import Path
options = plistlib.loads(Path(sys.argv[1]).read_bytes())
options['manageAppVersionAndBuildNumber'] = False
out = Path(sys.argv[2])
for destination in ['export', 'upload']:
    options['destination'] = destination
    (out / f'ExportOptions-{destination}.plist').write_bytes(plistlib.dumps(options))
PY

if [[ "$MODE" == build-and-upload || "$MODE" == --build-only ]]; then
FLUTTER_SUPPRESS_ANALYTICS=true "$FLUTTER_BIN" --no-version-check --suppress-analytics \
  analyze --no-pub lib/services/legacy_claim.dart lib/screens/legacy_claim_screen.dart lib/services/community_{grant,ios,exchange,client}.dart lib/screens/community_verification.dart lib/services/v3_verification_client.dart test/v3_native_lifecycle_test.dart test/v3_phase2_verification_test.dart lib/screens/{consensus_screen,taste_screen,community_witness_preview}.dart lib/services/v3_relay_client.dart test/v3_private_author_test.dart test/v3_legacy_claim_test.dart test/v3_board_subscriptions_test.dart lib/services/v3_safety_state.dart lib/screens/v3_terms_gate.dart lib/screens/v3_safety_screen.dart lib/widgets/v3_safety_actions.dart lib/widgets/report_dialog.dart lib/screens/terms_acceptance_screen.dart lib/services/terms_acceptance_store.dart test/v3_safety_test.dart test/v3_progressive_feed_test.dart lib/widgets/v3_reaction_actions.dart lib/widgets/reaction_picker.dart \
  lib/screens/v3_discard_draft.dart lib/screens/v3_reply_composer.dart test/v3_notifications_screen_test.dart test/v3_engagement_actions_test.dart \
  lib/services/v3_notification_read_store.dart \
  lib/services/v3_notifications.dart lib/screens/v3_notifications_screen.dart \
  lib/services/v3_thin_client_service.dart \
  lib/services/v3_session_store.dart lib/screens/v3_thin_client_shell.dart \
  lib/screens/v3_verification_widgets.dart lib/screens/v3_public_composer.dart \
  lib/screens/v3_editorial_widgets.dart lib/widgets/reaction_bar.dart lib/services/app_view_timeline_client.dart \
  test/v3_editorial_redesign_test.dart test/v3_oauth_composer_ui_test.dart test/reaction_bar_test.dart \
  2>&1 | tee "$RELEASE_DIR/analyze.log"
FLUTTER_SUPPRESS_ANALYTICS=true "$FLUTTER_BIN" --no-version-check --suppress-analytics \
  test --no-pub --dart-define-from-file=config/testflight_prod.json test/{consensus,taste,community_verification,community_witness,ansible_design_system,elix_content_sharing,content_detail_engagement}_test.dart test/v3_private_author_test.dart test/v3_legacy_claim_test.dart test/v3_board_subscriptions_test.dart test/v3_safety_test.dart test/safety_compliance_test.dart test/v3_progressive_feed_test.dart test/v3_engagement_actions_test.dart test/v3_notification_read_store_test.dart test/v3_notifications_test.dart test/v3_notifications_screen_test.dart \
  test/v3_passkey_login_test.dart test/v3_thin_client_test.dart \
  test/v3_phase2_verification_test.dart test/v3_native_lifecycle_test.dart \
  test/v3_oauth_composer_ui_test.dart test/v3_editorial_redesign_test.dart \
  test/app_view_timeline_client_test.dart test/reaction_bar_test.dart \
  2>&1 | tee "$RELEASE_DIR/test.log"
FLUTTER_SUPPRESS_ANALYTICS=true "$FLUTTER_BIN" --no-version-check --suppress-analytics \
  build ipa --release --no-pub \
  --build-name="$VERSION" --build-number="$BUILD_NUMBER" \
  --dart-define-from-file=config/testflight_prod.json \
  --export-options-plist="$RELEASE_DIR/ExportOptions-export.plist" \
  2>&1 | tee "$RELEASE_DIR/build.log"
fi

# Check the exported IPA, including production entitlements, before upload.
python3 - "$APP_DIR/build/ios/ipa" "$RELEASE_DIR" "$VERSION" "$BUILD_NUMBER" "$ARCHIVE_PATH" <<'PY'
import json, pathlib, plistlib, shutil, subprocess, sys, tempfile, zipfile
ipa_dir, out = map(pathlib.Path, sys.argv[1:3])
version, build = sys.argv[3:5]
expected = {'CFBundleIdentifier': 'com.reviz.elix',
            'CFBundleShortVersionString': version, 'CFBundleVersion': build}
# Older exports may share this directory. Select by embedded metadata, not name
# or modification time; never remove previous release artifacts.
ipas = []
for candidate in sorted(ipa_dir.glob('*.ipa')):
    try:
        with zipfile.ZipFile(candidate) as z:
            infos = [n for n in z.namelist() if n.startswith('Payload/')
                     and n.endswith('.app/Info.plist') and n.count('/') == 2]
            if len(infos) != 1:
                continue
            info = plistlib.loads(z.read(infos[0]))
        if all(info.get(k) == v for k, v in expected.items()):
            ipas.append(candidate)
    except (zipfile.BadZipFile, ValueError, KeyError):
        continue
if len(ipas) != 1:
    raise SystemExit(f'Expected one IPA for com.reviz.elix {version} ({build}); '
                     f'found {len(ipas)} matching exports. Upload stopped.')
print(f'Selected IPA: {ipas[0].name}', flush=True)
config=json.loads(pathlib.Path('config/testflight_prod.json').read_text())
def verify_prod(binary):
    if not all(config[k].encode() in binary for k in ('ANSIBLE_RELAY_BASE_URL','ANSIBLE_ISSUER_BASE_URL')):
        raise SystemExit('Missing production endpoints.')
    if any(v in binary for v in (b'https://relay-dev.elix.cool',b'https://issuer-dev.elix.cool')):
        raise SystemExit('Staging endpoint detected.')
    if '三支不同的手機'.encode('utf-16le') not in binary or not all(
        config[k].encode() in binary for k in ('ELIX_CV_ISSUER_DID','ELIX_CV_VERIFY_KEY','ELIX_CV_TRANSPORT_PUBLIC_KEY')):
        raise SystemExit('Missing pilot or incorrect issuer keys.')
with zipfile.ZipFile(ipas[0]) as z:
    verify_prod(z.read('Payload/Runner.app/Frameworks/App.framework/App'))
# xcodebuild uploads the archive, so validate that it is the same target release.
archive = pathlib.Path(sys.argv[5])
verify_prod((archive / 'Products/Applications/Runner.app/Frameworks/App.framework/App').read_bytes())
archive_info = plistlib.loads((archive / 'Info.plist').read_bytes())
properties = archive_info.get('ApplicationProperties', {})
if not all(properties.get(k) == v for k, v in expected.items()):
    raise SystemExit('Archive does not match the requested release. Upload stopped.')
if properties.get('Team') != 'K3X2X4CL3H':
    raise SystemExit('Archive signing team does not match. Upload stopped.')
with tempfile.TemporaryDirectory(prefix='elix-verify-') as tmp:
    with zipfile.ZipFile(ipas[0]) as z:
        z.extractall(tmp)
    apps = list((pathlib.Path(tmp) / 'Payload').glob('*.app'))
    if len(apps) != 1:
        raise SystemExit('Expected one application payload. Upload stopped.')
    app = apps[0]
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    for key, value in expected.items():
        if info.get(key) != value:
            raise SystemExit(f'{key}: expected {value}, got {info.get(key)}. Upload stopped.')
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    result = subprocess.run(['codesign', '-d', '--entitlements', ':-', str(app)],
                            capture_output=True, check=True)
    entitlements = None
    for data in (result.stdout, result.stderr):
        start, end = data.find(b'<?xml'), data.find(b'</plist>')
        if start >= 0 and end >= 0:
            entitlements = plistlib.loads(data[start:end + len(b'</plist>')])
            break
    if entitlements is None:
        raise SystemExit('Cannot read signed entitlements. Upload stopped.')
    if 'webcredentials:elix.cool' not in entitlements.get('com.apple.developer.associated-domains',[]):
        raise SystemExit('Missing production passkey domain.')
    if entitlements.get('get-task-allow') is not False:
        raise SystemExit('Development entitlement detected. Upload stopped.')
    if entitlements.get('aps-environment') != 'production':
        raise SystemExit('Production APNs entitlement missing. Upload stopped.')
    if entitlements.get('application-identifier') != 'K3X2X4CL3H.com.reviz.elix':
        raise SystemExit('Unexpected signing team/application. Upload stopped.')
shutil.copy2(ipas[0], out / ipas[0].name)
print(f'Verified {version} ({build}), com.reviz.elix, production distribution signature.')
PY

if [[ "$MODE" == --verify-only || "$MODE" == --build-only ]]; then
  printf 'Verification completed; nothing uploaded.\n'
  exit 0
fi

# Uses the existing Xcode Apple account. No API key or password is embedded here.
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$RELEASE_DIR/ExportOptions-upload.plist" \
  -exportPath "$RELEASE_DIR/upload" \
  2>&1 | tee "$RELEASE_DIR/upload.log"

printf '\nUpload command completed. Check Apple processing and internal group availability:\n'
printf '%s\n' 'https://appstoreconnect.apple.com/apps/6792972380/testflight/ios'
printf 'Logs and IPA: %s\n' "$RELEASE_DIR"
