# ansible_node

Flutter desktop/mobile/web UI for running an Ansible node locally. This target shares domain + store packages from `ansible_core/` and is bootstrapped via the scripts in `ansible_cli/`.

## Getting Started

```bash
cd ansible_node/app
flutter pub get
flutter run -d macos   # or linux/windows/web
```

The app defaults to the local development environment. Override environment
settings with Flutter dart-defines:

```bash
flutter run -d macos \
  --dart-define=ANSIBLE_APP_ENV=dev \
  --dart-define=ANSIBLE_RELAY_BASE_URL=http://127.0.0.1:4001 \
  --dart-define=ANSIBLE_ISSUER_BASE_URL=http://localhost:4002 \
  --dart-define=ANSIBLE_ATPROTO_BASE_URL=http://127.0.0.1:4001
```

For staging or production builds, set the same keys to the deployed hosts. A
production build must use HTTPS, non-local endpoints, and disable insecure
fallbacks:

```bash
flutter build ios --release \
  --dart-define=ANSIBLE_APP_ENV=prod \
  --dart-define=ANSIBLE_RELAY_BASE_URL=https://relay.elix.cool \
  --dart-define=ANSIBLE_ISSUER_BASE_URL=https://issuer.elix.cool \
  --dart-define=ANSIBLE_ATPROTO_BASE_URL=https://relay.elix.cool \
  --dart-define=ANSIBLE_ALLOW_INSECURE_IDENTITY_FALLBACK=false \
  --dart-define=ANSIBLE_ALLOW_INSECURE_SIGNING_FALLBACK=false
```

When `ANSIBLE_APP_ENV=prod`, the app fails fast on startup if relay, issuer, or
AT Protocol endpoints are local/insecure, or if either insecure fallback is
enabled.

## TestFlight Configuration

There is currently no hosted staging environment, and none is planned for now.
The endpoints and community-verification issuer settings in
[config/testflight.json](config/testflight.json) are intentionally empty because
that file previously pointed to the development domains, which have been retired.
Do not use this file for builds.

For TestFlight builds, use
[config/testflight_prod.json](config/testflight_prod.json):

```bash
cd ansible_node/app
flutter build ios --release --dart-define-from-file=config/testflight_prod.json
```

## iOS staging on a device

Set `IOS_DEVICE_ID` from `flutter devices`. The script defaults to a wireless
connection and the Mac’s en0 address. For local HTTP it starts an attached
Debug session. Keep Flutter running while testing. Use test accounts only.

```bash
cd ansible_node/app
export IOS_DEVICE_ID="your-device-udid"
ANSIBLE_LOCAL_HOST_IP=10.0.0.58 scripts/install_ios_staging_release.sh --watchdog-clang-probe
```

The default Relay and AT Protocol port is 4001 and the Issuer port is 4002.
For standalone Release, supply HTTPS URLs trusted by the device for both
services. AT Protocol defaults to the Relay URL. Any HTTP endpoint selects
Debug. Release and Profile keep local HTTP disabled.

```bash
ANSIBLE_RELAY_BASE_URL=https://relay.example.org \
ANSIBLE_ISSUER_BASE_URL=https://issuer.example.org \
scripts/install_ios_staging_release.sh --dry-run
```

Replace the example hosts with your test services. Remove `--dry-run` to install.
Use `--stay-attached` for an interactive Release session. The script passes
staging settings through `flutter run` so the app can validate them at startup.

### Xcode clang probe hang

With Xcode 26.5, release builds can stall after `Running Xcode build...` while a
SwiftBuildService child process runs a metadata probe like:

```text
clang -v -E -dM ... -c /dev/null
```

Sampling showed that probe blocked in `write()`. Killing only that stuck clang
probe let Xcode continue and complete the build. The script's
`--watchdog-clang-probe` option automates that workaround, scoped to descendant
processes of the current Flutter command and only for probes older than
`WATCHDOG_CLANG_PROBE_AFTER_SECONDS` seconds.
