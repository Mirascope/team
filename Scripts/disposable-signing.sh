#!/bin/bash
# Generate a synthetic, untrusted identity only. Never supply a developer key.
set -euo pipefail
umask 077
temp=${1:?Missing workspace}
next=${2:?Missing product}
COMPANION_TARGET=${3:?Missing companion ID}
[[ "$next" = Installer || "$next" = Team ]] || exit 2
[[ "$COMPANION_TARGET" = com.mirascope.team.duotest.* ]] || exit 2
openssl=${OPENSSL:-/opt/homebrew/opt/openssl/bin/openssl}
trap 'rm -f "$temp/test.pem"' EXIT
"$openssl" req -x509 -newkey rsa:2048 -nodes -keyout "$temp/test.pem" -out "$temp/test.crt" -subj '/CN=Local companion test/OU=TESTSIGN01' -days 1 -addext "basicConstraints=critical,CA:FALSE" -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
"$openssl" rsa -in "$temp/test.pem" -outform DER -traditional -out "$temp/test.der" 2>/dev/null
"$openssl" x509 -in "$temp/test.crt" -outform DER -out "$temp/Team.cer"
cp "$temp/Team.cer" "$temp/Issuer.cer"
python3 - "$temp" "$COMPANION_TARGET" <<'PY'
import datetime, pathlib, plistlib, sys
temp = pathlib.Path(sys.argv[1])
bundle = sys.argv[2]
profile=dict(TeamIdentifier=['TESTSIGN01'],ExpirationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)+datetime.timedelta(days=1),
    DeveloperCertificates=[(temp/'Team.cer').read_bytes()],Entitlements={'application-identifier':'TESTSIGN01.'+bundle,'com.apple.developer.team-identifier':'TESTSIGN01','get-task-allow':True})
(temp/'test.plist').write_bytes(plistlib.dumps(profile))
PY
"$openssl" cms -sign -binary -nodetach -in "$temp/test.plist" -signer "$temp/test.crt" -inkey "$temp/test.pem" -outform DER -out "$temp/$next.profile"
