#!/bin/bash
# Build the private toolchain in a fresh tree. Never edit the installed SDKs.
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD/.build/builder"
mkdir -p "$base"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-27.3.app/Contents/Developer}"
version=$(xcrun --sdk iphoneos --show-sdk-version)
[[ "$version" = 27.3 ]] || { echo "Select Xcode 27.3 with DEVELOPER_DIR" >&2; exit 1; }
compat="${MIRA_COMPAT_DEVELOPER:-/Applications/Xcode.app/Contents/Developer}"
oldSDK="$compat/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS26.5.sdk"
stage=$(mktemp -d "$base/sdk.XXXXXX")
trap 'rm -rf "$stage"' EXIT
root="$stage/XToolMobileRuntime"
sdk="$root/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS$version.sdk"
lib="$root/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib"
swift="$lib/swift"
prebuilt="$swift/iphoneos/xtool-prebuilt-modules/$version"
mkdir -p "$sdk" "$swift/shims" "$swift/clang/include" "$lib/clang/21/lib/darwin" "$prebuilt/Swift.swiftmodule"
ditto "$(xcrun --sdk iphoneos --show-sdk-path)/" "$sdk"
# The pinned mobile frontend is Swift 6.3.2. It cannot parse the 6.4
# standard library's noncopyable associated types. Use only the matching
# Swift core interface. SwiftUI, UIKit, headers and link stubs stay current.
arch=arm64e-apple-ios
core="usr/lib/swift/Swift.swiftmodule/$arch.swiftinterface"
cp -f "$oldSDK/$core" "$sdk/$core"
grep -q "Swift version 6.3." "$sdk/$core"
python3 Scripts/mobile-interfaces.py "$sdk"
cp "$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/lib/clang/21/lib/darwin/libclang_rt.ios.a" "$lib/clang/21/lib/darwin/"
module="$prebuilt/Swift.swiftmodule/$arch.swiftmodule"
common=(-sdk "$sdk" -resource-dir "$swift" -I "$swift/iphoneos" -I "$swift/shims"
    -module-cache-path "$stage/cache" -prebuilt-module-cache-path "$prebuilt"
    -disable-modules-validate-system-headers -Xcc -isysroot -Xcc "$sdk" -Xcc -isystem -Xcc "$swift/clang/include")
if [[ -n "${SWIFT_TOOLCHAIN:-}" ]]; then
    compiler="$SWIFT_TOOLCHAIN/usr/bin/swiftc"
    "$compiler" --version | grep 'Swift version 6.3.2'
    ditto "$SWIFT_TOOLCHAIN/usr/lib/swift/shims" "$swift/shims"
    ditto "$SWIFT_TOOLCHAIN/usr/lib/clang/21/include" "$swift/clang/include"
    "$compiler" -frontend -build-module-from-parseable-interface "${common[@]}" \
        -serialize-parseable-module-interface-dependency-hashes -parse-stdlib -module-name Swift \
        "$sdk/$core" -o "$module"
else
    # Existing installations can reuse the verified Swift.org bootstrap.
    seed="$base/XToolMobileRuntime/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
    [[ -d "$seed" ]] || { echo "Set SWIFT_TOOLCHAIN to the Swift.org 6.3.2 Payload" >&2; exit 1; }
    ditto "$seed/shims" "$swift/shims"
    ditto "$seed/clang/include" "$swift/clang/include"
    cp "$seed/iphoneos/xtool-prebuilt-modules/26.5/Swift.swiftmodule/$arch.swiftmodule" "$module"
    echo "bb39d1948654d6b236a97f37cbff9517ab536b6721e10e9f3c96556ebee236c4  $module" | shasum -a 256 -c -
    compiler="$compat/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
fi
cp "$sdk/System/Library/CoreServices/SystemVersion.plist" "$prebuilt/"
echo 'swift-sdk-v7-validated-swift-shims' > "$root/XToolRuntimeRevision.txt"
echo "iPhoneOS$version.sdk" > "$root/XToolPreferredSDK.txt"
"$compiler" -frontend -c Scripts/SDKProbe.swift -target arm64-apple-ios17.0 \
    -enable-objc-interop -enable-cross-import-overlays -module-load-mode prefer-serialized \
    -target-sdk-version "$version" -target-sdk-name "iphoneos$version" "${common[@]}" \
    -parse-as-library -module-name SDKProbe -o "$stage/Probe.o"
xcrun nm -u "$stage/Probe.o" | xcrun swift-demangle > "$stage/imports"
grep -F 'ToolbarItemAxisBehavior.verticalPreferred' "$stage/imports"
python3 - "$stage" <<'PY'
import os,sys,tarfile
os.chdir(sys.argv[1])
with tarfile.open('Runtime.tar','w',format=tarfile.PAX_FORMAT) as out:
    def add(entry):
        out.inodes.clear()
        return entry
    out.add('XToolMobileRuntime',filter=add)
PY
mv "$stage/Runtime.tar" "$base/Runtime.tar"
ls -lh "$base/Runtime.tar"
