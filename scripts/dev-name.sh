#!/bin/sh
# The name of this checkout's dev app, empty for the main checkout. A Prokop worktree gets one (.prokop/worktree.json
# writes WRITEMD_DEV_NAME into .env.worktree), so that its dev app has an identifier, settings and agent socket of its
# own and runs beside the others. Only letters, digits and "-", at most 24, so the agent socket's path still fits.
cd "$(dirname "$0")/.."
NAME=${WRITEMD_DEV_NAME:-}
if [ -z "$NAME" ] && [ -f .env.worktree ]; then
  NAME=$(sed -n 's/^WRITEMD_DEV_NAME=//p' .env.worktree | tail -n 1)
fi
printf '%s' "$NAME" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' '-' | cut -c 1-24 | sed 's/^-*//; s/-*$//'
