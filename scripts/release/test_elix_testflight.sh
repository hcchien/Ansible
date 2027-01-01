#!/bin/bash
# Exercise release checks in a disposable repository without signing or uploading.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/elix-testflight-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
app=ansible_node/app
script=scripts/release/elix_testflight.sh
mkdir -p scripts/release "$app/config" "$app/ios" tools/trusted_chain/evidence bin
cp "$root/$script" "$script"
cp "$root/Makefile" .
cp "$root/$app/pubspec.yaml" "$app/"
cp "$root/$app/config/"{production,testflight_prod}.json "$app/config/"
cp "$root/$app/ios/"ExportOptions-TestFlight*.plist "$app/ios/"
cp "$root/tools/trusted_chain/evidence/prod-cv-genesis.json" tools/trusted_chain/evidence/
printf 'deliverables/\n.dart_tool/\nbin/flutter.calls\n' > .gitignore
export FLUTTER_BIN="$PWD/bin/flutter"
export PATH="$PWD/bin:$PATH"
cat > "$FLUTTER_BIN" <<'STUB'
#!/bin/bash
echo "$*" >> "$FLUTTER_BIN.calls"
exit "${TEST_FLUTTER_EXIT:-42}"
STUB
printf '#!/bin/bash\necho unexpected >> "$FLUTTER_BIN.calls"\nexit 99\n' > bin/xcodebuild
chmod +x bin/*
unset ENV TEST_FLUTTER_EXIT
git init -q
snapshot() {
  git add .
  git -c user.name=Test -c user.email=test@example.invalid -c commit.gpgsign=false commit -qm fixture
}
reject() {
  local expected="$1" output
  shift
  if output=$("$@" 2>&1); then
    echo "Unexpected success: $*" >&2
    exit 1
  fi
  [[ "$output" == *"$expected"* ]] || { echo "$output" >&2; exit 1; }
}
snapshot
git rev-parse HEAD > .git/REBASE_HEAD
for state in rebase-merge rebase-apply; do
  mkdir ".git/$state"
  reject "Git operation in progress: $state" bash "$script" --preflight
  rmdir ".git/$state"
done
bash "$script" --preflight | grep -F 'config/testflight_prod.json'
make ios-testflight-preflight | grep -F 'Preflight passed'
bash "$script" --dry-run --env=prod | grep -F 'Preflight passed'
reject 'only supports' bash "$script" --env staging --preflight
reject 'only supports' bash "$script" --env=staging --env prod --preflight
reject 'only supports' make ios-testflight ENV=staging
reject 'only supports' make ios-testflight-preflight ENV=staging
reject 'requires --upload' bash "$script" --reuse-build
reject 'No verified build' bash "$script" --verify-only
test ! -d deliverables
test ! -e "$FLUTTER_BIN.calls"
bash "$script" --bump-build
git diff --exit-code -- . ":(exclude)$app/pubspec.yaml"
if git diff --quiet -- "$app/pubspec.yaml"; then exit 1; fi
reject 'not clean' bash "$script" --preflight
snapshot
python3 - <<'PY'
import json, pathlib
for p in pathlib.Path('ansible_node/app/config').glob('*.json'):
    config = json.loads(p.read_text())
    config['ANSIBLE_ALLOW_INSECURE_SIGNING_FALLBACK'] = True
    p.write_text(json.dumps(config))
PY
snapshot
reject 'Unexpected production configuration' bash "$script" --preflight
git restore --source=HEAD~1 -- "$app/config"
snapshot
mkdir -p "$app/.dart_tool" deliverables/ios
touch "$app/.dart_tool/package_config.json" deliverables/ios/current-prod.json
reject 'Full Flutter analysis' bash "$script"
test "$(wc -l < "$FLUTTER_BIN.calls")" -eq 1
grep -F 'analyze --no-pub' "$FLUTTER_BIN.calls"
test -f deliverables/ios/current-prod.json
# Simulate passing analysis/tests. Stop at missing IPA, before any signing or upload.
printf '#!/bin/bash\n[[ "$3" == test-flutter ]]\n' > bin/make
chmod +x bin/make
snapshot
for package in domain store ap nostr did vc; do
  mkdir -p "ansible_core/$package/.dart_tool"
  touch "ansible_core/$package/.dart_tool/package_config.json"
done
export TEST_FLUTTER_EXIT=0
reject 'found 0 matching exports' bash "$script" --build-only
grep -F 'test --no-pub --dart-define-from-file=config/testflight_prod.json' "$FLUTTER_BIN.calls"
grep -F 'build ipa --release --no-pub --dart-define-from-file=config/testflight_prod.json' "$FLUTTER_BIN.calls"
test ! -e deliverables/ios/current-prod.json
python3 - <<'CHECK'
from pathlib import Path
import plistlib
out = Path('deliverables/ios')
options, = out.glob('*/ExportOptions-export.plist')
export = plistlib.loads(options.read_bytes())
assert export['destination'] == 'export'
assert export['manageAppVersionAndBuildNumber'] is False
assert not list(out.glob('*/ExportOptions-upload.plist'))
CHECK
echo 'TestFlight script checks passed.'
