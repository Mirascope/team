#!/bin/bash
# Exercise the private build graphs with the mobile SDK and the host linker.
set -euo pipefail
cd "$(dirname "$0")/.."
kit=.build/companions
sources="$kit/Team/Team"
xcrun swiftc -parse-as-library -D DUO_WORKBENCH -module-cache-path "$kit/host-cache" \
  "$sources"/Mobile*.swift "$sources"/{PreparedToolchain,RuntimeArchive}.swift \
  Installer/App/Companion.swift Builder/Preflight.swift -o "$kit/preflight"
for product in Team Installer; do
  export MIRASTORE_APP="$PWD/$kit/$product/product/Build/Products/Debug-iphoneos/$product.app"
  "$kit/preflight" "${SWIFT_FRONTEND_DIR:-$(dirname "$(xcrun --find swift-frontend)")}" "$(xcrun --find ld)" > "$kit/$product-cross.log" 2>&1 || {
    grep -m30 -E 'error:|failed:|ld: ' "$kit/$product-cross.log" | cut -c1-220
    exit 1
  }
  ipa=$(tail -1 "$kit/$product-cross.log")
  python3 Scripts/check-mobile-sdk.py "$ipa"
  echo "$ipa"
done
