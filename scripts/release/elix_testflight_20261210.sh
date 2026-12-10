#!/bin/bash
# Elix V3 TestFlight release. Run in a normal macOS Terminal with Xcode access.
# Source was checked against b14a9b973d382ceec895c03d1e7a834d4790a7a9.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP_DIR="$REPO_ROOT/ansible_node/app"
RELEASE_DIR="$REPO_ROOT/deliverables/ios/1.0.17-2026121001"
FLUTTER_BIN="${FLUTTER_BIN:-/opt/homebrew/share/flutter/bin/flutter}"
ARCHIVE_PATH="$APP_DIR/build/ios/archive/Runner.xcarchive"
VERSION=1.0.17
BUILD_NUMBER=2026121001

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

FLUTTER_SUPPRESS_ANALYTICS=true "$FLUTTER_BIN" --no-version-check --suppress-analytics \
  build ipa --release --no-pub \
  --build-name="$VERSION" --build-number="$BUILD_NUMBER" \
  --dart-define-from-file=config/production.json \
  --export-options-plist="$RELEASE_DIR/ExportOptions-export.plist" \
  2>&1 | tee "$RELEASE_DIR/build.log"

# Check the exported IPA, including production entitlements, before upload.
python3 - "$APP_DIR/build/ios/ipa" "$RELEASE_DIR" "$VERSION" "$BUILD_NUMBER" <<'PY'
import pathlib, plistlib, shutil, subprocess, sys, tempfile, zipfile
ipa_dir, out = map(pathlib.Path, sys.argv[1:3])
version, build = sys.argv[3:5]
ipas = list(ipa_dir.glob('*.ipa'))
if len(ipas) != 1:
    raise SystemExit(f'Expected exactly one exported IPA; found {len(ipas)}. Upload stopped.')
with tempfile.TemporaryDirectory(prefix='elix-verify-') as tmp:
    with zipfile.ZipFile(ipas[0]) as z:
        z.extractall(tmp)
    apps = list((pathlib.Path(tmp) / 'Payload').glob('*.app'))
    if len(apps) != 1:
        raise SystemExit('Expected one application payload. Upload stopped.')
    app = apps[0]
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    expected = {'CFBundleIdentifier': 'com.reviz.elix',
                'CFBundleShortVersionString': version, 'CFBundleVersion': build}
    for key, value in expected.items():
        if info.get(key) != value:
            raise SystemExit(f'{key}: expected {value}, got {info.get(key)}. Upload stopped.')
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
    result = subprocess.run(['codesign', '-d', '--entitlements', ':-', str(app)],
                            capture_output=True, check=True)
    data = result.stdout
    start, end = data.find(b'<?xml'), data.find(b'</plist>')
    if start < 0 or end < 0:
        raise SystemExit('Cannot read signed entitlements. Upload stopped.')
    entitlements = plistlib.loads(data[start:end + len(b'</plist>')])
    if entitlements.get('get-task-allow') is not False:
        raise SystemExit('Development entitlement detected. Upload stopped.')
    if entitlements.get('aps-environment') != 'production':
        raise SystemExit('Production APNs entitlement missing. Upload stopped.')
    if entitlements.get('application-identifier') != 'K3X2X4CL3H.com.reviz.elix':
        raise SystemExit('Unexpected signing team/application. Upload stopped.')
shutil.copy2(ipas[0], out / ipas[0].name)
print(f'Verified {version} ({build}), com.reviz.elix, production distribution signature.')
PY

# Uses the existing Xcode Apple account. No API key or password is embedded here.
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$RELEASE_DIR/ExportOptions-upload.plist" \
  -exportPath "$RELEASE_DIR/upload" \
  2>&1 | tee "$RELEASE_DIR/upload.log"

printf '\nUpload command completed. Check Apple processing and internal group availability:\n'
printf '%s\n' 'https://appstoreconnect.apple.com/apps/6792972380/testflight/ios'
printf 'Logs and IPA: %s\n' "$RELEASE_DIR"
