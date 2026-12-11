"""Build a Mousecape-compatible property list from the original color cursors."""

import argparse
import plistlib
import struct
import zlib
from pathlib import Path
from zipfile import ZipFile


POINTS = 40
SOURCE = Path(__file__).resolve().parents[1] / "app" / "CursorSizes.zip"
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
CG = "com.apple.coregraphics."
CURSOR = "com.apple.cursor."
# Role names come from Mousecape's mousecloak/MCDefs.m. Tahoe also uses
# ArrowS and IBeamS. Unrelated roles, including one-way resizing, stay native.
ROLES = {
    "Arrow.cur": [CG + "Arrow", CG + "ArrowS"],
    "IBeam.cur": [CG + "IBeam", CG + "IBeamXOR", CG + "IBeamS"],
    "AppStarting.ani": [CURSOR + "4"],
    "Wait.ani": [CG + "Wait"],
    "No.cur": [CURSOR + "3"],
    "Crosshair.cur": [CURSOR + "7", CURSOR + "8"],
    "Grabbing.cur": [CURSOR + "11"],
    "Grab.cur": [CURSOR + "12"],
    "Hand.cur": [CURSOR + "13"],
    "SizeWE.cur": [CURSOR + "19", CURSOR + "28"],
    "SizeNS.cur": [CURSOR + "23", CURSOR + "32"],
    "SizeNESW.cur": [CURSOR + "30"],
    "SizeNWSE.cur": [CURSOR + "34"],
    "Help.cur": [CURSOR + "40"],
    "SizeAll.cur": [CG + "Move"],
}


