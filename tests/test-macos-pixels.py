"""Compare the native Mac manifests and PNGs with the original Windows frames."""
from functools import lru_cache
import math
from pathlib import Path
import plistlib
import struct
import sys
from zipfile import ZipFile
import zlib

POINTS = (16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56, 60, 64, 72, 80, 96, 112, 128)
SIZES = {2 * pt for pt in POINTS}
MAPPING = {
    'Arrow': ['com.apple.coregraphics.Arrow', 'com.apple.coregraphics.ArrowS'],
    'IBeam': ['com.apple.coregraphics.IBeam', 'com.apple.coregraphics.IBeamXOR', 'com.apple.coregraphics.IBeamS'],
    'AppStarting': [4], 'Wait': ['com.apple.coregraphics.Wait'], 'No': [3], 'Crosshair': [7, 8],
    'Grabbing': [11], 'Grab': [12], 'Hand': [13], 'SizeWE': [19, 28], 'SizeNS': [23, 32],
    'SizeNESW': [30], 'SizeNWSE': [34], 'Help': [40], 'SizeAll': ['com.apple.coregraphics.Move'],
}
ROLES = {name: [f'com.apple.cursor.{x}' if isinstance(x, int) else x for x in ids] for name, ids in MAPPING.items()}


def png(blob):
    assert blob[:8] == b'\x89PNG\r\n\x1a\n'
    pos, packed = 8, bytearray()
    while pos < len(blob):
        size, tag = struct.unpack_from('>I4s', blob, pos)
        data = blob[pos + 8:pos + 8 + size]
        assert zlib.crc32(tag + data) == int.from_bytes(blob[pos + 8 + size:pos + 12 + size], 'big')
        if tag == b'IHDR':
            width, height, depth, color, compression, filters, interlace = struct.unpack('>IIBBBBB', data)
            assert (depth, color, compression, filters, interlace) == (8, 6, 0, 0, 0)
        if tag == b'IDAT':
            packed.extend(data)
        pos += size + 12
    rows = zlib.decompress(packed)
    stride = 4 * width
    assert len(rows) == (stride + 1) * height
    result = bytearray()
    prev = bytearray(stride)
    for y in range(height):
        i = y * (stride + 1)
        f, row = rows[i], bytearray(rows[i+1:i+1+stride])
        if f == 2:
            row = bytearray((a+b)&255 for a,b in zip(row,prev))
        elif f:
            assert f in (1, 3, 4)
            for x in range(stride):
                a = row[x-4] if x >= 4 else 0
                b = prev[x]
                if f == 4:
                    c = prev[x-4] if x >= 4 else 0
                    pa, pb, pc = abs(b-c), abs(a-c), abs(a+b-2*c)
                    predictor = a if pa <= pb and pa <= pc else b if pb <= pc else c
                else:
                    predictor = a if f == 1 else (a+b)//2
                row[x] = (row[x]+predictor)&255
        result.extend(row)
        prev = row
    return width, height, bytes(result)


def riff_children(data):
    pos = 0
    while pos < len(data):
        tag, n = struct.unpack_from('<4sI', data, pos)
        yield tag, data[pos+8:pos+8+n]
        pos += 8+n+(n&1)
    assert pos == len(data)


def frames(blob):
    if not blob.startswith(b'RIFF'):
        return [blob], 0
    contents = dict(riff_children(blob[12:]))
    frame_count, steps = struct.unpack_from('<II', contents[b'anih'], 4)
    rate = struct.unpack_from('<I', contents[b'anih'], 28)[0]
    rates = struct.unpack(f'<{steps}I', contents[b'rate']) if b'rate' in contents else [rate]
    assert len(set(rates)) == 1
    records = [f for tag, f in riff_children(contents[b'LIST'][4:]) if tag == b'icon']
    assert len(records) == frame_count
    order = struct.unpack(f'<{steps}I', contents[b'seq ']) if b'seq ' in contents else range(steps)
    return [records[i] for i in order], rates[0] / 60


