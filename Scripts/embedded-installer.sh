#!/bin/bash
# Private Mirascope development build. The default never requests provisioning.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n ${TEAM_PERSONAL_ID:-} || -n ${TEAM_TEST_SUFFIX:-} || -n ${TEAM_PROFILE:-} ]]; then
    echo "Unset Personal Team and profile overrides for the Mirascope installer." >&2
    exit 2
fi
source Scripts/test-identity.sh
export TEAM_EMBEDDED=1
export CARGO_TARGET_DIR="$PWD/.build/installer-target"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
if ! command -v cargo >/dev/null && [[ -x .build/cargo/bin/cargo ]]; then
    export CARGO_HOME="$PWD/.build/cargo" RUSTUP_HOME="$PWD/.build/rustup" PATH="$PWD/.build/cargo/bin:$PATH"
fi
mode=${1:-check}
device=${2:-}
case "$mode" in
    check)
        product=.build/embedded-check
        opts=(-destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO)
        [[ -d .build/Device-Team/Build/Products/Debug-iphoneos/Team.app ]] || {
            echo "A local Mirascope Team development build is required to stage its public certificate and profile." >&2; exit 2
        } ;;
    sign|install)
        [[ $device =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$ ]] || { echo "Expected Duo UDID." >&2; exit 2; }
        export MIRA_ENROLL_DEVICE="$device"
        product=.build/embedded-device
        opts=(-destination "platform=iOS,id=$device" -destination-timeout 30 -allowProvisioningUpdates)
        # Refresh the original Team build first. Do not register devices or install Team here.
        xcodebuild -quiet -project Team.xcodeproj -scheme Team -configuration Debug \
            -derivedDataPath .build/Device-Team "${opts[@]}" "DEVELOPMENT_TEAM=$signing_team" build
        python3 Scripts/check-embedded.py team "$device" ;;
    *) echo "Usage: $0 check | sign UDID | install UDID" >&2; exit 2 ;;
esac
cargo build --manifest-path Installer/Native/Cargo.toml --locked --release --target aarch64-apple-ios
python3 Scripts/stage-installer.py
xcodebuild -quiet -project .build/installer-mirascope/Installer.xcodeproj -scheme Installer \
    -configuration Debug -derivedDataPath "$product" "${opts[@]}" build
app="$product/Build/Products/Debug-iphoneos/Installer.app"
python3 Scripts/check-embedded.py "$mode" "$device" "$app"
if [[ "$mode" == install ]]; then
    xcrun devicectl device install app --device "$device" "$app" --timeout 90
    xcrun devicectl device process launch --device "$device" --timeout 30 "$app_prefix.installer"
fi
