#!/usr/bin/env python3
"""make_omgp1.py - build the OMGP1 delta patch WIRD's updater already applies, and prove it before writing it.

Format (the one com.aladdinadv.wird.util.update.BsPatch reads):
    "OMGP1\\0" | newSize u64be | c0 u64be | c1 u64be | c2 u64be | deflate(ctrl) | deflate(diff) | deflate(extra)
Each ctrl triple is (x, y, z): x bytes are new = old[oldpos+i] + diff[i], then y bytes come from extra, then oldpos += x + y + z.

Why this shape: an APK is a zip and most entries never change, so the patch says "copy these bytes from the installed APK"
instead of carrying them. The entries that do change (three dex files, resources.arsc, the signature files) are carried
as they are - their stored bytes are already deflated, so a byte delta of them saves nothing (measured 25 Dec: a 4.98 MB
dex produced a 4.98 MB byte diff).

Safety: the generator rebuilds the new APK from the old one and the patch it just made, and refuses to write the patch
unless the rebuilt file matches byte for byte. A patch that cannot be applied is never published. The app checks the same
sha256 after applying and falls back to the full download on any mismatch.

Usage: make_omgp1.py --old OLD.apk --new NEW.apk --out OUT.patch [--json]
"""
import argparse
import hashlib
import json
import os
import struct
import sys
import zipfile
import zlib

MAGIC = b"OMGP1\x00"


def offtout(x):
    """bsdiff's sign-magnitude 8-byte little-endian number - the encoding BsPatch.offtin reads."""
    y = -x if x < 0 else x
    buf = bytearray(8)
    for i in range(8):
        buf[i] = y & 0xFF
        y >>= 8
    buf[7] = (buf[7] & 0x7F) | (0x80 if x < 0 else 0)
    return bytes(buf)


def offtin(b, o):
    y = b[o + 7] & 0x7F
    for i in range(6, -1, -1):
        y = (y << 8) | b[o + i]
    return -y if (b[o + 7] & 0x80) else y


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def zip_layout(path):
    """Entry ranges in file order plus the offset where the central directory starts."""
    data = open(path, "rb").read()
    eocd = data.rfind(b"PK\x05\x06")
    if eocd < 0:
        raise SystemExit("not a zip: %s" % path)
    cd_off = struct.unpack("<I", data[eocd + 16:eocd + 20])[0]
    out = []
    for i in zipfile.ZipFile(path).infolist():
        hdr = data[i.header_offset:i.header_offset + 30]
        if hdr[:4] != b"PK\x03\x04":
            raise SystemExit("bad local header for %s" % i.filename)
        name_len, extra_len = struct.unpack("<HH", hdr[26:30])
        out.append({"name": i.filename, "start": i.header_offset,
                    "data_start": i.header_offset + 30 + name_len + extra_len,
                    "comp": i.compress_size, "crc": i.CRC, "method": i.compress_type})
    out.sort(key=lambda e: e["start"])
    for k, e in enumerate(out):
        e["end"] = out[k + 1]["start"] if k + 1 < len(out) else cd_off
    return data, out, cd_off, len(data)


def plan(old_path, new_path):
    """Copy ops for bytes that are identical in both files, literals for everything else, in output order."""
    old_data, old_entries, old_cd, old_size = zip_layout(old_path)
    new_data, new_entries, new_cd, new_size = zip_layout(new_path)
    old_by = {e["name"]: e for e in old_entries}
    ops = []
    for e in new_entries:
        o = old_by.get(e["name"])
        header = new_data[e["start"]:e["data_start"]]
        ops.append(("lit", header))
        if o is not None and o["crc"] == e["crc"] and o["method"] == e["method"] and o["comp"] == e["comp"]:
            ops.append(("copy", o["data_start"], e["comp"]))
        else:
            ops.append(("lit", new_data[e["data_start"]:e["data_start"] + e["comp"]]))
        pad = e["end"] - (e["data_start"] + e["comp"])
        if pad:
            ops.append(("lit", new_data[e["data_start"] + e["comp"]:e["end"]]))
    # The tail (central directory, APK signing block, EOCD) records every entry offset, so it changes whenever an
    # entry moves: it is carried, never copied from the old file.
    ops.append(("lit", new_data[new_cd:]))
    return ops, new_size, old_size


