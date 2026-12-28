#!/bin/sh
# Packs the app into mail-client.dmg. Ad-hoc signed, not notarized; built for this Mac's architecture.
set -eu
cd "$(dirname "$0")/.."
./scripts/bundle.sh
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp -R build/mail-client.app "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -volname mail-client -srcfolder "$stage" -ov -format UDZO build/mail-client.dmg
