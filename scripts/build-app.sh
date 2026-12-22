#!/bin/sh
# Builds the native Write.md as an app to try, beside the installed one: build/Write.md Native.app.
# It has an identifier of its own, so it keeps its settings in a file of its own (copied from the installed app's the
# first time) and macOS does not take it for the installed app. Signed for this Mac only; not for giving to others.
set -eu
cd "$(dirname "$0")/.."

VERSION=$(tr -d '[:space:]' < VERSION)
# in a Prokop worktree, a dev app of its own: see scripts/dev-name.sh
NAME=$(./scripts/dev-name.sh)
APP="build/Write.md Native${NAME:+ $NAME}.app"
ID="app.writemd.desktop.native-dev${NAME:+.$NAME}"
DISPLAY="Write.md Native${NAME:+ ($NAME)}"
swift build -c release --product WriteMD
BIN=$(swift build -c release --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/WriteMD" "$APP/Contents/MacOS/Write.md"
# what the app carries, straight from the source and straight into its Resources: not by way of the bundle the build
# makes of them, whose layout depends on the version of the build tools
cp Sources/WriteMDKit/Resources/highlight.min.js Sources/WriteMDKit/Resources/emoji.txt Sources/WriteMDKit/Resources/mermaid.min.js Sources/WriteMDKit/Resources/*LICENSE.txt Sources/WriteMDKit/Resources/*NOTICES.txt "$APP/Contents/Resources/"
cp -R Sources/WriteMDKit/Resources/katex "$APP/Contents/Resources/"
cp assets/brand/write-md-icon.icns "$APP/Contents/Resources/icon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Write.md</string>
  <key>CFBundleDisplayName</key><string>${DISPLAY}</string>
  <key>CFBundleIdentifier</key><string>${ID}</string>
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
  <!-- what macOS says when it asks before a picture beside a document is read from a folder it protects -->
  <key>NSDocumentsFolderUsageDescription</key><string>Write.md shows the pictures your documents link to. It reads them from your Documents folder only to show them in the preview.</string>
  <key>NSDesktopFolderUsageDescription</key><string>Write.md shows the pictures your documents link to. It reads them from your Desktop only to show them in the preview.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>Write.md shows the pictures your documents link to. It reads them from your Downloads folder only to show them in the preview.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>Write.md shows the pictures your documents link to. It reads them from this disk only to show them in the preview.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>Write.md shows the pictures your documents link to. It reads them from this network volume only to show them in the preview.</string>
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

codesign --force --sign - "$APP"
"$APP/Contents/MacOS/Write.md" --self-test
echo "Built: $(pwd)/$APP"
du -sh "$APP" | cut -f1
