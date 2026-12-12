"""Downscale the 1024 app-icon master into the flat icons iOS accepts.

The archived build gets its icons from the asset catalog (actool), but actool
is not available in every environment (it fails with "Unknown platform" when
the simulator/platform subsystem is broken). This script reads the PNG with
nothing but the standard library, box-averages it down to the two sizes a
bundle-root icon needs, and writes them back out:

    AppIcon60x60@2x.png   (120 x 120)
    AppIcon60x60@3x.png   (180 x 180)

Usage:

    python3 scripts/make-ios-icons.py <AppIcon-1024.png> <bundle-dir>
"""
import struct
import sys
import zlib

src_path, app_dir = sys.argv[1], sys.argv[2]
src = open(src_path, "rb").read()
assert src[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"

pos = 8
idat = b""
ihdr = None
while pos < len(src):
    length = struct.unpack(">I", src[pos:pos + 4])[0]
    ctype = src[pos + 4:pos + 8]
    data = src[pos + 8:pos + 8 + length]
    if ctype == b"IHDR":
        ihdr = struct.unpack(">IIBBBBB", data)
    elif ctype == b"IDAT":
        idat += data
    pos += 12 + length

w, h, bd, ct, comp, filt, inter = ihdr
assert bd == 8 and inter == 0, ("unsupported PNG", bd, inter)
channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ct]
raw = zlib.decompress(idat)
stride = w * channels

# Unfilter the scanlines.
pixels = bytearray()
prev = bytearray(stride)
p = 0
for y in range(h):
    f = raw[p]
    p += 1
    line = bytearray(raw[p:p + stride])
    p += stride
    if f == 1:
        for i in range(channels, stride):
            line[i] = (line[i] + line[i - channels]) & 255
    elif f == 2:
        for i in range(stride):
            line[i] = (line[i] + prev[i]) & 255
    elif f == 3:
        for i in range(stride):
            a = line[i - channels] if i >= channels else 0
            line[i] = (line[i] + ((a + prev[i]) // 2)) & 255
    elif f == 4:
        for i in range(stride):
            a = line[i - channels] if i >= channels else 0
            b = prev[i]
            c = prev[i - channels] if i >= channels else 0
            pp = a + b - c
            pa, pb, pc = abs(pp - a), abs(pp - b), abs(pp - c)
            pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
            line[i] = (line[i] + pr) & 255
    pixels += line
    prev = line

def box_scale(tw, th):
    rows = []
    xw = w / tw
    xh = h / th
    for y in range(th):
        y0 = int(y * xh)
        y1 = max(y0 + 1, int((y + 1) * xh))
        row = bytearray()
        for x in range(tw):
            x0 = int(x * xw)
            x1 = max(x0 + 1, int((x + 1) * xw))
            acc = [0] * channels
            count = 0
            for sy in range(y0, min(y1, h)):
                base = sy * stride
                for sx in range(x0, min(x1, w)):
                    off = base + sx * channels
                    for c in range(channels):
                        acc[c] += pixels[off + c]
                    count += 1
            row += bytes((v // count) & 255 for v in acc)
        rows.append(bytes(row))
    return rows

def write_png(tw, th, rows, dest):
    rawd = b"".join(b"\x00" + r for r in rows)
    def chunk(t, d):
        return (struct.pack(">I", len(d)) + t + d
                + struct.pack(">I", zlib.crc32(t + d)))
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", tw, th, 8, ct, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(rawd, 9))
    png += chunk(b"IEND", b"")
    open(dest, "wb").write(png)

write_png(120, 120, box_scale(120, 120), app_dir + "/AppIcon60x60@2x.png")
write_png(180, 180, box_scale(180, 180), app_dir + "/AppIcon60x60@3x.png")
print("ICONS_OK")
