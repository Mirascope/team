#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD/.build/builder"
xcrun swiftc -parse-as-library -module-cache-path "$base/mac-cache" \
  "$base"/Builder/Mobile*.swift "$base"/Builder/{PreparedToolchain,RuntimeArchive}.swift \
  Builder/Revision.swift Builder/Preflight.swift -o "$base/preflight"
"$base/preflight" "${SWIFT_TOOLCHAIN:?Expected the extracted Swift toolchain}/usr/bin" "$(xcrun --find ld)"
