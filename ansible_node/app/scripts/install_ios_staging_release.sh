#!/bin/bash
# Build and install an iOS staging build. Local HTTP requires an attached Debug session.
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

IOS_DEVICE_ID="${IOS_DEVICE_ID:-}"
IOS_DEVICE_CONNECTION="${IOS_DEVICE_CONNECTION:-wireless}"
ANSIBLE_APP_ENV="${ANSIBLE_APP_ENV:-staging}"
ANSIBLE_USES_REAL_RUST_BRIDGE="${ANSIBLE_USES_REAL_RUST_BRIDGE:-true}"
WATCHDOG_CLANG_PROBE=false
WATCHDOG_CLANG_PROBE_AFTER_SECONDS="${WATCHDOG_CLANG_PROBE_AFTER_SECONDS:-45}"
STAY_ATTACHED=false
DRY_RUN=false

usage() {
  cat <<'USAGE'
Usage: scripts/install_ios_staging_release.sh [options]

Use an attached Debug session for LAN HTTP. With HTTPS on all endpoints,
install a standalone Release build. This script only accepts staging.

Options:
  --watchdog-clang-probe  Kill stuck descendant clang metadata probes after
                          WATCHDOG_CLANG_PROBE_AFTER_SECONDS seconds.
  --stay-attached         Leave flutter run attached after install/launch.
  --dry-run               Print the resolved command without running it.
  -h, --help              Show this help.

Environment:
  IOS_DEVICE_ID                         iOS device UDID. Required.
  IOS_DEVICE_CONNECTION                 Flutter device connection, default wireless.
  ANSIBLE_LOCAL_HOST_IP or LOCAL_HOST_IP Host IP reachable from the phone.
  ANSIBLE_RELAY_BASE_URL                Defaults to http://<host-ip>:4001.
  ANSIBLE_ISSUER_BASE_URL               Defaults to http://<host-ip>:4002.
  ANSIBLE_ATPROTO_BASE_URL              Defaults to relay base URL.
  WATCHDOG_CLANG_PROBE_AFTER_SECONDS    Default 45.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --watchdog-clang-probe)
      WATCHDOG_CLANG_PROBE=true
      shift
      ;;
    --stay-attached)
      STAY_ATTACHED=true
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "$IOS_DEVICE_ID" ]]; then
  echo "IOS_DEVICE_ID is required. Run 'flutter devices' to find the device UDID." >&2
  exit 1
fi

detect_host_ip() {
  if [[ -n "${ANSIBLE_LOCAL_HOST_IP:-}" ]]; then
    printf '%s\n' "$ANSIBLE_LOCAL_HOST_IP"
    return
  fi
  if [[ -n "${LOCAL_HOST_IP:-}" ]]; then
    printf '%s\n' "$LOCAL_HOST_IP"
    return
  fi
  ipconfig getifaddr en0 2>/dev/null || true
}

if [[ "$ANSIBLE_APP_ENV" != staging ]]; then
  echo "Use this script only for staging. For production use install_ios_prod_release.sh." >&2
  exit 2
fi

if [[ -z "${ANSIBLE_RELAY_BASE_URL:-}" || -z "${ANSIBLE_ISSUER_BASE_URL:-}" ]]; then
  LOCAL_IP="$(detect_host_ip)"
  if [[ -z "$LOCAL_IP" ]]; then
    echo "Could not detect local host IP. Set ANSIBLE_LOCAL_HOST_IP." >&2
    exit 1
  fi
  ANSIBLE_RELAY_BASE_URL="${ANSIBLE_RELAY_BASE_URL:-http://${LOCAL_IP}:4001}"
  ANSIBLE_ISSUER_BASE_URL="${ANSIBLE_ISSUER_BASE_URL:-http://${LOCAL_IP}:4002}"
fi
ANSIBLE_ATPROTO_BASE_URL="${ANSIBLE_ATPROTO_BASE_URL:-$ANSIBLE_RELAY_BASE_URL}"

BUILD_MODE=release
for endpoint in "$ANSIBLE_RELAY_BASE_URL" "$ANSIBLE_ISSUER_BASE_URL" "$ANSIBLE_ATPROTO_BASE_URL"; do
  case "$endpoint" in
    https://?*) ;;
    http://?*) BUILD_MODE=debug; STAY_ATTACHED=true ;;
    *) echo "Staging endpoints must use http:// or https://." >&2; exit 2 ;;
  esac
done
# One-shot: wipe the local DID/passkeys/keypair on launch so a fresh identity is
# created and anchored against the active relay. Use when an identity anchored on
# an old relay can't re-anchor on a newly-pointed relay. Rebuild with =false after.
ANSIBLE_RESET_LOCAL_IDENTITY_ON_START="${ANSIBLE_RESET_LOCAL_IDENTITY_ON_START-false}"
# Social discovery and timeline reads use the selected Relay.