def cur(blob, width):
    reserved, kind, count = struct.unpack_from('<HHH', blob)
    assert (reserved, kind) == (0, 2)
    for w,h,_,_,x,y,n,offset in struct.iter_unpack('<BBBBHHII', blob[6:6+16*count]):
        if (w or 256, h or 256) != (width,width):
            continue
        payload = blob[offset:offset+n]
        if payload[:4] == b'\x89PNG':
            pw,ph,pixels = png(payload)
            assert (pw,ph) == (width,width)
            return pixels,(x,y)
        assert struct.unpack_from('<IiiHHI',payload) == (40,width,width*2,1,32,0)
        pixels = bytearray()
        for row in reversed(range(width)):
            start = 40 + row*4*width
            bgra = payload[start:start+4*width]
            rgba = bytearray(bgra)
            rgba[0::4],rgba[2::4] = bgra[2::4],bgra[0::4]
            pixels.extend(rgba)
        return bytes(pixels),(x,y)
    raise ValueError(f'Missing Windows {width}px frame')


def area_from_master(src, n):
    # Independent integer-area integration in premultiplied alpha; each weight
    # is a rectangle intersection on the common 256*n coordinate grid.
    intervals=[]
    for d in range(n):
        lo,hi=d*256,(d+1)*256
        intervals.append([(q,min(hi,(q+1)*n)-max(lo,q*n)) for q in range(lo//n,(hi-1)//n+1)])
    out=bytearray()
    for ys in intervals:
        for xs in intervals:
            a=r=g=b=0
            for y,wy in ys:
                for x,wx in xs:
                    i=(256*y+x)*4
                    weight=wx*wy*src[i+3]
                    if weight:
                        a+=weight; r+=weight*src[i]; g+=weight*src[i+1]; b+=weight*src[i+2]
            alpha=(a+32768)//65536
            out.extend(((2*r+a)//(2*a),(2*g+a)//(2*a),(2*b+a)//(2*a),alpha) if alpha else (0,0,0,0))
    return bytes(out)


def audit(folder, app):
    native = {p:plistlib.loads((folder/f'{p}.plist').read_bytes()) for p in POINTS}
    ids = {i for group in ROLES.values() for i in group}
    for p,manifest in native.items():
        assert manifest['FormatVersion']==1 and manifest['PointSize']==p and set(manifest['Cursors'])==ids
    count=0
    with ZipFile(app/'CursorSizes.zip') as archive:
        for name,aliases in ROLES.items():
            filename=name+('.ani' if name in ('Wait','AppStarting') else '.cur')
            full=(app/'Cursors'/filename).read_bytes()
            @lru_cache(maxsize=None)
            def reference(n):
                entry=f'{n}/{filename}'
                if n not in SIZES:
                    master,rate,_=reference(256)
                    return [area_from_master(f,n) for f in master],rate,None
                data,rate=frames(archive.read(entry) if entry in archive.NameToInfo else full)
                decoded=[cur(f,n) for f in data]
                assert len({hot for _,hot in decoded})==1
                return [rgba for rgba,_ in decoded],rate,decoded[0][1]
            verified={}
            for p,manifest in native.items():
                role=manifest['Cursors'][aliases[0]]
                assert all(manifest['Cursors'][alias]==role for alias in aliases)
                retina,duration,hot=reference(2*p)
                assert (role['PointsWide'],role['PointsHigh'],role['HotSpotX'],role['HotSpotY'])==(p,p,hot[0]/2,hot[1]/2), (name,p,'geometry')
                assert role['FrameCount']==len(retina) and math.isclose(role['FrameDuration'],duration), (name,p,'timing')
                assert len(role['Representations'])==2
                for n,path in zip((p,2*p),role['Representations']):
                    assert path==f'{n}/{name}.png', (name,p,path)
                    if n not in verified:
                        src,_,_=reference(n)
                        w,h,packed=png((folder/path).read_bytes())
                        assert (w,h)==(n,n*len(src)) and packed==b''.join(src), (name,n,'RGBA mismatch')
                        verified[n]=len(src)
                    count+=verified[n]
            reference.cache_clear()
    assert count==18*2*37
    print(f'18 point sizes, 2 display densities, {len(ids)} role identifiers, {count} frame uses: exact original RGBA, dimensions, hotspots and animation timing.')


if __name__=='__main__':
    audit(Path(sys.argv[1]), Path(__file__).resolve().parents[1]/'src/app')
