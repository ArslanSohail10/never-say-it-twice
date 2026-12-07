#!/bin/sh
# never-say-it-twice hook launcher. Plain POSIX sh: the only thing it assumes is a shell.
# It runs the hook with Node.js when Node is available, and otherwise does nothing at all, so a machine
# without Node gets one clear message at session start and never a failing hook.
event="$1"
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

if ! command -v node >/dev/null 2>&1; then
  cat >/dev/null 2>&1 # drain the event JSON Claude Code sends on stdin
  if [ "$event" = "SessionStart" ]; then
    printf '%s\n' '{"systemMessage":"never-say-it-twice is installed but not running: it needs Node.js 16 or newer, and `node` was not found on PATH."}'
  fi
  exit 0
fi

exec node "$here/hook-entry.js" "$event"
