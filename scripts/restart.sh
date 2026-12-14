#!/usr/bin/env bash
# Builds Shellter, quits the running instance of this build and starts the new one.
# The tabs come back with their directories; processes in them stop.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$("$ROOT/scripts/build.sh" | tail -1)"
BIN="$APP/Contents/MacOS/Shellter"

# The PIDs of the running instances of this build. pgrep is not reliable here: it does not
# find an instance that was started with long arguments, and a sandbox can hide the process.
# Launch Services knows every app; the path keeps other copies of Shellter running.
pids() {
  local asn
  for asn in $(lsappinfo find bundleid="$(defaults read "$APP/Contents/Info" CFBundleIdentifier)"); do
    if [[ "$(lsappinfo info -only executablepath "$asn")" == *"=\"$BIN\"" ]]; then
      lsappinfo info -only pid "$asn" | sed -n 's/^"pid"=//p'
    fi
  done
}

OLD="$(pids)"
if [[ -n "$OLD" ]]; then
  kill -TERM $OLD 2>/dev/null || true
  for _ in $(seq 1 50); do
    [[ -n "$(pids)" ]] || break
    sleep 0.1
  done
  [[ -z "$(pids)" ]] || kill -KILL $OLD 2>/dev/null || true
fi

# `open` sometimes fails with error -600 right after the old instance quit, mostly when
# it runs in a Shellter tab. Try again until the new instance runs.
for _ in $(seq 1 5); do
  open "$APP" 2>/dev/null || true
  for _ in $(seq 1 20); do
    [[ -n "$(pids)" ]] && { echo "$APP"; exit 0; }
    sleep 0.2
  done
done
echo "error: Shellter did not start" >&2
exit 1
