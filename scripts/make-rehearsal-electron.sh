#!/bin/sh
# Makes the app an update is rehearsed from: the last Electron Write.md (the source at tag v1.0.1, which is no longer on
# the main branch), signed as the released one is, but looking for its updates on this Mac (http://localhost:8765/)
# instead of on GitHub. Put in ~/WriteMD-Rehearsal.
# It is not notarized and not for giving to anyone. Needs bun, and the Developer ID certificate in the keychain.
set -eu
cd "$(dirname "$0")/.."
TEAM=DWBCQA26TH
WORK=$(mktemp -d)
DEST="$HOME/WriteMD-Rehearsal"

git archive v1.0.1 | tar -x -C "$WORK"
cd "$WORK"
# the release's updater asks GitHub; this one asks the folder rehearse-update.sh serves
python3 - <<'PY'
p = 'electron-builder.yml'
s = open(p).read()
a = "publish:\n  provider: github\n  owner: danielbilek\n  repo: writemd\n"
assert a in s
open(p, 'w').write(s.replace(a, "publish:\n  provider: generic\n  url: http://localhost:8765/\n"))
PY
bun install --frozen-lockfile
bunx electron-vite build
# electron-builder cannot name this certificate to codesign (its name has a letter written in two ways), so it only
# packages here, and the signing is done below by the certificate's fingerprint
CSC_IDENTITY_AUTO_DISCOVERY=false bunx electron-builder --mac --arm64 --dir --publish never
APP="release/mac-arm64/Write.md.app"
printf 'provider: generic\nurl: http://localhost:8765/\nupdaterCacheDirName: write-md-updater-rehearsal\n' > "$APP/Contents/Resources/app-update.yml"
IDENTITY=$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep "($TEAM)" | awk 'NR==1 {print $2}')
codesign --force --deep --options runtime --timestamp --entitlements build/entitlements.mac.plist --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep "$APP"

mkdir -p "$DEST"
rm -rf "$DEST/Write.md.app"
ditto "$APP" "$DEST/Write.md.app"
rm -rf "$WORK"
echo "Made $DEST/Write.md.app, version $(defaults read "$DEST/Write.md.app/Contents/Info.plist" CFBundleShortVersionString)."
