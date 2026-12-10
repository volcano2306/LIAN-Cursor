#!/bin/bash
# This test changes the active graphical login's cursors temporarily.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || {
  echo "Use a disposable GitHub-hosted macOS runner for this test." >&2; exit 2;
}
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
plutil -lint "$app/Contents/Info.plist" LIAN-MOUSE.cape
codesign --verify --deep --strict "$app"
lipo -verify_arch arm64 x86_64 "$cli"
lipo -verify_arch arm64 x86_64 "$app/Contents/Helpers/engine"
"$cli" --check
"$cli" --check-ui
check_state() {
  "$cli" --status | python3 -c 'import json,sys; state=json.load(sys.stdin); target=int(sys.argv[1]); assert state["enabled"] is bool(target) and (not target or state["size"] == target), state' "$1"
}
check_state 0
for points in 40 16 128; do
  "$cli" --apply "$points"
  check_state "$points"
done
"$cli" --restore
check_state 0
