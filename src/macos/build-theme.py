"""Build a Mousecape-compatible property list from the original color cursors."""

import argparse
import plistlib
import struct
import zlib
from pathlib import Path
from zipfile import ZipFile


POINTS = 40
POINT_SIZES = (16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56, 60, 64, 72, 80, 96, 112, 128)
MASTER_PIXELS = 256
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


def encode_strip(frames, pixels):
    header = struct.pack(">IIBBBBB", pixels, pixels * len(frames), 8, 6, 0, 0, 0)
    return (PNG_SIGNATURE + png_chunk(b"IHDR", header) + png_chunk(b"sRGB", b"\0")
            + png_chunk(b"IDAT", zlib.compress(b"".join(frames), 9)) + png_chunk(b"IEND", b""))


def original_frames(data, pixels):
    frames, duration = read_frames(data)
    decoded = [decode_cursor(frame, pixels) for frame in frames]
    hotspots, scanlines = zip(*decoded)
    if len(set(hotspots)) != 1:
        raise ValueError("Mousecape requires a shared hotspot throughout an animation")
    return scanlines, hotspots[0], duration


def unfilter(scanlines, pixels):
    """Decode RGBA only for the sizes missing from the Windows artwork."""
    stride = 4 * pixels
    previous = bytes(stride)
    result = bytearray()
    for pos in range(0, len(scanlines), stride + 1):
        kind = scanlines[pos]
        row = bytearray(scanlines[pos + 1:pos + 1 + stride])
        if kind > 4:
            raise ValueError("Unsupported PNG scanline filter")
        if kind:
            for i, value in enumerate(row):
                left = row[i - 4] if i >= 4 else 0
                above = previous[i]
                if kind == 1:
                    predicted = left
                elif kind == 2:
                    predicted = above
                elif kind == 3:
                    predicted = (left + above) // 2
                else:
                    corner = previous[i - 4] if i >= 4 else 0
                    p = left + above - corner
                    a, b, c = abs(p - left), abs(p - above), abs(p - corner)
                    predicted = left if a <= b and a <= c else above if b <= c else corner
                row[i] = (value + predicted) & 255
        result.extend(row)
        previous = row
    return result


