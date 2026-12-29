#!/bin/sh
# Run once, on your own Mac. Makes a self-signed code signing certificate and stores it as two
# secrets of this repository, so that every build has the same identity and the Keychain stops
# asking after each update. The key stays on your Mac and in GitHub; it is never committed.
set -eu
repo=${1:-krystianslowik/mail-client}
dir="$HOME/.config/mail-client/signing"
[ -e "$dir/identity.p12" ] && { echo "There is one already in $dir; delete it to make another." >&2; exit 1; }
command -v gh >/dev/null || { echo "Install the GitHub CLI first: brew install gh, then gh auth login" >&2; exit 1; }
gh auth status >/dev/null
umask 077
mkdir -p "$dir"
# The system's openssl: the files of a newer one do not import on macOS.
ssl=/usr/bin/openssl
cat > "$dir/cert.cnf" <<CNF
[req]
distinguished_name=name
x509_extensions=ext
prompt=no
[name]
CN=mail-client signing
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
"$ssl" rand -hex 24 > "$dir/password"
"$ssl" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$dir/cert.cnf" \
  -keyout "$dir/key.pem" -out "$dir/cert.pem" 2>/dev/null
P12_PASSWORD=$(cat "$dir/password") "$ssl" pkcs12 -export -name "mail-client signing" \
  -inkey "$dir/key.pem" -in "$dir/cert.pem" -out "$dir/identity.p12" -passout env:P12_PASSWORD
rm "$dir/key.pem" "$dir/cert.cnf"
base64 < "$dir/identity.p12" | gh secret set SIGNING_P12 --repo "$repo"
gh secret set SIGNING_PASSWORD --repo "$repo" < "$dir/password"
echo "Done. Back up $dir. The next build is signed with it; the Keychain will ask once more."
