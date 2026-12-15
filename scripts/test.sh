#!/usr/bin/env bash
# Runs the logic tests (ShellterTests). They do not start the app, and they build into
# their own folder, so they never replace the signed app in build/DerivedData.
# Xcode registers the test build with Launch Services; the script removes it again, so that
# Finder and `open -a Shellter` do not pick this copy (it has the same bundle ID).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
xcodegen generate --quiet
LOG="$(mktemp)"
status=0
xcodebuild test \
  -project Shellter.xcodeproj \
  -scheme Shellter \
  -only-testing:ShellterTests \
  -derivedDataPath build/TestData >"$LOG" 2>&1 || status=$?
grep -E "error:|' failed|Executed [0-9]+ tests?, .* in .*\) seconds$|\*\* TEST" "$LOG" | sort -u || true
rm -f "$LOG"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -u build/TestData/Build/Products/Debug/Shellter.app 2>/dev/null || true
exit $status