def build(old_path, new_path):
    ops, new_size, old_size = plan(old_path, new_path)
    ctrl = bytearray()
    diff = bytearray()
    extra = bytearray()
    oldpos = 0
    pos = 0  # where we are in the new file, for sanity only
    for op in ops:
        if op[0] == "copy":
            _, o, ln = op
            if oldpos != o:
                ctrl += offtout(0) + offtout(0) + offtout(o - oldpos)
                oldpos = o
            ctrl += offtout(ln) + offtout(0) + offtout(0)
            diff += bytes(ln)  # identical bytes: new = old + 0
            oldpos += ln
            pos += ln
        else:
            b = op[1]
            if not b:
                continue
            ctrl += offtout(0) + offtout(len(b)) + offtout(0)
            extra += b
            pos += len(b)
    if pos != new_size:
        raise SystemExit("plan covers %d of %d bytes" % (pos, new_size))
    c0 = zlib.compress(bytes(ctrl), 9)
    c1 = zlib.compress(bytes(diff), 9)
    c2 = zlib.compress(bytes(extra), 9)
    out = bytearray(MAGIC)
    out += struct.pack(">qqqq", new_size, len(c0), len(c1), len(c2))
    out += c0 + c1 + c2
    return bytes(out), {"new_size": new_size, "ctrl": len(c0), "diff": len(c1), "extra": len(c2),
                        "old_size": old_size}


def apply_patch(old_path, patch, out_path):
    """The same algorithm BsPatch runs on the device, so the proof here is the proof there."""
    if patch[:len(MAGIC)] != MAGIC:
        raise SystemExit("not an OMGP1 patch")
    new_size, c0, c1, c2 = struct.unpack(">qqqq", patch[6:38])
    start = 38
    if start + c0 + c1 + c2 != len(patch):
        raise SystemExit("patch lengths do not add up")
    ctrl = zlib.decompress(patch[start:start + c0])
    diff = zlib.decompress(patch[start + c0:start + c0 + c1])
    extra = zlib.decompress(patch[start + c0 + c1:])
    old = open(old_path, "rb").read()
    out = bytearray()
    ci = di = ei = 0
    oldpos = 0
    while len(out) < new_size:
        x, y, z = offtin(ctrl, ci), offtin(ctrl, ci + 8), offtin(ctrl, ci + 16)
        ci += 24
        for i in range(x):
            p = oldpos + i
            out.append((diff[di + i] + (old[p] if 0 <= p < len(old) else 0)) & 0xFF)
        di += x
        oldpos += x
        out += extra[ei:ei + y]
        ei += y
        oldpos += z
    with open(out_path, "wb") as f:
        f.write(out)
    return hashlib.sha256(out).hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--old", required=True)
    ap.add_argument("--new", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    patch, info = build(a.old, a.new)
    rebuilt = a.out + ".rebuilt"
    got = apply_patch(a.old, patch, rebuilt)
    want = sha256_file(a.new)
    ok = got == want and os.path.getsize(rebuilt) == os.path.getsize(a.new)
    os.unlink(rebuilt)
    if not ok:
        print("REFUSED: the patch did not rebuild the new APK (got %s, want %s)" % (got, want), file=sys.stderr)
        return 1
    with open(a.out, "wb") as f:
        f.write(patch)
    info.update({"patch_bytes": len(patch), "new_bytes": os.path.getsize(a.new),
                 "sha256": want, "verified": True})
    print(json.dumps(info) if a.json else
          "patch %d bytes (%d -> %d), rebuild sha256 %s (verified)" %
          (len(patch), info["old_size"], info["new_bytes"], want))
    return 0


if __name__ == "__main__":
    sys.exit(main())
