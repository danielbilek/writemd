#!/bin/bash
# Prints the section of CHANGELOG.md for one version, as the text of its GitHub release page.
#
#   scripts/release-notes.sh 2.1.0
#
# The section is everything under "## 2.1.0" up to the next "## ". Fails when there is none, or when it is empty: a
# release without notes is not made.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=${1:?usage: scripts/release-notes.sh VERSION}
NOTES=$(awk -v heading="## $VERSION" '
  $0 == heading { found = 1; next }
  found && /^## / { exit }
  found { print }
' CHANGELOG.md | sed -e '/./,$!d' | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}')
if [ -z "$(printf '%s' "$NOTES" | tr -d '[:space:]')" ]; then
  echo "CHANGELOG.md has no section \"## $VERSION\", or it is empty. Write what changed there first." >&2
  exit 1
fi
printf '%s\n' "$NOTES"
