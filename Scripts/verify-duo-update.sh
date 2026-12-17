#!/bin/bash
# Read-only postflight. Reconnect only after the phone finishes the update.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
source Scripts/test-identity.sh
: "${TEAM_PERSONAL_ID:?Use the original Personal Team}"
device=${1:?Supply the Duo UDID}
run=${2:?Supply the original checkpoint run name}
[[ $device =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$ && $run =~ ^run\.[[:alnum:]]{6}$ ]] || exit 2
base="$PWD/.build/$build_folder-checkpoints/$run"
test -f "$base/reopened.json"
out=$(mktemp -d "$base/postflight.XXXXXX")
xcrun devicectl device info apps --device "$device" --bundle-id "$app_prefix.experiment" \
    --timeout 15 --json-output "$out/app.json" >/dev/null
python3 - "$out/app.json" "$app_prefix.experiment" <<'PY'
import json, sys
apps = json.load(open(sys.argv[1]))["result"]["apps"]
if len(apps) != 1 or apps[0]["bundleIdentifier"] != sys.argv[2] or apps[0]["bundleVersion"] != "3":
    sys.exit("Expected Mirascope build 3 on the Duo. No build C verification recorded.")
PY
read_device_file() {
    xcrun devicectl device copy from --device "$device" --timeout 20 \
        --domain-type appDataContainer --domain-identifier "$app_prefix.$1" \
        --source "$2" --destination "$out/$3" >/dev/null
}
read_device_file installer 'Library/Application Support/latest.txt' receipt.txt
read_device_file installer 'Documents/last-build.txt' build.txt
read_device_file installer 'Documents/Mirascope-C-unsigned.ipa' input.ipa
read_device_file experiment 'Library/Application Support/team-journal.json' C.json
python3 - "$out" <<'PY'
from pathlib import Path
import hashlib, sys
out = Path(sys.argv[1])
digest = hashlib.sha256((out/'input.ipa').read_bytes()).hexdigest()
if (out/'build.txt').read_text().splitlines() != ['Ready: Mirascope-C-unsigned.ipa', 'SHA-256: '+digest]:
    sys.exit("MiraStore archive and log do not match.")
receipt = (out/'receipt.txt').read_text()
if not receipt.startswith('Verified installation of build 3 · ') or not receipt.endswith(' · '+digest[:12]):
    sys.exit("No matching MiraStore receipt for this archive.")
print("PASS: build 3 installed, MiraStore digest and receipt agree.")
PY
python3 Scripts/check-checkpoint.py "$base/A.json" "$base/B.json" "$out/C.json"
echo "Build C evidence in $out"
