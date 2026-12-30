#!/bin/bash
# Unified Elix TestFlight release. Run in a normal macOS Terminal with Xcode access.
# Default: build and verify only. No test identities or mock credentials.
set -euo pipefail

usage() {
  cat <<'HELP'
Usage: bash scripts/release/elix_testflight.sh [mode] [--env prod|staging]

Default mode builds and verifies only; it never uploads.
Version and build number come from ansible_node/app/pubspec.yaml.

Modes:
  --build-only                 Run checks, build a signed IPA and verify it (default).
  --preflight, --dry-run       Read-only: check git, version, environment config and export plists.
  --verify-only                Verify existing IPA/archive from the last build of this commit and env.
  --upload                     Run all checks, build, verify, then ask for confirmation and upload.
  --bump-build                 Write the next YYYYMMDDNN build number (Asia/Taipei) to pubspec.yaml,
                               then exit. Review and commit the change before building.
  -h, --help                   Show this help.

Options:
  --env prod|staging           prod: config/testflight_prod.json (default)
                               staging: config/testflight.json with passport pilot enabled
  --reuse-build                With --upload: rerun checks and tests, then upload the last verified
                               build of this exact commit and env instead of rebuilding.
  --skip-upload-confirmation-i-am-authorized
                               With --upload: skip typing the build number at the terminal.
                               Use only after HC has approved the upload.

Environment:
  FLUTTER_BIN                  Flutter executable (default /opt/homebrew/share/flutter/bin/flutter).

Before every upload, check App Store Connect: the new build number must be higher
than every build already uploaded there. Both environments use com.reviz.elix.
https://appstoreconnect.apple.com/apps/6792972380/testflight/ios
HELP
}

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
bad_args() { printf 'Error: %s\nRun with --help for usage.\n' "$*" >&2; exit 2; }

MODE=build
MODE_SET=0
ENV_NAME=prod
REUSE=0
SKIP_CONFIRM=0

set_mode() {
  if [[ "$MODE_SET" == 1 ]]; then bad_args "Only one mode is supported."; fi
  MODE="$1"
  MODE_SET=1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --build-only) set_mode build ;;
    --preflight|--dry-run) set_mode preflight ;;
    --verify-only) set_mode verify ;;
    --upload) set_mode upload ;;
    --bump-build) set_mode bump ;;
    --env)
      if [[ $# -lt 2 ]]; then bad_args "--env requires prod or staging."; fi
      ENV_NAME="$2"; shift ;;
    --env=*) ENV_NAME="${1#--env=}" ;;
    --reuse-build) REUSE=1 ;;
    --skip-upload-confirmation-i-am-authorized) SKIP_CONFIRM=1 ;;
    *) bad_args "Unknown argument: $1" ;;
  esac
  shift
done

case "$ENV_NAME" in
  prod|staging) ;;
  *) bad_args "Unknown environment: $ENV_NAME (expected prod or staging)." ;;
esac
if [[ "$MODE" != upload ]]; then
  if [[ "$REUSE" == 1 ]]; then bad_args "--reuse-build requires --upload."; fi
  if [[ "$SKIP_CONFIRM" == 1 ]]; then bad_args "The confirmation override requires --upload."; fi
fi

export CI=true
export DASH__SUPPRESS_ANALYTICS=true
export FLUTTER_SUPPRESS_ANALYTICS=true

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP_DIR="$REPO_ROOT/ansible_node/app"
FLUTTER_BIN="${FLUTTER_BIN:-/opt/homebrew/share/flutter/bin/flutter}"
ARCHIVE_PATH="$APP_DIR/build/ios/archive/Runner.xcarchive"
IPA_DIR="$APP_DIR/build/ios/ipa"
PUBSPEC="$APP_DIR/pubspec.yaml"
POINTER="$REPO_ROOT/deliverables/ios/current-$ENV_NAME.json"

