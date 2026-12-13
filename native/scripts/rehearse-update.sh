#!/bin/sh
# Rehearses the update people will get: the Electron Write.md updating itself to the native one, with nothing published.
#
# Needs:  native/release/ (scripts/build-release.sh, with a version above the Electron app's)
#         ~/WriteMD-Rehearsal/Write.md.app (scripts/make-rehearsal-electron.sh)
#
# It serves the release's files on this Mac only, opens the Electron app, and waits for it to become the native one.
# The settings file both apps use is copied aside first, and the copy's place is printed.
set -eu
cd "$(dirname "$0")/.."
DEST="$HOME/WriteMD-Rehearsal"
APP="$DEST/Write.md.app"
PORT=8765

[ -f release/latest-mac.yml ] || { echo "no release built: run scripts/build-release.sh first" >&2; exit 1; }
[ -d "$APP" ] || { echo "no rehearsal app: run scripts/make-rehearsal-electron.sh first" >&2; exit 1; }
[ -d "$APP/Contents/Frameworks/Electron Framework.framework" ] || {
  echo "the app in $DEST is already the native one: run scripts/make-rehearsal-electron.sh to start again" >&2; exit 1; }
pgrep -f "Write.md.app/Contents/MacOS/Write.md" >/dev/null && { echo "quit every Write.md first" >&2; exit 1; }

NEW=$(sed -n 's/^version: //p' release/latest-mac.yml)
OLD=$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString)
SETTINGS="$HOME/Library/Application Support/write-md/config.json"
if [ -f "$SETTINGS" ]; then
  BACKUP="$DEST/config.backup.$(date +%Y%m%d-%H%M%S).json"
  cp "$SETTINGS" "$BACKUP"
  echo "Settings copied to $BACKUP"
fi

rm -rf "$DEST/feed"
mkdir -p "$DEST/feed"
cp release/latest-mac.yml release/*.zip "$DEST/feed/"
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$DEST/feed" > "$DEST/server.log" 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT INT TERM

# Whether the app is running within so many seconds. The Electron app's updater puts the new app in place first and
# opens it a few seconds later: on 2026-12-13 it was not yet open after three, and did open.
running_within() {
  k=0
  while [ $k -lt "$1" ]; do
    pgrep -f "$APP/Contents/MacOS/Write.md" >/dev/null && return 0
    sleep 1
    k=$((k + 1))
  done
  return 1
}

# The second half: the native app updating itself, as it will from every release after the first. A release one
# number on is built and served, and the native app, told to look here instead of on GitHub, is opened again.
second_update() {
  NEXT=$(echo "$NEW" | awk -F. '{ printf "%s.%s.%s", $1, $2, $3 + 1 }')
  echo
  echo "Second half: the native app updating itself, $NEW to $NEXT. Building $NEXT (about two minutes)..."
  pkill -f "$APP/Contents/MacOS/Write.md" 2>/dev/null || true
  WRITEMD_VERSION="$NEXT" scripts/build-release.sh > "$DEST/build-next.log" 2>&1 || { echo "NOT PASSED: $NEXT could not be built; see $DEST/build-next.log"; return 1; }
  rm -rf "$DEST/feed"/*
  cp release/latest-mac.yml release/*.zip "$DEST/feed/"
  : > "$DEST/server.log"
  defaults write app.writemd.desktop UpdateFeedURL "http://localhost:$PORT/latest-mac.yml"
  echo "Opening Write.md $NEW (native). Within about 20 seconds it should say:"
  echo "    \"Write.md $NEXT is available.\"   press Download"
  echo "    \"Write.md $NEXT is ready to install.\"   press Restart Now"
  echo
  open "$APP"
  j=0
  while [ $j -lt 300 ]; do
    sleep 1
    j=$((j + 1))
    if [ "$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)" = "$NEXT" ]; then
      defaults delete app.writemd.desktop UpdateFeedURL 2>/dev/null || true
      echo "PASSED: the app in $DEST is now Write.md $NEXT."
      codesign --verify --strict --deep "$APP" && echo "Its signature is whole."
      running_within 30 && echo "It is running: the restart worked." || echo "It is NOT running after 30 seconds: the restart did not open it."
      echo "Both updates worked. The app in $DEST and the release in native/release are rehearsal builds: delete them when done."
      return 0
    fi
  done
  defaults delete app.writemd.desktop UpdateFeedURL 2>/dev/null || true
  echo "NOT PASSED within five minutes: the native app is still version $(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString)."
  return 1
}

echo
echo "Opening Write.md $OLD (Electron). Within about 20 seconds it should say:"
echo "    \"Write.md $NEW is available.\"   press Download"
echo "    \"Write.md $NEW is ready to install.\"   press Restart Now"
echo "If nothing appears, choose Write.md > Check for Updates..."
echo
open "$APP"

# up to five minutes, for the app in that place to become the native one
i=0
while [ $i -lt 300 ]; do
  sleep 1
  i=$((i + 1))
  if [ ! -d "$APP/Contents/Frameworks/Electron Framework.framework" ] &&
     [ "$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null)" = "$NEW" ]; then
    echo "PASSED: the app in $DEST is now Write.md $NEW, native ($(du -sh "$APP" | cut -f1))."
    codesign --verify --strict --deep "$APP" && echo "Its signature is whole."
    running_within 30 && echo "It is running: the restart worked." || echo "It is NOT running after 30 seconds: the restart did not open it."
    echo "What the updater asked the server for:"
    sed -n 's/.*"\(GET [^"]*\)" \([0-9]*\).*/    \1  ->  \2/p' "$DEST/server.log"
    second_update
    exit $?
  fi
done
echo "NOT PASSED within five minutes: the app in $DEST is still version $(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString)."
echo "What the updater asked the server for:"
sed -n 's/.*"\(GET [^"]*\)" \([0-9]*\).*/    \1  ->  \2/p' "$DEST/server.log"
exit 1
