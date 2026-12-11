#!/bin/bash
# This test changes the active graphical login's cursors temporarily.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || {
  echo "Use a disposable GitHub-hosted macOS runner for this test." >&2; exit 2;
}
project="$(cd "$(dirname "$0")/../.." && pwd)"
previous="${2:?Path to the published v1.0.4 disk image required}"
cd "$1"
shasum -a 256 -c SHA256SUMS.txt
hdiutil verify LIAN-Cursor-macOS.dmg
work="$(mktemp -d)"
mount="$work/disk"
previous_mount="$work/prior-disk"
mkdir "$mount" "$previous_mount"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" LIAN-Cursor-macOS.dmg
app="$work/LIAN-Cursor.app"
cli="$app/Contents/MacOS/LIAN-Cursor"
cleanup() {
  if [[ -x "$cli" ]]; then "$cli" --restore || true; fi
  if [[ -d "$previous_mount/LIAN-Cursor.app" ]]; then hdiutil detach -quiet "$previous_mount" || true; fi
  hdiutil detach -quiet "$mount" || true
  rm -rf "$work"
}
trap cleanup EXIT
test "$(readlink "$mount/Applications")" = /Applications
ditto "$mount/LIAN-Cursor.app" "$app"
cmp "$app/Contents/Resources/LIAN-Cursor.cape" LIAN-Cursor.cape
cmp "$project/LICENSE" "$mount/LICENSE.txt"
cmp "$project/LICENSE" "$app/Contents/Resources/LICENSE.txt"
python3 - "$project/LICENSE" LIAN-Cursor.cape "$app/Contents/Info.plist" <<'PY'
from pathlib import Path
import plistlib, sys
cape = plistlib.loads(Path(sys.argv[2]).read_bytes())
info = plistlib.loads(Path(sys.argv[3]).read_bytes())
assert cape["LIANUsageNotice"] == Path(sys.argv[1]).read_text(encoding="utf-8")
assert info["CFBundleName"] == info["CFBundleDisplayName"] == info["CFBundleExecutable"] == cape["CapeName"] == "LIAN-Cursor"
assert info["CFBundleShortVersionString"] == cape["LIANReleaseVersion"] == "1.0.7"
assert info["CFBundleIdentifier"] == cape["Identifier"] == "com.github.volcano2306.lian-mouse"
PY
test -s "$app/Contents/Resources/Preview.html"
sizes="$app/Contents/Resources/CursorSizes"
python3 "$project/tests/test-macos-pixels.py" "$sizes"
plutil -lint "$app/Contents/Info.plist" LIAN-Cursor.cape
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
xcrun clang -fobjc-arc -framework Cocoa -framework CoreGraphics -framework ImageIO "$project/tests/Mac-RegisteredPixels.m" -o "$work/registered"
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
# Apply the real previous release. Its named cursor registrations, preference and
# original cursor images must survive a same-user upgrade to the new application.
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$previous_mount" "$previous"
previous_app="$previous_mount/LIAN-Cursor.app"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$previous_app/Contents/Info.plist")" = "1.0.4"
codesign --verify --deep --strict "$previous_app"
prior_cli="$previous_app/Contents/MacOS/LIAN-Cursor"
"$prior_cli" --apply 72
state="$HOME/Library/Application Support/LIAN-MOUSE/cursor-state.plist"
cp "$state" "$work/pre-upgrade.plist"
check_state 72
"$cli" --apply
check_state 72
"$work/registered" themed "$sizes/72.plist" "$state"
"$app/Contents/Helpers/engine" test "$previous_app/Contents/Resources/LIAN-Cursor.cape"
python3 - "$work/pre-upgrade.plist" "$state" <<'PY'
from pathlib import Path
import plistlib, sys
old, new = (plistlib.loads(Path(p).read_bytes()) for p in sys.argv[1:])
assert old["originals"] and old["originals"] == new["originals"], "The actual original cursor backup changed during upgrade"
assert set(old["owned"]) == set(new["owned"]) and new["size"] == 72
PY
for points in 16 20 24 28 32 36 40 44 48 52 56 60 64 72 80 96 112 128; do
  "$cli" --apply "$points"
  check_state "$points"
  "$work/registered" themed "$sizes/$points.plist" "$state"
  if [[ $points == 40 && $observable == true ]]; then
    probe themed "$work/before.plist" "$app/Contents/Resources/LIAN-Cursor.cape"
  fi
done
"$cli" --restore
check_state 0
"$work/registered" restored - "$work/pre-upgrade.plist"
"$cli" --restore
check_state 0
if [[ $observable == true ]]; then
  probe restored "$work/before.plist"
  if [[ $observable == true ]]; then
    echo "The foreground window displayed the themed arrow, text, link, open hand and closed hand, and restored their original images." >> "$GITHUB_STEP_SUMMARY"
  fi
fi
