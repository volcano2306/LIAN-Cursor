#!/bin/bash
# This test changes the active graphical login's cursors temporarily.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || {
  echo "Use a disposable GitHub-hosted macOS runner for this test." >&2; exit 2;
}
project="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$1"
shasum -a 256 -c SHA256SUMS.txt
hdiutil verify LIAN-MOUSE-macOS.dmg
work="$(mktemp -d)"
mount="$work/disk"
mkdir "$mount"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" LIAN-MOUSE-macOS.dmg
app="$work/LIAN-MOUSE.app"
cli="$app/Contents/MacOS/LIAN-MOUSE"
cleanup() {
  if [[ -x "$cli" ]]; then "$cli" --restore || true; fi
  hdiutil detach -quiet "$mount" || true
  rm -rf "$work"
}
trap cleanup EXIT
test "$(readlink "$mount/Applications")" = /Applications
ditto "$mount/LIAN-MOUSE.app" "$app"
cmp "$app/Contents/Resources/LIAN-MOUSE.cape" LIAN-MOUSE.cape
cmp "$project/LICENSE" "$mount/LICENSE.txt"
cmp "$project/LICENSE" "$app/Contents/Resources/LICENSE.txt"
python3 - "$project/LICENSE" LIAN-MOUSE.cape <<'PY'
from pathlib import Path
import plistlib, sys
assert plistlib.loads(Path(sys.argv[2]).read_bytes())["LIANUsageNotice"] == Path(sys.argv[1]).read_text(encoding="utf-8")
PY
test -s "$app/Contents/Resources/Preview.html"
plutil -lint "$app/Contents/Info.plist" LIAN-MOUSE.cape
codesign --verify --deep --strict "$app"
lipo "$cli" -verify_arch arm64 x86_64
lipo "$app/Contents/Helpers/engine" -verify_arch arm64 x86_64
"$cli" --check
"$cli" --check-ui
check_state() {
  "$cli" --status | python3 -c 'import json,sys; state=json.load(sys.stdin); target=int(sys.argv[1]); assert state["enabled"] is bool(target) and (not target or state["size"] == target), state' "$1"
}
check_state 0
xcrun clang -fobjc-arc -framework Cocoa -framework CoreGraphics "$project/tests/Mac-VisibleCursor.m" -o "$work/probe"
observable=true
probe() {
  "$work/probe" "$@" && return 0
  local result=$?
  if [[ $result == 77 ]]; then
    observable=false
    echo "::warning::This graphical session could not observe the displayed cursor during $1."
    echo "The displayed cursor could not be observed during $1 on this runner." >> "$GITHUB_STEP_SUMMARY"
    return 0
  fi
  return "$result"
}
probe baseline "$work/before.plist"
for points in 40 16 128; do
  "$cli" --apply "$points"
  check_state "$points"
  if [[ $points == 40 && $observable == true ]]; then
    probe themed "$work/before.plist" "$app/Contents/Resources/LIAN-MOUSE.cape"
  fi
done
"$cli" --restore
check_state 0
if [[ $observable == true ]]; then
  probe restored "$work/before.plist"
  if [[ $observable == true ]]; then
    echo "The foreground window displayed the themed arrow, text, link, open hand and closed hand, and restored their original images." >> "$GITHUB_STEP_SUMMARY"
  fi
fi
