#!/bin/sh
# Builds the native Write.md as an app to try, beside the installed one: native/build/Write.md Native.app.
# It has an identifier of its own, so it keeps its settings in a file of its own (copied from the installed app's the
# first time) and macOS does not take it for the installed app. Signed for this Mac only; not for giving to others.
set -eu
cd "$(dirname "$0")/.."

VERSION=$(sed -n 's/^  "version": "\(.*\)",$/\1/p' ../package.json)
swift build -c release --product WriteMD
BIN=$(swift build -c release --show-bin-path)

APP="build/Write.md Native.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/WriteMD" "$APP/Contents/MacOS/Write.md"
cp -R "$BIN/WriteMD_WriteMDKit.bundle" "$APP/Contents/Resources/"
cp ../build/icon.icns "$APP/Contents/Resources/icon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Write.md</string>
  <key>CFBundleDisplayName</key><string>Write.md Native</string>
  <key>CFBundleIdentifier</key><string>app.writemd.desktop.native-dev</string>
  <key>CFBundleExecutable</key><string>Write.md</string>
  <key>CFBundleIconFile</key><string>icon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Daniel Bilek</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Markdown</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>CFBundleTypeExtensions</key><array><string>md</string><string>markdown</string></array>
      <key>LSHandlerRank</key><string>Alternate</string>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Plain Text</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>CFBundleTypeExtensions</key><array><string>txt</string></array>
      <key>LSHandlerRank</key><string>Alternate</string>
    </dict>
  </array>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP/Contents/Resources/WriteMD_WriteMDKit.bundle" 2>/dev/null || true
codesign --force --sign - "$APP"
echo "Built: $(pwd)/$APP"
du -sh "$APP" | cut -f1