def area_weights(source_size, target_size):
    # Source and destination pixel edges share the integer grid source_size * target_size.
    ranges = []
    for dest in range(target_size):
        start, end = dest * source_size, (dest + 1) * source_size
        samples = []
        for src in range(start // target_size, (end - 1) // target_size + 1):
            length = min(end, (src + 1) * target_size) - max(start, src * target_size)
            samples.append((src, length))
        ranges.append(samples)
    return ranges


def reduce_frame(rgba, source_size, target_size):
    """Area-average directly from the original frame, weighting RGB by alpha."""
    ranges = area_weights(source_size, target_size)
    area = source_size * source_size
    rows = bytearray()
    for y_samples in ranges:
        rows.append(0)  # independent unfiltered PNG scanline
        for x_samples in ranges:
            alpha = red = green = blue = 0
            for sy, wy in y_samples:
                row_start = sy * source_size * 4
                for sx, wx in x_samples:
                    i = row_start + sx * 4
                    weight = rgba[i + 3] * wx * wy
                    alpha += weight
                    red += weight * rgba[i]
                    green += weight * rgba[i + 1]
                    blue += weight * rgba[i + 2]
            a = (alpha + area // 2) // area
            if a:
                rows.extend(((red + alpha // 2) // alpha, (green + alpha // 2) // alpha,
                             (blue + alpha // 2) // alpha, a))
            else:
                rows.extend(b"\0\0\0\0")
    return rows


def build(archive, sizes_dir=None):
    cursors = {}
    points = POINT_SIZES if sizes_dir else (POINTS,)
    size_roles = {p: {} for p in points}
    pixel_sizes = {n for p in points for n in (p, 2 * p)} | {MASTER_PIXELS}
    required_originals = {2 * p for p in POINT_SIZES}
    archived = set(archive.namelist())
    for name, identifiers in ROLES.items():
        original = (SOURCE.parent / "Cursors" / name).read_bytes()
        first = read_frames(original)[0][0]
        entries = struct.unpack_from("<H", first, 4)[0]
        available = {first[6 + 16 * i] or 256 for i in range(entries)}
        master, master_hotspot, duration = original_frames(original, MASTER_PIXELS)
        count = len(master)
        pixels_png = {}
        hotspots = {}
        rgba_master = None
        for pixels in sorted(pixel_sizes):
            archive_key = f"{pixels}/{name}"
            if pixels == MASTER_PIXELS:
                scanlines, hotspots[pixels] = master, master_hotspot
            elif archive_key in archived or pixels in available:
                data = archive.read(archive_key) if archive_key in archived else original
                scanlines, hotspots[pixels], frame_duration = original_frames(data, pixels)
                if (len(scanlines), frame_duration) != (count, duration):
                    raise ValueError(f"Animation timing differs for {name} at {pixels} pixels")
            else:
                if pixels in required_originals:
                    raise ValueError(f"Missing expected original for {name} at {pixels} pixels")
                if rgba_master is None:
                    rgba_master = [unfilter(frame, MASTER_PIXELS) for frame in master]
                scanlines = [reduce_frame(frame, MASTER_PIXELS, pixels) for frame in rgba_master]
            pixels_png[pixels] = encode_strip(scanlines, pixels)
            if sizes_dir:
                folder = sizes_dir / str(pixels)
                folder.mkdir(parents=True, exist_ok=True)
                (folder / (Path(name).stem + ".png")).write_bytes(pixels_png[pixels])
        for p in points:
            hot2 = hotspots[2 * p]
            if p in hotspots and any(abs(2*a-b) > 1 for a, b in zip(hotspots[p], hot2)):
                raise ValueError(f"Hotspots differ for {name} at {p} points")
            definition = {
                "FrameCount": count, "FrameDuration": duration,
                "HotSpotX": hot2[0] / 2, "HotSpotY": hot2[1] / 2,
                "PointsWide": float(p), "PointsHigh": float(p),
            }
            if sizes_dir:
                filename = Path(name).stem + ".png"
                indexed = dict(definition, Representations=[f"{p}/{filename}", f"{2*p}/{filename}"])
                for identifier in identifiers:
                    size_roles[p][identifier] = indexed
            if p == POINTS:
                embedded = dict(definition, Representations=[pixels_png[p], pixels_png[2*p]],
                                LIANSource256=pixels_png[MASTER_PIXELS])
                for identifier in identifiers:
                    cursors[identifier] = embedded
    if sizes_dir:
        for p, roles in size_roles.items():
            index = {"FormatVersion": 1, "PointSize": p, "Cursors": roles}
            (sizes_dir / f"{p}.plist").write_bytes(plistlib.dumps(index, fmt=plistlib.FMT_BINARY))
    info = plistlib.loads(Path(__file__).with_name("Info.plist").read_bytes())
    return {
        "Author": "volcano2306", "CapeName": info["CFBundleDisplayName"], "CapeVersion": 1.07,
        "LIANReleaseVersion": info["CFBundleShortVersionString"],
        "LIANUsageNotice": (Path(__file__).resolve().parents[2] / "LICENSE").read_text(encoding="utf-8"),
        "Identifier": "com.github.volcano2306.lian-mouse", "Version": 2.0,
        "MinimumVersion": 2.0, "HiDPI": True, "Cloud": False, "Cursors": cursors,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Destination .cape file")
    parser.add_argument("--preview", type=Path, help="Write the Retina arrow as a transparent PNG")
    parser.add_argument("--sizes", type=Path, help="Write exact native cursor images and per-size indexes")
    args = parser.parse_args()
    with ZipFile(SOURCE) as archive:
        cape = build(archive, args.sizes)
    args.output.write_bytes(plistlib.dumps(cape, fmt=plistlib.FMT_XML))
    if args.preview:
        args.preview.write_bytes(cape["Cursors"][CG + "Arrow"]["Representations"][1])
