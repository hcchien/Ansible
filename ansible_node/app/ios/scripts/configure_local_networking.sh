#!/bin/sh
# Write NSAllowsLocalNetworking into the built Info.plist as a real Boolean.
# Only Debug may allow local HTTP; Release, Profile and any other configuration
# must keep App Transport Security strict.
set -eu

plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"

case "${ELIX_ALLOWS_LOCAL_NETWORKING:-}" in
  true|false)
    value="$ELIX_ALLOWS_LOCAL_NETWORKING"
    ;;
  *)
    echo "error: ELIX_ALLOWS_LOCAL_NETWORKING must be true or false (configuration: ${CONFIGURATION:-unknown})" >&2
    exit 1
    ;;
esac

if [ "${CONFIGURATION:-}" != "Debug" ] && [ "$value" != "false" ]; then
  echo "error: Local HTTP networking is only allowed in Debug (configuration: ${CONFIGURATION:-unknown})" >&2
  exit 1
fi

/usr/bin/python3 - "$plist" "$value" <<'PY'
import plistlib
import sys

path, value = sys.argv[1], sys.argv[2] == "true"
with open(path, "rb") as f:
    raw = f.read()
info = plistlib.loads(raw)
info.setdefault("NSAppTransportSecurity", {})["NSAllowsLocalNetworking"] = value
fmt = plistlib.FMT_BINARY if raw.startswith(b"bplist") else plistlib.FMT_XML
with open(path, "wb") as f:
    f.write(plistlib.dumps(info, fmt=fmt))
PY
