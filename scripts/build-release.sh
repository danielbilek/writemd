#!/bin/sh
# Builds the native Write.md for release into release/: the app, signed as the Electron app was, and the files a
# release on GitHub holds: the zip updates are made from, the disk image for a first install, and latest-mac.yml, which
# both the Electron app's updater and the native one read.
#
#   scripts/build-release.sh              the version in VERSION
#   WRITEMD_VERSION=2.0.0 scripts/build-release.sh
#   NOTARIZE=1 ...                        also has Apple notarize the app and the disk image; needs APPLE_ID,
#                                         APPLE_APP_SPECIFIC_PASSWORD and APPLE_TEAM_ID, in the environment or in
#                                         the repository's .env
#   SIGN_IDENTITY=<name or fingerprint>   another certificate than the team's Developer ID in the keychain
set -eu
cd "$(dirname "$0")/.."

# The Apple account for notarizing, from the repository's .env when it is there (it is never committed) and the
# environment has not already given it. Only the three names below are taken from it.
if [ -f .env ]; then
  for name in APPLE_ID APPLE_APP_SPECIFIC_PASSWORD APPLE_TEAM_ID; do
    eval "set=\${$name:-}"
    if [ -z "$set" ]; then
      value=$(sed -n "s/^$name=//p" .env | tail -1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/")
      [ -n "$value" ] && export "$name=$value"
    fi
  done
fi

VERSION=${WRITEMD_VERSION:-$(tr -d '[:space:]' < VERSION)}
echo "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$' || { echo "not a version: '$VERSION' (from WRITEMD_VERSION or VERSION)" >&2; exit 1; }
TEAM=DWBCQA26TH
# the Developer ID certificate of the team, by its fingerprint: its name has a letter that is written in two ways
IDENTITY=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep "($TEAM)" | awk 'NR==1 {print $2}')}
[ -n "$IDENTITY" ] || { echo "no Developer ID Application certificate of team $TEAM in the keychain" >&2; exit 1; }
BUNDLE_ID=app.writemd.desktop
OUT=release
APP="$OUT/Write.md.app"
ZIP="Write.md-$VERSION-arm64-mac.zip"
DMG="Write.md-$VERSION-arm64.dmg"

swift build -c release --arch arm64 --product WriteMD
BIN=$(swift build -c release --arch arm64 --show-bin-path)

rm -rf "$OUT"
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
  <key>CFBundleDisplayName</key><string>Write.md</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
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
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Plain Text</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>CFBundleTypeExtensions</key><array><string>txt</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# signed as the Electron app was: the same identifier, the same certificate, the hardened runtime. An update is let in
# only if it meets the installed app's requirement, which names exactly these.
codesign --force --options runtime --timestamp --entitlements scripts/entitlements.plist --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep --verbose=2 "$APP"
# The app as it is now, run from a place the build never knew, must find what it carries. Built where it is tried, an
# app can find its files in the build's own folder and hide that it would not find them anywhere else.
selftest() {
  AWAY=$(mktemp -d)
  ditto "$1" "$AWAY/Write.md.app"
  ( cd / && "$AWAY/Write.md.app/Contents/MacOS/Write.md" --self-test ) || { rm -rf "$AWAY"; echo "the built app failed its self-test" >&2; exit 1; }
  rm -rf "$AWAY"
}
selftest "$APP"

REQUIREMENT=$(codesign -d -r- "$APP" 2>&1)
echo "$REQUIREMENT" | grep -q "identifier \"$BUNDLE_ID\"" || { echo "the app's requirement does not name $BUNDLE_ID" >&2; exit 1; }
echo "$REQUIREMENT" | grep -q "subject.OU\] = $TEAM" || { echo "the app's requirement does not name team $TEAM" >&2; exit 1; }
lipo -archs "$APP/Contents/MacOS/Write.md" | grep -qx arm64 || { echo "the app is not built for arm64 alone" >&2; exit 1; }

notarize() {
  xcrun notarytool submit "$1" --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID" --wait
}

if [ "${NOTARIZE:-0}" = 1 ]; then
  for name in APPLE_ID APPLE_APP_SPECIFIC_PASSWORD APPLE_TEAM_ID; do
    eval "set=\${$name:-}"
    [ -n "$set" ] || { echo "NOTARIZE=1 needs $name, in the environment or in .env" >&2; exit 1; }
  done
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/notarize.zip"
  notarize "$OUT/notarize.zip"
  rm "$OUT/notarize.zip"
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
fi

# the zip an update is made from: the app as it is now, with its notarization ticket when it has one
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$ZIP"

# and the app as it comes out of the zip, which is what an update installs
UNZIPPED=$(mktemp -d)
ditto -x -k "$OUT/$ZIP" "$UNZIPPED"
selftest "$UNZIPPED/Write.md.app"
rm -rf "$UNZIPPED"

# the disk image: the app, and the Applications folder to drag it to
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Write.md" -srcfolder "$STAGE" -ov -format UDZO "$OUT/$DMG"
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$OUT/$DMG"
if [ "${NOTARIZE:-0}" = 1 ]; then
  notarize "$OUT/$DMG"
  xcrun stapler staple "$OUT/$DMG"
fi

sum() { openssl dgst -sha512 -binary "$1" | openssl base64 -A; }
size() { stat -f %z "$1"; }
cat > "$OUT/latest-mac.yml" <<YML
version: $VERSION
files:
  - url: $ZIP
    sha512: $(sum "$OUT/$ZIP")
    size: $(size "$OUT/$ZIP")
  - url: $DMG
    sha512: $(sum "$OUT/$DMG")
    size: $(size "$OUT/$DMG")
path: $ZIP
sha512: $(sum "$OUT/$ZIP")
releaseDate: '$(date -u +%Y-%m-%dT%H:%M:%S.000Z)'
YML

echo "Built Write.md $VERSION in $(pwd)/$OUT:"
ls -lh "$OUT" | awk 'NR>1 {print "  " $5 "\t" $9 " " $10 " " $11}'
[ "${NOTARIZE:-0}" = 1 ] || echo "Not notarized: for this Mac and for rehearsing an update, not for giving to others."
