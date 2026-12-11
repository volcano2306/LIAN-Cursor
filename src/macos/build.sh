#!/bin/bash
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
out="${1:-$src/out}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
stage="$work/disk"
contents="$stage/LIAN-Cursor.app/Contents"
res="$contents/Resources"
mkdir -p "$res" "$contents/MacOS" "$contents/Helpers"
cp "$src/Info.plist" "$contents/"
cp "$src/Mousecape-LICENSE.txt" "$res/"
cp "$src/../../LICENSE" "$res/LICENSE.txt"
cp "$res/LICENSE.txt" "$stage/LICENSE.txt"
python3 "$src/build-theme.py" "$res/LIAN-Cursor.cape" --preview "$res/Preview.png" --sizes "$res/CursorSizes"
python3 "$src/build-preview.py" "$res/CursorSizes" "$res/Preview.html"

# The Windows icon already contains the project artwork as lossless PNGs.
iconset="$work/AppIcon.iconset"
mkdir "$iconset"
python3 - "$src/../installer/app.ico" "$iconset" <<'PY'
from pathlib import Path
import struct, subprocess, sys
ico = Path(sys.argv[1]).read_bytes()
folder = Path(sys.argv[2])
count = struct.unpack_from("<H", ico, 4)[0]
images = {}
for w, h, _, _, _, _, length, offset in struct.iter_unpack("<BBBBHHII", ico[6:6+16*count]):
    image = ico[offset:offset+length]
    if w == h and image.startswith(b"\x89PNG\r\n\x1a\n"):
        images[w or 256] = image
for points in (16, 32, 128, 256, 512):
    for scale, suffix in ((1, ""), (2, "@2x")):
        pixels = points * scale
        path = folder / f"icon_{points}x{points}{suffix}.png"
        path.write_bytes(images.get(pixels, images[256]))
        if pixels not in images:
            subprocess.run(["sips", "-z", str(pixels), str(pixels), str(path)], check=True, stdout=subprocess.DEVNULL)
PY
iconutil -c icns "$iconset" -o "$res/AppIcon.icns"

flags=(-fobjc-arc -Os -mmacosx-version-min=15.0 -arch arm64 -arch x86_64 -framework Cocoa -framework CoreGraphics -framework ImageIO)
xcrun clang "${flags[@]}" "$src/Engine.m" -o "$contents/Helpers/engine"
xcrun clang "${flags[@]}" "$src/Main.m" -o "$contents/MacOS/LIAN-Cursor"
codesign --force --sign - --timestamp=none "$contents/Helpers/engine"
codesign --force --sign - --timestamp=none "$stage/LIAN-Cursor.app"
codesign --verify --deep --strict "$stage/LIAN-Cursor.app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -quiet -volname LIAN-Cursor -srcfolder "$stage" -format UDZO -fs HFS+ "$out/LIAN-Cursor-macOS.dmg"
cp "$res/LIAN-Cursor.cape" "$out/LIAN-Cursor.cape"
(cd "$out" && shasum -a 256 LIAN-Cursor-macOS.dmg LIAN-Cursor.cape > SHA256SUMS.txt)