# Latest builds recorded in this repository. App Store Connect remains authoritative.
KNOWN_PROD_BUILD=2026122701
KNOWN_UPLOADED_BUILD=2026122701

if [[ "$ENV_NAME" == prod ]]; then
  CONFIG=config/testflight_prod.json
else
  CONFIG=config/testflight.json
fi

check_git() {
  local top head status hidden marker gitdir
  top="$(git -C "$REPO_ROOT" rev-parse --show-toplevel)" || die "Not a git repository."
  [[ "$(cd "$top" && pwd -P)" == "$(cd "$REPO_ROOT" && pwd -P)" ]] || die "Unexpected git repository root."
  head="$(git -C "$REPO_ROOT" rev-parse --verify 'HEAD^{commit}')" || die "HEAD is not a commit."
  status="$(git -C "$REPO_ROOT" status --porcelain --untracked-files=all --ignore-submodules=none)" || die "Cannot read git status."
  if [[ -n "$status" ]]; then
    printf '%s\n' "$status" >&2
    die "Git working tree is not clean. Commit or remove changes first."
  fi
  hidden="$(git -C "$REPO_ROOT" ls-files -v | awk '$1 ~ /^[a-z]/ || $1 ~ /^S/ {print}')" || die "Cannot inspect git index."
  if [[ -n "$hidden" ]]; then
    printf '%s\n' "$hidden" >&2
    die "Git index contains assume-unchanged or skip-worktree files."
  fi
  gitdir="$(git -C "$REPO_ROOT" rev-parse --git-dir)"
  case "$gitdir" in /*) ;; *) gitdir="$REPO_ROOT/$gitdir" ;; esac
  for marker in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD REBASE_HEAD rebase-merge rebase-apply sequencer; do
    if [[ -e "$gitdir/$marker" ]]; then die "Git operation in progress: $marker"; fi
  done
  if [[ -n "${HEAD_COMMIT:-}" && "$head" != "$HEAD_COMMIT" ]]; then
    die "HEAD changed during the release. Release stopped."
  fi
  HEAD_COMMIT="$head"
}

HEAD_COMMIT=""
command -v python3 >/dev/null 2>&1 || die "python3 is required."
check_git

if [[ "$MODE" == bump ]]; then
  python3 - "$PUBSPEC" "$KNOWN_UPLOADED_BUILD" <<'PY'
import datetime, re, sys
from pathlib import Path
path = Path(sys.argv[1])
text = path.read_bytes().decode('utf-8')
matches = list(re.finditer(r'^version:[ \t]*(\d+\.\d+\.\d+)\+(\d+)[ \t]*(?:#[^\r\n]*)?\r?$', text, re.M))
if len(matches) != 1:
    raise SystemExit('Expected one version: X.Y.Z+BUILD entry in pubspec.yaml.')
m = matches[0]
current = int(m.group(2))
baseline = max(current, int(sys.argv[2]))
today = datetime.datetime.now(datetime.timezone(datetime.timedelta(hours=8))).strftime('%Y%m%d')
if today > str(baseline)[:8]:
    new = int(today + '01')
else:
    if int(str(baseline)[-2:]) >= 99:
        raise SystemExit('Daily build number limit reached; set the build manually.')
    new = baseline + 1
if new > 2100000000:
    raise SystemExit('Build number exceeds the Android versionCode limit.')
path.write_bytes((text[:m.start(2)] + str(new) + text[m.end(2):]).encode('utf-8'))
print(f'Updated {path}: {m.group(1)}+{current} -> {m.group(1)}+{new}')
print('Check App Store Connect: this build must be higher than every uploaded build.')
print('Review and commit this change before building. Nothing was built or uploaded.')
PY
  exit 0
fi

VERSIONS="$(python3 - "$PUBSPEC" <<'PY'
import datetime, re, sys
from pathlib import Path
text = Path(sys.argv[1]).read_text()
matches = list(re.finditer(r'^version:[ \t]*(\d+\.\d+\.\d+)\+(\d+)[ \t]*(?:#[^\r\n]*)?$', text, re.M))
if len(matches) != 1:
    raise SystemExit('Expected one version: X.Y.Z+BUILD entry in ansible_node/app/pubspec.yaml.')
version, build = matches[0].groups()
if not re.fullmatch(r'\d{10}', build):
    raise SystemExit('Build number must use YYYYMMDDNN.')
try:
    datetime.datetime.strptime(build[:8], '%Y%m%d')
except ValueError:
    raise SystemExit('Build number contains an invalid date.')
if build[8:] == '00':
    raise SystemExit('Build sequence NN must be between 01 and 99.')
print(version, build)
PY
)"
read -r VERSION BUILD_NUMBER <<< "$VERSIONS"

summary() {
  printf 'Elix release\n'
  printf '  Mode:         %s\n' "$MODE"
  printf '  Environment:  %s (%s)\n' "$ENV_NAME" "$CONFIG"
  printf '  Bundle ID:    com.reviz.elix\n'
  printf '  Version:      %s\n' "$VERSION"
  printf '  Build:        %s\n' "$BUILD_NUMBER"
  printf '  Commit:       %s\n' "$HEAD_COMMIT"
}

reminder() {
  printf '\nReminder: before uploading, check App Store Connect and use a build number higher than every existing build there.\n'
  printf '  %s\n' 'https://appstoreconnect.apple.com/apps/6792972380/testflight/ios'
  printf '  Latest known uploaded production build: %s.\n' "$KNOWN_PROD_BUILD"
  printf '  Next release: bash scripts/release/elix_testflight.sh --bump-build, then commit pubspec.yaml.\n'
}
summary
reminder

check_config() {
if [[ "$ENV_NAME" == prod ]]; then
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
else
python3 - "$APP_DIR/config/testflight.json" <<'PY'
import json,sys,re,pathlib
path=pathlib.Path(sys.argv[1])
config=json.loads(path.read_text())
prod=json.loads(path.with_name('testflight_prod.json').read_text())
cv={'ELIX_CV_ORIGIN','ELIX_CV_ISSUER_DID','ELIX_CV_VERIFY_KEY','ELIX_CV_TRANSPORT_PUBLIC_KEY'}
if (config.get('ANSIBLE_APP_ENV')!='staging'
    or config.get('ANSIBLE_RELAY_BASE_URL')!='https://relay-dev.elix.cool'
    or not (config.get('ANSIBLE_ISSUER_BASE_URL')==config.get('ELIX_CV_ORIGIN')=='https://issuer-dev.elix.cool')
    or not re.fullmatch('did:elix:z[a-z2-7]{51}[aq]',config.get('ELIX_CV_ISSUER_DID',''))
    or not all(re.fullmatch('[0-9a-f]{64}',config.get(k,'')) for k in ['ELIX_CV_VERIFY_KEY','ELIX_CV_TRANSPORT_PUBLIC_KEY'])
    or {k for k in config if k.startswith('ELIX_CV_')}!=cv
    or any(config[k]==prod.get(k) for k in cv)
    or config.get('ANSIBLE_USES_REAL_RUST_BRIDGE') is not True
    or any(config.get(k) is not False for k in ['ANSIBLE_ALLOW_INSECURE_SIGNING_FALLBACK',
        'ANSIBLE_ALLOW_INSECURE_IDENTITY_FALLBACK','ANSIBLE_ENABLE_ANDROID_PASSPORT_NFC_READER_TEST',
        'ANSIBLE_RESET_LOCAL_IDENTITY_ON_START'])):
    raise SystemExit('Unexpected staging configuration. Release stopped.')
PY
fi
}

# Validate both tracked export plists. Write copies that preserve the exact
# build number. The upload copy is written only for an explicit --upload.
export_options() {
  python3 - "$APP_DIR/ios" "${1:-}" "$MODE" <<'PY'
import plistlib, sys
from pathlib import Path
ios = Path(sys.argv[1])
out, mode = sys.argv[2], sys.argv[3]
export = plistlib.loads((ios / 'ExportOptions-TestFlight.plist').read_bytes())
upload = plistlib.loads((ios / 'ExportOptions-TestFlight-Upload.plist').read_bytes())
for name, options in [('export', export), ('upload', upload)]:
    if (options.get('destination') != name
        or options.get('method') != 'app-store-connect'
        or options.get('signingStyle') != 'manual'
        or options.get('signingCertificate') != 'Apple Distribution'
        or options.get('teamID') != 'K3X2X4CL3H'
        or options.get('provisioningProfiles') != {'com.reviz.elix': 'Elix App Store Connect'}):
        raise SystemExit(f'Unexpected {name} export options. Release stopped.')
a = {k: v for k, v in export.items() if k != 'destination'}
b = {k: v for k, v in upload.items() if k != 'destination'}
if a != b:
    raise SystemExit('Export and upload options differ beyond destination. Release stopped.')
if out:
    for name, options in [('export', export), ('upload', upload)]:
        if name == 'upload' and mode != 'upload':
            continue
        options['manageAppVersionAndBuildNumber'] = False
        (Path(out) / f'ExportOptions-{name}.plist').write_bytes(plistlib.dumps(options))
PY
}

check_config
export_options

if [[ "$MODE" == upload && "$BUILD_NUMBER" -le "$KNOWN_UPLOADED_BUILD" ]]; then
  die "Build $BUILD_NUMBER is not higher than documented uploaded build $KNOWN_UPLOADED_BUILD. Bump and commit pubspec.yaml."
fi

if [[ "$MODE" == preflight ]]; then
  command -v "$FLUTTER_BIN" >/dev/null 2>&1 || printf 'Warning: Flutter not found: %s\n' "$FLUTTER_BIN" >&2
  printf '\nPreflight passed. Nothing was built or uploaded.\n'
  printf 'Full run: flutter analyze; flutter test --dart-define-from-file=%s; make test-flutter; flutter build ipa.\n' "$CONFIG"
  exit 0
fi

if [[ "$MODE" == upload && "$SKIP_CONFIRM" == 0 ]]; then
  if ! { exec 3</dev/tty && [[ -t 3 ]]; } 2>/dev/null; then
    die "Upload requires an interactive terminal. Run in macOS Terminal."
  fi
fi

if [[ "$MODE" != verify ]]; then
  command -v "$FLUTTER_BIN" >/dev/null 2>&1 || die "Flutter not found: $FLUTTER_BIN"
  if [[ "$FLUTTER_BIN" == */* ]]; then
    FLUTTER_DIR="$(cd "$(dirname "$FLUTTER_BIN")" && pwd)"
    FLUTTER_BIN="$FLUTTER_DIR/$(basename "$FLUTTER_BIN")"
    export PATH="$FLUTTER_DIR:$PATH"
  fi
