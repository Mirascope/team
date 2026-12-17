#!/bin/bash
# A Mac-only diagnostic. Use only with a trusted Team archive you just built.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/test-identity.sh
ipa="${1:?Supply the locally built unsigned Team IPA}"
base="$PWD/.build/$build_folder-Team/Build/Products/Debug-iphoneos/Team.app"
codesign --verify --deep --strict "$base"
work=$(mktemp -d "$PWD/.build/signing.XXXXXX")
codesign -d --entitlements - --xml "$base" > "$work/permissions.plist"
codesign -d --extract-certificates="$work/cert" "$base"
identity=$(shasum -a 1 "$work/cert0" | cut -d ' ' -f1)
app="$work/Payload/Team.app"
python3 - "$ipa" "$app" "$work/permissions.plist" "$signing_team" "$app_prefix.experiment" <<'PY'
from pathlib import Path
import sys, zipfile, plistlib
ipa,app,permissions = map(Path,sys.argv[1:4])
team,expected = sys.argv[4:]
ent = plistlib.loads(permissions.read_bytes())
if ent != {'application-identifier':team+'.'+expected,
           'com.apple.developer.team-identifier':team,'get-task-allow':True}:
    sys.exit('Unexpected source entitlements.')
with zipfile.ZipFile(ipa) as archive:
    brand = ['Assets.car','AppIcon60x60@2x.png','AppIcon76x76@2x~ipad.png'] if len(archive.namelist()) > 2 else []
    if sorted(archive.namelist()) != sorted('Payload/Team.app/'+name for name in ['Info.plist','Team']+brand):
        sys.exit('Unexpected archive contents.')
    if any(i.file_size > 16*1024*1024 for i in archive.infolist()):
        sys.exit('Unexpected file size.')
    info = archive.read('Payload/Team.app/Info.plist')
    p = plistlib.loads(info)
    if (p.get('CFBundleIdentifier'),p.get('CFBundleVersion'),p.get('CFBundleExecutable')) != (expected,'2','Team'):
        sys.exit('Expected the Team B experiment.')
    app.mkdir(parents=True)
    (app/'Info.plist').write_bytes(info)
    (app/'Team').write_bytes(archive.read('Payload/Team.app/Team'))
    for name in brand:
        (app/name).write_bytes(archive.read('Payload/Team.app/'+name))
    (app/'Team').chmod(0o755)
PY
lipo "$app/Team" -verify_arch arm64
cp "$base/embedded.mobileprovision" "$app/"
codesign --force --sign "$identity" --entitlements "$work/permissions.plist" --generate-entitlement-der --timestamp=none "$app"
codesign --verify --deep --strict "$app"
codesign -d --entitlements - --xml "$app" > "$work/signed.plist"
cmp "$work/permissions.plist" "$work/signed.plist"
echo "Mac signature verified for Team B with A’s entitlements. Device eligibility is separate."
echo "$app"
