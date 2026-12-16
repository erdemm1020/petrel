#!/bin/sh
# Construit target/Petrel.app (release universelle : Apple silicon et Intel, signature ad hoc).
set -eu

cd "$(dirname "$0")/.."
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)

for target in aarch64-apple-darwin x86_64-apple-darwin; do
  cargo build --release --target "$target"
done

app=target/Petrel.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp assets/Petrel.icns "$app/Contents/Resources/Petrel.icns"   # redessinée par scripts/icon.swift
lipo -create -output "$app/Contents/MacOS/petrel" \
  target/aarch64-apple-darwin/release/petrel \
  target/x86_64-apple-darwin/release/petrel

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Petrel</string>
  <key>CFBundleDisplayName</key><string>Petrel</string>
  <key>CFBundleIdentifier</key><string>io.github.erdemm1020.petrel</string>
  <key>CFBundleExecutable</key><string>petrel</string>
  <key>CFBundleIconFile</key><string>Petrel</string>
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
