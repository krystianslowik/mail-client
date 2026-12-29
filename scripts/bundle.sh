#!/bin/sh
# Builds mail-client.app for this Mac, ad-hoc signed unless SIGN_IDENTITY names a certificate.
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product MailApp
app=build/mail-client.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/MailApp" "$app/Contents/MacOS/mail-client"
# The icon set macOS wants, from the one drawing in design/icon.
mkdir -p "$app/Contents/Resources" build/AppIcon.iconset
for size in 16 32 128 256 512; do
  sips -z $size $size design/icon/AppIcon.png --out build/AppIcon.iconset/icon_${size}x${size}.png >/dev/null
  double=$((size * 2))
  sips -z $double $double design/icon/AppIcon.png --out build/AppIcon.iconset/icon_${size}x${size}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.slowik.mail-client</string>
<key>CFBundleName</key><string>mail-client</string>
<key>CFBundleExecutable</key><string>mail-client</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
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
codesign --force -s "${SIGN_IDENTITY:--}" "$app"
# A certificate in the requirement, not a hash of this build, is what keeps the Keychain quiet.
codesign -d -r- "$app" 2>&1 | grep designated || true
echo "$app"
