#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/test-identity.sh
: "${TEAM_PERSONAL_ID:?Set the Duo Personal Team}"
export CARGO_TARGET_DIR="$PWD/.build/installer-target"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
cargo build --offline --manifest-path Installer/Native/Cargo.toml --locked --release --target aarch64-apple-ios
python3 Scripts/stage-companions.py
for product in Team Installer; do
  dir=".build/companions/$product"
  xcodebuild -quiet -project "$dir/$product.xcodeproj" -scheme "$product" -configuration Debug \
    -destination generic/platform=iOS -derivedDataPath "$dir/product" CURRENT_PROJECT_VERSION="${BUILD_NUMBER:-14}" build
  app="$dir/product/Build/Products/Debug-iphoneos/$product.app"
  codesign --verify --deep --strict "$app"
  python3 - "$app" <<'PY'
import base64, os, plistlib, sys
from pathlib import Path
app = Path(sys.argv[1])
rehearsal = app.name == "Installer.app" and os.environ.get("MIRA_SIGNING_REHEARSAL") == "1"
if (app/"Rehearsal.plist").exists() != rehearsal:
    raise SystemExit("Unexpected signing fixture state")
files = plistlib.loads((app/"Kit.plist").read_bytes())["resources"]
assert "Rehearsal.plist" not in files
for file in files:
    if not (app/file).is_file(): raise SystemExit("Missing " + file)
assert base64.b64decode((app/"Native.b64").read_bytes(), validate=True) == Path(".build/installer-target/aarch64-apple-ios/release/libteam_install.a").read_bytes()
print("Verified", app.name, len(files), "resources")
PY
done
