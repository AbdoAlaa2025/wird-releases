#!/usr/bin/env python3
"""عدد الألوان الفريدة في صورة PNG — بدون أي مكتبة خارجية.

ليه: «مفيش كراش» مش دليل إن التطبيق فتح على شاشة فيها حاجة. الشاشة البيضا بترجّع صفر تنوع،
والأداة لازم تفرّق بين «فتح وفيه محتوى» و«فتح على شاشة فاضية». ImageMagick مش مضمون على الـrunner،
فبنفك الـPNG هنا بالـstdlib (zlib + struct) وبنعدّ الألوان على عيّنة منتظمة.

    python3 tools/png_colors.py shot.png     -> رقم (عدد الألوان في العيّنة)
"""
import struct
import sys
import zlib


def decode(path):
    d = open(path, 'rb').read()
    if d[:8] != b'\x89PNG\r\n\x1a\n':
        raise SystemExit('not a png')
    i, w, h, bd, ct, idat = 8, 0, 0, 8, 6, b''
    while i < len(d):
        ln = struct.unpack('>I', d[i:i + 4])[0]
        typ = d[i + 4:i + 8]
        data = d[i + 8:i + 8 + ln]
        i += 12 + ln
        if typ == b'IHDR':
            w, h, bd, ct = struct.unpack('>IIBB', data[:10])
        elif typ == b'IDAT':
            idat += data
        elif typ == b'IEND':
            break
    raw = zlib.decompress(idat)
    chans = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ct]
    bpp = chans * max(1, bd // 8)
    stride = w * bpp
    out = bytearray()
    prev = bytearray(stride)
    pos = 0
    for _ in range(h):
        f = raw[pos]
        pos += 1
        line = bytearray(raw[pos:pos + stride])
        pos += stride
        if f == 1:
            for x in range(bpp, stride):
                line[x] = (line[x] + line[x - bpp]) & 255
        elif f == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif f == 3:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                line[x] = (line[x] + ((a + prev[x]) >> 1)) & 255
        elif f == 4:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                b = prev[x]
                c = prev[x - bpp] if x >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        out += line
        prev = line
    counts = {}
    total = 0
    for y in range(0, h, 8):
        row = y * stride
        for x in range(0, w, 8):
            o = row + x * bpp
            px = bytes(out[o:o + bpp])
            counts[px] = counts.get(px, 0) + 1
            total += 1
    # الخلفية = اللون الأكتر تكرارًا. «مساحة غير الخلفية» بتمسك الشاشة اللي فيها هيدر
    # وباقيها فاضي: عدّاد الألوان لوحده بيعدّيها، النسبة مش بتعدّيها.
    bg = max(counts.items(), key=lambda kv: kv[1])[0] if counts else b'\x00'
    non_bg = sum(c for px, c in counts.items() if max(abs(px[i] - bg[i]) for i in range(3)) > 8)
    area = (non_bg / total) if total else 0.0
    return w, h, len(counts), area


if __name__ == '__main__':
    w, h, n, area = decode(sys.argv[1])
    # سطر واحد بيتقرا بالـsed في emu_smoke.sh
    print('COLORS=%d AREA=%.3f' % (n, area))