fi

cd "$APP_DIR"


# Manifest binds artifacts to the commit and environment that produced them.
m() {
  python3 - "$1" "$POINTER" "$RELEASE_DIR" "$HEAD_COMMIT" "$ENV_NAME" "$VERSION" "$BUILD_NUMBER" "$ARCHIVE_PATH" "$REPO_ROOT" <<'PY'
import hashlib, json, sys
from pathlib import Path
action, pointer, release, commit, env, version, build, archive, root = sys.argv[1:10]
pointer, archive = Path(pointer), Path(archive)

def sha(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()

def fingerprint():
    h = hashlib.sha256()
    if not archive.is_dir():
        raise SystemExit('Archive is missing. Build again.')
    for p in sorted(archive.rglob('*')):
        rel = str(p.relative_to(archive))
        if p.is_symlink():
            h.update((rel + '\0link\0' + str(p.readlink()) + '\0').encode())
        elif p.is_file():
            h.update((rel + '\0file\0' + sha(p) + '\0').encode())
    return h.hexdigest()

expected = dict(commit=commit, env=env, version=version, build=build)
release = Path(release)
if action != 'write':
    if not pointer.is_file():
        raise SystemExit('No verified build recorded for this environment. Build again.')
    data = json.loads(pointer.read_text())

if action == 'locate':
    print(data['release_dir'])
elif action == 'write':
    source = Path((release / 'selected-ipa.txt').read_text().strip())
    ipa = release / source.name
    data = dict(expected, release_dir=str(release), archive_sha256=fingerprint(),
                ipa=str(ipa), ipa_sha256=sha(ipa), source_ipa=str(source))
    if sha(source) != data['ipa_sha256']:
        raise SystemExit('Copied IPA differs from source. Release stopped.')
    (release / 'manifest.json').write_text(json.dumps(data, indent=2) + '\n')
    pointer.write_text(json.dumps(data, indent=2) + '\n')
elif action == 'check':
    for key, value in expected.items():
        if data.get(key) != value:
            raise SystemExit(f'Recorded build does not match current {key}. Build again.')
    if data.get('release_dir') != str(release):
        raise SystemExit('Recorded release directory changed. Release stopped.')
    base = (Path(root) / 'deliverables/ios').resolve()
    if base not in release.resolve().parents:
        raise SystemExit('Unexpected recorded release directory. Release stopped.')
    if data.get('archive_sha256') != fingerprint():
        raise SystemExit('Archive changed since verification. Release stopped.')
    for key in ('ipa', 'source_ipa'):
        p = Path(data[key])
        if not p.is_file() or sha(p) != data['ipa_sha256']:
            raise SystemExit('IPA changed or is missing since verification. Release stopped.')
else:
    raise SystemExit('Unknown manifest action.')
PY
}

verify_artifacts() {
python3 - "$IPA_DIR" "$RELEASE_DIR" "$VERSION" "$BUILD_NUMBER" "$ARCHIVE_PATH" "$ENV_NAME" "$CONFIG" <<'PY'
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
env = sys.argv[6]
config=json.loads(pathlib.Path(sys.argv[7]).read_text())
def verify_prod(binary):
    if env == 'staging':
        if '三支不同的手機'.encode('utf-16le') not in binary or not all(
            v.encode() in binary for k,v in config.items() if k.startswith('ELIX_CV_')
        ):
            raise SystemExit('Missing pilot UI or incorrect issuer configuration. Upload stopped.')
        if config['ANSIBLE_RELAY_BASE_URL'].encode() not in binary:
            raise SystemExit('Missing staging relay endpoint.')
        return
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
archive_app_info = plistlib.loads((archive / 'Products/Applications/Runner.app/Info.plist').read_bytes())
for key, value in expected.items():
    if archive_app_info.get(key) != value:
        raise SystemExit(f'Archive app {key}: expected {value}, got {archive_app_info.get(key)}. Upload stopped.')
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
    # Check the exported, signed IPA itself, independently of source settings.
    attest = 'com.apple.developer.devicecheck.appattest-environment'
    if entitlements.get(attest) != 'production':
        raise SystemExit('Production App Attest entitlement missing. Upload stopped.')

    domains = entitlements.get('com.apple.developer.associated-domains', [])
    if not isinstance(domains, list) or not all(isinstance(d, str) for d in domains):
        raise SystemExit('Invalid associated domains. Upload stopped.')
    if 'applinks:elix.cool' not in domains:
        raise SystemExit('Missing production applinks domain. Upload stopped.')
    if any(dev in d.lower() for d in domains for dev in ('dev.elix.cool', 'relay-dev.elix.cool')):
        raise SystemExit('Development associated domain detected. Upload stopped.')

    nfc = entitlements.get('com.apple.developer.nfc.readersession.formats', [])
    if not isinstance(nfc, list) or 'TAG' not in nfc:
        raise SystemExit('NFC TAG entitlement missing. Upload stopped.')

    ats = info.get('NSAppTransportSecurity')
    if not isinstance(ats, dict) or ats.get('NSAllowsLocalNetworking') is not False:
        raise SystemExit('NSAllowsLocalNetworking must be Boolean false. Upload stopped.')
    if 'NSAllowsArbitraryLoads' in ats:
        raise SystemExit('NSAllowsArbitraryLoads must be absent. Upload stopped.')

    profile_path = app / 'embedded.mobileprovision'
    if not profile_path.is_file():
        raise SystemExit('Embedded provisioning profile missing. Upload stopped.')
    try:
        decoded = subprocess.run(['security', 'cms', '-D', '-i', str(profile_path)],
                                 capture_output=True, check=True)
        profile = plistlib.loads(decoded.stdout)
    except (subprocess.CalledProcessError, OSError, ValueError, plistlib.InvalidFileException):
        raise SystemExit('Cannot decode embedded provisioning profile. Upload stopped.')
    profile_entitlements = profile.get('Entitlements') if isinstance(profile, dict) else None
    if not isinstance(profile_entitlements, dict) or profile_entitlements.get(attest) != 'production':
        raise SystemExit('Provisioning profile lacks production App Attest entitlement. Upload stopped.')
    if profile_entitlements.get('application-identifier') != 'K3X2X4CL3H.com.reviz.elix':
        raise SystemExit('Unexpected provisioning profile application. Upload stopped.')
shutil.copy2(ipas[0], out / ipas[0].name)
(out / 'selected-ipa.txt').write_text(str(ipas[0]) + '\n')
print(f'Verified {version} ({build}), com.reviz.elix, {env}, distribution signature.')
PY
}

RELEASE_DIR=""
if [[ "$MODE" == verify || "$REUSE" == 1 ]]; then
  RELEASE_DIR="$(m locate)"
  m check
fi

if [[ "$MODE" == verify ]]; then
  verify_artifacts
  m check
  check_git
  printf 'Verification completed; nothing uploaded.\n'
  exit 0
fi

mkdir -p "$REPO_ROOT/deliverables/ios"
RUN_DIR="$(mktemp -d "$REPO_ROOT/deliverables/ios/$VERSION-$BUILD_NUMBER-$ENV_NAME-XXXXXX")"
if [[ "$REUSE" == 0 ]]; then
  RELEASE_DIR="$RUN_DIR"
  # Remove eligibility records for both environments: they share build outputs.
  rm -f "$REPO_ROOT/deliverables/ios/current-prod.json" "$REPO_ROOT/deliverables/ios/current-staging.json"
fi
step() { printf '\n==> %s\n' "$*"; }

# A fresh worktree has no Flutter packages. Restore dependencies if missing;
# git cleanliness checks below fail if tracked lockfiles change.
if [[ ! -f "$APP_DIR/.dart_tool/package_config.json" ]]; then
  step 'Restore Flutter dependencies'
  "$FLUTTER_BIN" --no-version-check --suppress-analytics pub get 2>&1 | tee "$RUN_DIR/pub-get.log"
  check_git
fi

step 'Full Flutter analysis'
"$FLUTTER_BIN" --no-version-check --suppress-analytics analyze --no-pub 2>&1 | tee "$RUN_DIR/analyze.log"

step "Full Flutter tests ($ENV_NAME configuration)"
"$FLUTTER_BIN" --no-version-check --suppress-analytics \
  test --no-pub --dart-define-from-file="$CONFIG" 2>&1 | tee "$RUN_DIR/test.log"

if [[ "$ENV_NAME" == staging ]]; then
  step 'Staging passport pilot tests'
  "$FLUTTER_BIN" --no-version-check --suppress-analytics \
    test --no-pub --dart-define-from-file="$CONFIG" --dart-define=ELIX_CV_PASSPORT_PILOT=true \
    test/community_verification_test.dart --plain-name 'passport pilot' 2>&1 | tee "$RUN_DIR/pilot-test.log"
fi

for package in domain store ap nostr did vc; do
  pkg="$REPO_ROOT/ansible_core/$package"
  if [[ ! -f "$pkg/.dart_tool/package_config.json" ]]; then
    step "Restore dependencies: ansible_core/$package"
    case "$package" in
      did|vc)
        (cd "$pkg" && "$FLUTTER_BIN" --no-version-check --suppress-analytics pub get) 2>&1 | tee "$RUN_DIR/pub-get-$package.log" ;;
      *)
        (cd "$pkg" && dart pub get) 2>&1 | tee "$RUN_DIR/pub-get-$package.log" ;;
    esac
  fi
