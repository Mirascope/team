#!/bin/bash
# Exercises the signer with a disposable, untrusted certificate and a copy of a local build.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
export CARGO_TARGET_DIR="$PWD/.build/installer-target"
export TEAM_SIGN_FIXTURE=$(mktemp -d "$PWD/.build/fixture.XXXXXX")
temp="$TEAM_SIGN_FIXTURE"
openssl=${OPENSSL:-/opt/homebrew/opt/openssl/bin/openssl}
swiftc Installer/App/Envelope.swift Installer/Embedded/DevelopmentRequest.swift Scripts/test-envelope.swift -o "$temp/test-envelope"
"$temp/test-envelope" "$temp/request.csr"
"$openssl" req -in "$temp/request.csr" -noout -verify
trap 'rm -f "$temp/test.pem" "$temp/test.der"' EXIT
"$openssl" req -x509 -newkey rsa:2048 -nodes -keyout "$temp/test.pem" -out "$temp/test.crt" -subj '/CN=Team local test/OU=TESTSIGN01' -days 1 -addext "basicConstraints=critical,CA:FALSE" -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
"$openssl" rsa -in "$temp/test.pem" -outform DER -traditional -out "$temp/test.der" 2>/dev/null
"$openssl" x509 -in "$temp/test.crt" -outform DER -out "$temp/Team.cer"
cp "$temp/Team.cer" "$temp/Issuer.cer"
python3 - "$temp" "$1" <<'PY'
import datetime, pathlib, plistlib, sys, zipfile
temp = pathlib.Path(sys.argv[1])
bundle = 'com.example.team.experiment'
with zipfile.ZipFile(sys.argv[2]) as src, zipfile.ZipFile(temp/'input.ipa','w') as dest:
    info = plistlib.loads(src.read('Payload/Team.app/Info.plist'))
    info.update(CFBundleIdentifier=bundle, CFBundleVersion='3')
    dest.writestr('Payload/Team.app/Info.plist',plistlib.dumps(info))
    dest.writestr('Payload/Team.app/Team',src.read('Payload/Team.app/Team'))
    if len(src.namelist()) > 2:
        for name in ['Assets.car','AppIcon60x60@2x.png','AppIcon76x76@2x~ipad.png']:
            entry = 'Payload/Team.app/' + name
            dest.writestr(entry,src.read(entry))
profile = dict(TeamIdentifier=['TESTSIGN01'],ExpirationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)+datetime.timedelta(days=1),
    DeveloperCertificates=[(temp/'Team.cer').read_bytes()],Entitlements={'application-identifier':'TESTSIGN01.'+bundle,'com.apple.developer.team-identifier':'TESTSIGN01','get-task-allow':True})
(temp/'test.plist').write_bytes(plistlib.dumps(profile))
profile['Entitlements']['application-identifier']='TESTSIGN01.*'
(temp/'wildcard.plist').write_bytes(plistlib.dumps(profile))
PY
"$openssl" cms -sign -binary -nodetach -in "$temp/test.plist" -signer "$temp/test.crt" -inkey "$temp/test.pem" -outform DER -out "$temp/Team.profile"
cargo test --locked --manifest-path Installer/Native/Cargo.toml --lib
codesign --verify --strict --verbose=2 "$temp/Team.app"
mv "$temp/Team.app" "$temp/explicit.app"
"$openssl" cms -sign -binary -nodetach -in "$temp/wildcard.plist" -signer "$temp/test.crt" -inkey "$temp/test.pem" -outform DER -out "$temp/Team.profile"
cargo test --locked --manifest-path Installer/Native/Cargo.toml --lib tests::sample_update
codesign --verify --strict --verbose=2 "$temp/Team.app"
for app in "$temp/explicit.app" "$temp/Team.app"; do
    codesign -d --entitlements - --xml "$app" | python3 -c 'import plistlib,sys; props=plistlib.loads(sys.stdin.buffer.read()); assert props["application-identifier"] == "TESTSIGN01.com.example.team.experiment"'
done
