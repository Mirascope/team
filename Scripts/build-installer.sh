#!/bin/bash
# Build only the isolated, personal test app. Never package the private key.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/test-identity.sh
: "${TEAM_PERSONAL_ID:?Set the Personal Team used for Team A}"
export CARGO_TARGET_DIR="$PWD/.build/installer-target"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
cargo build --manifest-path Installer/Native/Cargo.toml --locked --release --target aarch64-apple-ios
python3 Scripts/stage-installer.py
xcodebuild -quiet -project .build/installer/Installer.xcodeproj -scheme Installer \
  -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath .build/installer-product \
  -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic build
app="$PWD/.build/installer-product/Build/Products/Debug-iphoneos/Installer.app"
codesign --verify --deep --strict "$app"
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = "$app_prefix.installer"
echo "$app"