done

check_git
step 'Canonical Flutter and package tests: make test-flutter'
make -C "$REPO_ROOT" test-flutter 2>&1 | tee "$RUN_DIR/make-test-flutter.log"

check_git
check_config
export_options "$RELEASE_DIR"

if [[ "$REUSE" == 0 ]]; then
  # Remove only intermediate outputs so an earlier IPA cannot pass as a new one.
  # Previously verified deliverables are preserved.
  rm -rf "$ARCHIVE_PATH" "$IPA_DIR"
  step "Build $ENV_NAME $VERSION ($BUILD_NUMBER)"
  if [[ "$ENV_NAME" == staging ]]; then
    "$FLUTTER_BIN" --no-version-check --suppress-analytics \
      build ipa --release --no-pub \
      --dart-define-from-file="$CONFIG" \
      --dart-define=ELIX_CV_PASSPORT_PILOT=true \
      --export-options-plist="$RELEASE_DIR/ExportOptions-export.plist" \
      2>&1 | tee "$RELEASE_DIR/build.log"
  else
    # Flutter reads the version and build number directly from pubspec.yaml.
    "$FLUTTER_BIN" --no-version-check --suppress-analytics \
      build ipa --release --no-pub \
      --dart-define-from-file="$CONFIG" \
      --export-options-plist="$RELEASE_DIR/ExportOptions-export.plist" \
      2>&1 | tee "$RELEASE_DIR/build.log"
  fi
