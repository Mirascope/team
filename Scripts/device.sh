#!/bin/bash
# Usage: Scripts/device.sh <physical UDID> [team|builder] [xcode|usb|check]
# Run only against the owner's unlocked test phone. Does not uninstall apps.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/test-identity.sh
device="${1:?Supply the hardware UDID from Xcode}"
[[ "$device" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$ ]] || { echo "Use the Duo hardware UDID." >&2; exit 2; }
mode="${3:-xcode}"
case "$mode" in xcode|usb|check) ;; *) echo "Choose xcode, usb or check." >&2; exit 2 ;; esac
case "${2:-team}" in
  team) project=Team.xcodeproj; scheme=Team; bundle=$app_prefix.experiment; arg=--seed-checkpoint ;;
  builder) project=.build/builder/Builder.xcodeproj; scheme=Builder; bundle=$app_prefix.builder; arg=--build-local ;;
  *) echo "Choose team or builder." >&2; exit 2 ;;
esac
[[ -d "$project" ]] || { echo "Prepare the builder first." >&2; exit 1; }
snapshot=$(mktemp -d)
trap 'rm -f "$snapshot/lock.json" "$snapshot/details.json"; rmdir "$snapshot"' EXIT
xcrun devicectl device info lockState --device "$device" --timeout 20 --json-output "$snapshot/lock.json" >/dev/null
xcrun devicectl device info details --device "$device" --timeout 75 --json-output "$snapshot/details.json" >/dev/null
python3 - "$snapshot" "$device" "$mode" <<'PY'
import json, sys
from pathlib import Path

root = Path(sys.argv[1])
lock = json.loads((root / "lock.json").read_bytes())["result"]
info = json.loads((root / "details.json").read_bytes())["result"]
props = info.get("properties", {})
hardware = props.get("hardware", info.get("hardwareProperties", {}))
connection = props.get("connection", info.get("connectionProperties", {}))
state = props.get("state", info.get("deviceProperties", {}))
if hardware.get("udid", "").upper() != sys.argv[2].upper():
    sys.exit("Unexpected phone identifier.")
if lock.get("passcodeRequired") is not False:
    sys.exit("Unlock the phone first.")
developer = state.get("developerModeStatus")
if developer != "enabled" and not (isinstance(developer, dict) and "enabled" in developer):
    sys.exit("Developer Mode has not been confirmed.")
if sys.argv[3] == "usb" and connection.get("transportType") != "wired":
    sys.exit("Connect the Duo by USB.")
PY
dir="$PWD/.build/$build_folder-$scheme"
if [[ $mode == xcode ]]; then
    options=(-destination "platform=iOS,id=$device" -destination-timeout 25 -allowProvisioningUpdates)
    if [[ -n ${TEAM_PERSONAL_ID:-} ]]; then
        options+=(-allowProvisioningDeviceRegistration)
    fi
else
    options=(-destination 'generic/platform=iOS')
    if [[ -n ${TEAM_PROFILE:-} ]]; then
        options+=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=Apple Development" "PROVISIONING_PROFILE_SPECIFIER=$TEAM_PROFILE")
    fi
fi
xcodebuild -quiet -project "$project" -scheme "$scheme" -configuration Debug \
    -derivedDataPath "$dir" "${options[@]}" "DEVELOPMENT_TEAM=$signing_team" "PRODUCT_BUNDLE_IDENTIFIER=$bundle" build
app="$dir/Build/Products/Debug-iphoneos/$scheme.app"
codesign --verify --deep --strict "$app"
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" == "$bundle" ]] || exit 1
security cms -D -i "$app/embedded.mobileprovision" | python3 -c '
import datetime,plistlib,sys
p=plistlib.loads(sys.stdin.buffer.read())
if p["TeamIdentifier"] != [sys.argv[2]] or not p["Entitlements"].get("get-task-allow"):
    sys.exit("Expected a development profile for the selected team.")
if p["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
    sys.exit("Development profile expired.")
if sys.argv[1].upper() not in {d.upper() for d in p.get("ProvisionedDevices", [])}:
    sys.exit("Profile does not cover this phone. No installation attempted.")
' "$device" "$signing_team"
if [[ $mode == check ]]; then
    echo "$scheme passed the local signing and device checks. No installation attempted."
    exit 0
fi
if [[ $mode == usb ]]; then
    uv tool run --from pymobiledevice3==11.77.5 pymobiledevice3 apps install --udid "$device" "$app"
    echo "Open $scheme manually on the Duo."
    exit 0
fi
xcrun devicectl device install app --device "$device" "$app"
# A running app will otherwise ignore the launch arguments.
xcrun devicectl device process launch --device "$device" --terminate-existing "$bundle" "$arg"
