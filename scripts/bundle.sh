#!/bin/sh
# Builds mail-client.app (ad-hoc signed, for this Mac).
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product MailApp
app=build/mail-client.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/MailApp" "$app/Contents/MacOS/mail-client"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.slowik.mail-client</string>
<key>CFBundleName</key><string>mail-client</string>
<key>CFBundleExecutable</key><string>mail-client</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>Email address</string>
<key>CFBundleURLSchemes</key><array><string>mailto</string></array>
</dict></array>
</dict></plist>
PLIST
codesign --force -s - "$app"
echo "$app"