fi

step 'Verify IPA, archive, signature and entitlements'
verify_artifacts 2>&1 | tee "$RUN_DIR/verify.log"
check_git
if [[ "$REUSE" == 0 ]]; then
  m write
else
  m check
fi

if [[ "$MODE" != upload ]]; then
  printf '\nBuild and verification completed; nothing uploaded.\nLogs and IPA: %s\n' "$RELEASE_DIR"
  exit 0
fi

printf '\nThe following build is about to be uploaded to TestFlight:\n'
summary
reminder
if [[ "$SKIP_CONFIRM" == 1 ]]; then
  printf 'Interactive confirmation skipped by explicit --skip-upload-confirmation-i-am-authorized.\n'
else
  printf 'Type the build number %s to upload, or anything else to cancel: ' "$BUILD_NUMBER" > /dev/tty
  CONFIRMATION=""
  IFS= read -r CONFIRMATION <&3 || die "No confirmation received. Upload cancelled."
  if [[ "$CONFIRMATION" != "$BUILD_NUMBER" ]]; then
    die "Confirmation did not match. Upload cancelled; nothing uploaded."
  fi
fi

# Revalidate after the human confirmation, immediately before uploading.
check_git
check_config
export_options "$RELEASE_DIR"
m check

# Uses the existing Xcode Apple account. No API key or password is embedded here.
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$RELEASE_DIR/ExportOptions-upload.plist" \
  -exportPath "$RELEASE_DIR/upload" \
  2>&1 | tee "$RELEASE_DIR/upload.log"

printf '\nUpload command completed. Check Apple processing and internal group availability:\n'
printf '%s\n' 'https://appstoreconnect.apple.com/apps/6792972380/testflight/ios'
printf 'Logs and IPA: %s\n' "$RELEASE_DIR"
