#!/bin/sh
# Runs the IMAP tests against Dovecot and an SMTP sink (Mailpit) in Docker.
#   scripts/imap-test.sh                 with the local Swift toolchain (Linux, or a Mac)
#   scripts/imap-test.sh --docker        with the swift:6.1 image
# The two servers listen on 127.0.0.1 only and are removed afterwards.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work="$root/.build/imap-test"
mkdir -p "$work"

# An authority of our own, and a certificate for "localhost" only: 127.0.0.1 must be refused.
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=mail test CA" \
    -keyout "$work/ca.key" -out "$work/ca.pem" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=localhost" -keyout "$work/key.pem" -out "$work/server.csr" 2>/dev/null
printf 'subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n' > "$work/ext"
openssl x509 -req -in "$work/server.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" -CAcreateserial \
    -days 2 -extfile "$work/ext" -out "$work/cert.pem" 2>/dev/null
chmod 644 "$work/key.pem" "$work/cert.pem"
echo "test@example.com:pass" > "$work/smtp-users"

cat > "$work/dovecot.conf" <<'CONF'
mail_home=/srv/mail/%Lu
mail_location=sdbox:~/Mail
mail_uid=1000
mail_gid=1000
first_valid_uid = 1000
last_valid_uid = 1000
protocols = imap
passdb {
  driver = static
  args = password=pass
}
ssl = required
disable_plaintext_auth = yes
ssl_cert = </etc/mailtest/cert.pem
ssl_key = </etc/mailtest/key.pem
listen = *
log_path = /dev/stdout
namespace inbox {
  inbox = yes
  separator = /
  mailbox Sent {
    auto = subscribe
    special_use = \Sent
  }
  mailbox Drafts {
    auto = subscribe
    special_use = \Drafts
  }
  mailbox Trash {
    auto = subscribe
    special_use = \Trash
  }
  mailbox Junk {
    auto = subscribe
    special_use = \Junk
  }
  mailbox Archive {
    auto = subscribe
    special_use = \Archive
  }
}
CONF

stop() { docker rm -f mc-imap-test mc-smtp-test >/dev/null 2>&1 || true; }
stop
trap stop EXIT
docker run -d --name mc-imap-test -p 127.0.0.1:10143:143 -p 127.0.0.1:10993:993 \
    -v "$work/dovecot.conf:/etc/dovecot/dovecot.conf:ro" -v "$work:/etc/mailtest:ro" dovecot/dovecot:2.3.21 >/dev/null
docker run -d --name mc-smtp-test -p 127.0.0.1:11025:1025 -p 127.0.0.1:18025:8025 -v "$work:/etc/mailtest:ro" \
    axllent/mailpit:v1.21 --smtp-tls-cert /etc/mailtest/cert.pem --smtp-tls-key /etc/mailtest/key.pem \
    --smtp-require-starttls --smtp-auth-file /etc/mailtest/smtp-users >/dev/null
sleep 3

if [ "${1:-}" = "--docker" ]; then
    # The proxy variables only matter where the network needs them.
    docker run --rm --network host -e HTTPS_PROXY -e HTTP_PROXY -e NO_PROXY -e https_proxy -e http_proxy \
        ${CA_BUNDLE:+-v "$CA_BUNDLE:/etc/ssl/certs/ca-certificates.crt:ro" -e GIT_SSL_CAINFO=/etc/ssl/certs/ca-certificates.crt} \
        -v "$root:/w" -v swift-cache:/root/.cache -w /w -e IMAP_TEST_CA=/w/.build/imap-test/ca.pem swift:6.1 \
        sh -c 'apt-get update -qq && apt-get install -y -qq libsqlite3-dev >/dev/null && swift test --filter Dovecot'
else
    IMAP_TEST_CA="$work/ca.pem" swift test --package-path "$root" --filter Dovecot
fi
