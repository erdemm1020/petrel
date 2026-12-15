#!/bin/sh
# Construit target/Petrel.app (release, signature ad hoc).
set -eu

cd "$(dirname "$0")/.."
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)

cargo build --release

app=target/Petrel.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp target/release/petrel "$app/Contents/MacOS/petrel"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Petrel</string>
  <key>CFBundleDisplayName</key><string>Petrel</string>
  <key>CFBundleIdentifier</key><string>io.github.erdemm1020.petrel</string>
  <key>CFBundleExecutable</key><string>petrel</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSCameraUsageDescription</key><string>Les sites que tu ouvres peuvent demander la caméra.</string>
  <key>NSMicrophoneUsageDescription</key><string>Les sites que tu ouvres peuvent demander le micro.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Les sites que tu ouvres peuvent demander ta position.</string>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>Adresse web</string>
    <key>CFBundleURLSchemes</key><array><string>http</string><string>https</string></array>
  </dict></array>
  <key>CFBundleDocumentTypes</key>
  <array><dict>
    <key>CFBundleTypeName</key><string>Page web</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSItemContentTypes</key><array><string>public.html</string><string>public.xhtml</string></array>
  </dict></array>
</dict>
</plist>
EOF

codesign --force --sign - "$app"
echo "OK : $app ($(du -sk "$app" | cut -f1) Ko)"
