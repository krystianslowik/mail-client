#!/bin/sh
# In CI: puts the signing certificate from the secrets into a throwaway keychain and names it for
# bundle.sh. Without the secrets the build stays ad-hoc signed.
set -eu
[ -n "${SIGNING_P12:-}" ] || { echo "No signing secret: the build is ad-hoc signed."; exit 0; }
chain="$RUNNER_TEMP/signing.keychain-db"
pass=$(uuidgen)
umask 077
printf '%s' "$SIGNING_P12" | base64 --decode > "$RUNNER_TEMP/identity.p12"
security create-keychain -p "$pass" "$chain"
security set-keychain-settings -lut 3600 "$chain"
security unlock-keychain -p "$pass" "$chain"
security import "$RUNNER_TEMP/identity.p12" -k "$chain" -P "$SIGNING_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$chain" >/dev/null
security list-keychains -d user -s "$chain" $(security list-keychains -d user | tr -d '"')
# codesign only takes a self-signed certificate that the machine trusts for signing code.
security find-certificate -c "mail-client signing" -p "$chain" > "$RUNNER_TEMP/cert.pem"
sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$RUNNER_TEMP/cert.pem"
rm "$RUNNER_TEMP/identity.p12" "$RUNNER_TEMP/cert.pem"
echo "SIGN_IDENTITY=mail-client signing" >> "$GITHUB_ENV"