descendants_of() {
  local root="$1"
  local pids=" $root "
  local changed=1
  local pid ppid

  while [[ "$changed" -eq 1 ]]; do
    changed=0
    while read -r pid ppid; do
      if [[ "$pids" == *" $ppid "* && "$pids" != *" $pid "* ]]; then
        pids="${pids}${pid} "
        changed=1
      fi
    done < <(ps -axo pid=,ppid= 2>/dev/null || true)
  done

  printf '%s\n' "$pids"
}

kill_stuck_clang_probes() {
  local flutter_pid="$1"
  local descendants pid ppid command now first_seen_file first_seen age
  descendants="$(descendants_of "$flutter_pid")"
  now="$(date +%s)"

  while read -r pid ppid command; do
    if [[ "$descendants" != *" $pid "* ]]; then
      continue
    fi
    if [[ "$command" != *"/clang -v -E -dM"* ]]; then
      continue
    fi
    if [[ "$command" != *"/dev/null"* ]]; then
      continue
    fi

    first_seen_file="$tmp_dir/clang-probe-${pid}.first_seen"
    if [[ ! -f "$first_seen_file" ]]; then
      printf '%s\n' "$now" > "$first_seen_file"
      continue
    fi

    first_seen="$(cat "$first_seen_file" 2>/dev/null || printf '%s\n' "$now")"
    if [[ ! "$first_seen" =~ ^[0-9]+$ ]]; then
      first_seen="$now"
    fi

    age=$((now - first_seen))
    if [[ "$age" -ge "$WATCHDOG_CLANG_PROBE_AFTER_SECONDS" ]]; then
      echo "Killing stuck Xcode clang probe pid=$pid age=${age}s"
      kill "$pid" 2>/dev/null || true
      rm -f "$first_seen_file"
    fi
  done < <(ps -axo pid=,ppid=,command= -ww 2>/dev/null || true)
}

cmd=(
  flutter run
  "--$BUILD_MODE"
  -d "$IOS_DEVICE_ID"
  --device-connection "$IOS_DEVICE_CONNECTION"
  --dart-define="ANSIBLE_APP_ENV=$ANSIBLE_APP_ENV"
  --dart-define="ANSIBLE_USES_REAL_RUST_BRIDGE=$ANSIBLE_USES_REAL_RUST_BRIDGE"
  --dart-define="ANSIBLE_ISSUER_BASE_URL=$ANSIBLE_ISSUER_BASE_URL"
  --dart-define="ANSIBLE_RELAY_BASE_URL=$ANSIBLE_RELAY_BASE_URL"
  --dart-define="ANSIBLE_ATPROTO_BASE_URL=$ANSIBLE_ATPROTO_BASE_URL"
  --dart-define="ANSIBLE_RESET_LOCAL_IDENTITY_ON_START=$ANSIBLE_RESET_LOCAL_IDENTITY_ON_START"
)

if [[ "$STAY_ATTACHED" == false ]]; then
  cmd+=(--no-resident)
fi

echo "Installing iOS $BUILD_MODE build"
if [[ "$BUILD_MODE" == debug ]]; then
  echo "HTTP staging requires Debug. Keep Flutter attached during testing."
fi
echo "  app dir:                $APP_DIR"
echo "  device:                 $IOS_DEVICE_ID ($IOS_DEVICE_CONNECTION)"
echo "  env:                    $ANSIBLE_APP_ENV"
echo "  relay base URL:         $ANSIBLE_RELAY_BASE_URL"
echo "  issuer base URL:        $ANSIBLE_ISSUER_BASE_URL"
echo "  AT Protocol base URL:   $ANSIBLE_ATPROTO_BASE_URL"
echo "  real Rust bridge:       $ANSIBLE_USES_REAL_RUST_BRIDGE"
echo "  clang probe watchdog:   $WATCHDOG_CLANG_PROBE"

if [[ "$DRY_RUN" == true ]]; then
  printf 'Command:'
  printf ' %q' "${cmd[@]}"
  printf '\n'
  exit 0
fi

cd "$APP_DIR"

if [[ "$WATCHDOG_CLANG_PROBE" == false ]]; then
  exec "${cmd[@]}"
fi

tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/elix-ios-watchdog.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT
# Preserve stdin for interactive Debug commands while the watchdog runs.
watch_probes() {
  while kill -0 "$1" 2>/dev/null; do
    sleep 2
    kill_stuck_clang_probes "$1"
  done
}
exec 3<&0
"${cmd[@]}" <&3 &
flutter_pid=$!
watch_probes "$flutter_pid" &
watchdog_pid=$!
trap 'kill "$flutter_pid" "$watchdog_pid" 2>/dev/null || true' INT TERM
status=0
wait "$flutter_pid" || status=$?
kill "$watchdog_pid" 2>/dev/null || true
wait "$watchdog_pid" 2>/dev/null || true
exit "$status"
