#!/usr/bin/env bash
# Run on a host/container with the configured Relay OTP release and DB access.
# Values are passed through environment variables, never interpolated into eval.
set -euo pipefail

if [[ $# -ne 3 && $# -ne 5 ]]; then
  printf 'Usage: %s V2_HANDLE V3_DID_OR_ACCOUNT_UUID CONSENT_REF [--apply DRY_RUN_FINGERPRINT]\n' "$0" >&2
  exit 2
fi
if [[ $# -eq 5 && ( "$4" != --apply || ! "$5" =~ ^[0-9a-f]{64}$ ) ]]; then
  printf 'Apply requires --apply and the exact 64-character dry-run fingerprint.\n' >&2
  exit 2
fi

export ELIX_MAPPING_V2_HANDLE="$1"
export ELIX_MAPPING_V3_ID="$2"
export ELIX_MAPPING_CONSENT_REF="$3"
export ELIX_MAPPING_APPLY_FINGERPRINT="${5:-}"
RELAY_RELEASE_BIN="${RELAY_RELEASE_BIN:-bin/ansible_relay}"

exec "$RELAY_RELEASE_BIN" eval '
opts = [
  v2_handle: System.fetch_env!("ELIX_MAPPING_V2_HANDLE"),
  v3_id: System.fetch_env!("ELIX_MAPPING_V3_ID"),
  consent_ref: System.fetch_env!("ELIX_MAPPING_CONSENT_REF")
]
fingerprint = System.fetch_env!("ELIX_MAPPING_APPLY_FINGERPRINT")
opts = if fingerprint == "", do: opts,
  else: opts ++ [apply: true, expected_fingerprint: fingerprint]
AnsibleRelay.Release.map_legacy_account_data(opts)
'
