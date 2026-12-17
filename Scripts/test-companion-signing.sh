#!/bin/bash
# Rehearse signing on a disposable identity, never the Mac's real signing key.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
export CARGO_TARGET_DIR="$PWD/.build/installer-target"
for host in Team Installer; do
  export COMPANION_HOST="$PWD/.build/companions/$host/product/Build/Products/Debug-iphoneos/$host.app"
  export COMPANION_FIXTURE=$(mktemp -d "$PWD/.build/companion-test.XXXXXX")
  temp="$COMPANION_FIXTURE"
  trap 'rm -f "$temp/test.pem" "$temp/test.der"' EXIT
  if [[ "$host" = Team ]]; then next=Installer; title=MiraStore; else next=Team; title=Mirascope; fi
  if [[ "${COMPANION_PHONE:-0}" = 1 ]]; then
    input=$(cat ".build/duo-$title-ipa")
  else
    input=$(tail -1 ".build/companions/$host-cross.log")
  fi
  cp -c "$input" "$temp/input.ipa"
  cp "$COMPANION_HOST"/{Info.plist,Kit.plist} "$temp/"
  export COMPANION_TARGET=$(python3 - "$temp" "$next" <<'PY'
import pathlib, plistlib, sys, zipfile
temp = pathlib.Path(sys.argv[1])
with zipfile.ZipFile(temp/'input.ipa') as src:
    bundle=plistlib.loads(src.read('Payload/'+sys.argv[2]+'.app/Info.plist'))['CFBundleIdentifier']
print(bundle)
PY
)
  bash Scripts/disposable-signing.sh "$temp" "$next" "$COMPANION_TARGET"
  cargo test --offline --locked --manifest-path Installer/Native/Cargo.toml --lib tests::private_update
  rm -f "$temp/test.pem" "$temp/test.der"
  codesign --verify --strict --deep --verbose=2 "$temp/$next.app"
  echo "Checked $host -> $next"
done