def png_rows(image, pixels):
    # A PNG inside an ANI already has the correct lossless scanlines. Retain
    # their filters when stacking frames, with an independent first scanline.
    header = struct.pack(">IIBBBBB", pixels, pixels, 8, 6, 0, 0, 0)
    if image[12:16] != b"IHDR" or image[16:29] != header:
        raise ValueError("Expected an 8-bit RGBA PNG")
    compressed = bytearray()
    pos = len(PNG_SIGNATURE)
    while pos < len(image):
        length, tag = struct.unpack_from(">I4s", image, pos)
        if tag == b"IDAT":
            compressed.extend(image[pos + 8:pos + 8 + length])
        pos += 12 + length
    rows = bytearray(zlib.decompress(compressed))
    if len(rows) != pixels * (4 * pixels + 1):
        raise ValueError("Incorrect PNG scanline count")
    if rows[0] == 3:  # With a zero previous row, Average predicts half the left byte.
        for i in range(5, 1 + 4 * pixels):
            rows[i] = (rows[i] + rows[i-4] // 2) % 256
        rows[0] = 0
    elif rows[0] in (2, 4):
        rows[0] = 0 if rows[0] == 2 else 1
    return rows


def dib_rows(image, pixels):
    if struct.unpack_from("<IiiHHI", image) != (40, pixels, 2 * pixels, 1, 32, 0):
        raise ValueError("Expected an uncompressed square BGRA color cursor")
    stride = 4 * pixels
    rows = bytearray()
    for row in reversed(range(pixels)):
        pos = 40 + row * stride
        scanline = bytearray(image[pos:pos + stride])
        scanline[0::4], scanline[2::4] = scanline[2::4], scanline[0::4]
        rows.append(0)
        rows.extend(scanline)
    return rows


def decode_cursor(data, pixels):
    reserved, kind, count = struct.unpack_from("<HHH", data)
    if (reserved, kind) != (0, 2):
        raise ValueError("Expected a Windows CUR directory")
    for index in range(count):
        w, h, _, _, x, y, length, offset = struct.unpack_from("<BBBBHHII", data, 6 + 16 * index)
        if (w or 256, h or 256) != (pixels, pixels):
            continue
        if x >= pixels or y >= pixels or offset + length > len(data):
            raise ValueError("Invalid cursor hotspot or bitmap offset")
        image = data[offset:offset + length]
        rows = png_rows(image, pixels) if image.startswith(PNG_SIGNATURE) else dib_rows(image, pixels)
        return (x, y), rows
    raise ValueError(f"Missing original {pixels}-pixel bitmap")


def chunks(data):
    pos = 0
    while pos < len(data):
        tag, length = struct.unpack_from("<4sI", data, pos)
        start = pos + 8
        end = start + length
        if end > len(data):
            raise ValueError("Truncated ANI chunk")
        yield tag, data[start:end]
        pos = end + length % 2


def read_frames(data):
    if not data.startswith(b"RIFF"):
        return [data], 0.0
    if data[8:12] != b"ACON" or struct.unpack_from("<I", data, 4)[0] != len(data)-8:
        raise ValueError("Invalid ANI header")
    parts = dict(chunks(data[12:]))
    _, count, steps, _, _, _, _, ticks, flags = struct.unpack("<9I", parts[b"anih"])
    group = parts[b"LIST"]
    if group[:4] != b"fram" or not flags & 1:
        raise ValueError("Expected embedded CUR frames")
    frames = [payload for tag, payload in chunks(group[4:]) if tag == b"icon"]
    order = struct.unpack(f"<{steps}I", parts[b"seq "]) if b"seq " in parts else range(steps)
    rates = struct.unpack(f"<{steps}I", parts[b"rate"]) if b"rate" in parts else (ticks,)
    if len(frames) != count or not 1 <= steps <= 24 or len(set(rates)) != 1 or rates[0] == 0:
        raise ValueError("Animation cannot be represented by Mousecape's fixed-duration frames")
    return [frames[index] for index in order], rates[0] / 60.0


def png_chunk(name, payload):
    return (struct.pack(">I", len(payload)) + name + payload
            + struct.pack(">I", zlib.crc32(name + payload)))


def make_representation(data, pixels):
    frames, duration = read_frames(data)
    rows = bytearray()
    hotspot = None
    for frame in frames:
        current, scanlines = decode_cursor(frame, pixels)
        if hotspot is not None and current != hotspot:
            raise ValueError("Mousecape requires a shared hotspot throughout an animation")
        hotspot = current
        rows.extend(scanlines)
    header = struct.pack(">IIBBBBB", pixels, pixels * len(frames), 8, 6, 0, 0, 0)
    png = (PNG_SIGNATURE + png_chunk(b"IHDR", header)
           + png_chunk(b"sRGB", b"\0") + png_chunk(b"IDAT", zlib.compress(rows, 9))
           + png_chunk(b"IEND", b""))
    return png, hotspot, len(frames), duration


def build(archive):
    cursors = {}
    for name, identifiers in ROLES.items():
        standard, hot1, count, duration = make_representation(archive.read(f"{POINTS}/{name}"), POINTS)
        retina, hot2, count2, duration2 = make_representation(archive.read(f"{2*POINTS}/{name}"), 2*POINTS)
        master, hot256, count256, duration256 = make_representation((SOURCE.parent / "Cursors" / name).read_bytes(), 256)
        if (count, duration) != (count2, duration2) or (count, duration) != (count256, duration256):
            raise ValueError(f"The animation timing of {name} differs between resolutions")
        if any(abs(a / POINTS - b / 256) * POINTS > 0.6 for a, b in zip(hot1, hot256)):
            raise ValueError(f"The master hotspot of {name} does not align")
        if any(abs(2*a-b) > 1 for a, b in zip(hot1, hot2)):
            raise ValueError(f"The two resolutions of {name} do not align")
        definition = {
            "FrameCount": count, "FrameDuration": duration,
            "HotSpotX": hot2[0] / 2, "HotSpotY": hot2[1] / 2,
            "PointsWide": float(POINTS), "PointsHigh": float(POINTS),
            "Representations": [standard, retina],
            # The native app uses this master for larger pointer sizes.
            # Mousecape reads only the two standard 1x and 2x representations.
            "LIANSource256": master,
        }
        for identifier in identifiers:
            cursors[identifier] = definition
    info = plistlib.loads(Path(__file__).with_name("Info.plist").read_bytes())
    return {
        "Author": "volcano2306", "CapeName": info["CFBundleDisplayName"], "CapeVersion": 1.04,
        "LIANReleaseVersion": info["CFBundleShortVersionString"],
        "LIANUsageNotice": (Path(__file__).resolve().parents[2] / "LICENSE").read_text(encoding="utf-8"),
        "Identifier": "com.github.volcano2306.lian-mouse", "Version": 2.0,
        "MinimumVersion": 2.0, "HiDPI": True, "Cloud": False, "Cursors": cursors,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Destination .cape file")
    parser.add_argument("--preview", type=Path, help="Write the Retina arrow as a transparent PNG")
    args = parser.parse_args()
    with ZipFile(SOURCE) as archive:
        cape = build(archive)
    args.output.write_bytes(plistlib.dumps(cape, fmt=plistlib.FMT_XML))
    if args.preview:
        args.preview.write_bytes(cape["Cursors"][CG + "Arrow"]["Representations"][1])
