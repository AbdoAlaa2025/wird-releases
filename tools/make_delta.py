#!/usr/bin/env python3
"""make_delta.py - build a WIRD delta patch between two APKs, and prove it before writing it.

Why this shape: an APK is a zip and most of it does not change between builds. The unchanged entries are copied
byte-for-byte out of the installed APK, which is exact by construction. What does change is three dex files and
resources.arsc, and those are DEFLATED in the APK: a byte diff of the stored form is worthless (measured 25 Dec,
513->514: a 4.98 MB dex produced a 4.98 MB byte diff), while the raw content barely moves (classes.dex raw was
12,785,164 bytes in both builds). So the patch carries a zstd delta of the RAW content and the app re-deflates it with
the level that entry was built with - measured: level 6 reproduces the stored bytes exactly for all three dex files,
level 9 for AndroidManifest.xml.

Entry headers are never copied from the old APK: zipalign puts alignment padding in the local header's extra field, and
that padding changes whenever an entry moves (measured: a 10 KB stored .so whose content was identical still differed
at header byte 28).

Safety: the generator rebuilds the new APK from the old one and the patch it just made and refuses to write the patch
unless the rebuilt file matches the new APK byte for byte. A patch that cannot be applied is never published. The app
checks the same sha256 after applying and falls back to the full download on any mismatch.

Usage: make_delta.py --old OLD.apk --new NEW.apk --out OUT.patch [--json]
"""
import argparse
import hashlib
import json
import os
import struct
import sys
import zlib

try:
    import zstandard as zstd
except ImportError:  # pragma: no cover
    zstd = None

MAGIC = b"WIRDDELTA2"
DEFLATE_LEVEL = 6
DEFLATE_MEMLEVEL = 8


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


class Entry:
    __slots__ = ("name", "start", "data_start", "comp_size", "raw_size", "crc", "method", "end")

    def __init__(self, name, start, data_start, comp_size, raw_size, crc, method):
        self.name, self.start, self.data_start = name, start, data_start
        self.comp_size, self.raw_size, self.crc, self.method = comp_size, raw_size, crc, method
        self.end = None


def zip_layout(path):
    """Entry ranges in file order, plus the offset where the central directory starts."""
    import zipfile

    data = open(path, "rb").read()
    size = len(data)
    eocd = data.rfind(b"PK\x05\x06")
    if eocd < 0:
        raise SystemExit("not a zip: %s" % path)
    cd_off = struct.unpack("<I", data[eocd + 16:eocd + 20])[0]
    entries = []
    for i in zipfile.ZipFile(path).infolist():
        hdr = data[i.header_offset:i.header_offset + 30]
        if hdr[:4] != b"PK\x03\x04":
            raise SystemExit("bad local header for %s" % i.filename)
        name_len, extra_len = struct.unpack("<HH", hdr[26:30])
        data_start = i.header_offset + 30 + name_len + extra_len
        entries.append(Entry(i.filename, i.header_offset, data_start, i.compress_size,
                             i.file_size, i.CRC, i.compress_type))
    entries.sort(key=lambda e: e.start)
    for k, e in enumerate(entries):
        e.end = entries[k + 1].start if k + 1 < len(entries) else cd_off
    return data, entries, cd_off, size


def raw_content(data, e):
    if e.method == 0:
        return data[e.data_start:e.data_start + e.comp_size]
    d = zlib.decompressobj(-15)
    return d.decompress(data[e.data_start:e.data_start + e.comp_size]) + d.flush()


def deflate_raw(raw, level=DEFLATE_LEVEL):
    c = zlib.compressobj(level, zlib.DEFLATED, -15, DEFLATE_MEMLEVEL, 0)
    return c.compress(raw) + c.flush()


def level_for(raw, stored):
    """The deflate level that reproduces these stored bytes, or None when none does."""
    for level in (DEFLATE_LEVEL, 9, 8, 7, 5, 4, 3, 2, 1):
        if deflate_raw(raw, level) == stored:
            return level
    return None


def zdict(b):
    return zstd.ZstdCompressionDict(b, dict_type=zstd.DICT_TYPE_RAWCONTENT)


def zpack(new, old_dict_bytes=None, level=19):
    kw = dict(level=level, write_content_size=True, write_checksum=False)
    if old_dict_bytes is not None:
        kw["dict_data"] = zdict(old_dict_bytes)
    return zstd.ZstdCompressor(**kw).compress(new)


def zunpack(patch, size, old_dict_bytes=None):
    kw = {}
    if old_dict_bytes is not None:
        kw["dict_data"] = zdict(old_dict_bytes)
    return zstd.ZstdDecompressor(**kw).decompress(patch, max_output_size=size)


def build(old_path, new_path):
    if zstd is None:
        raise SystemExit("zstandard is required")
    old_data, old_entries, old_cd, old_size = zip_layout(old_path)
    new_data, new_entries, new_cd, new_size = zip_layout(new_path)
    old_by_name = {e.name: e for e in old_entries}

    plan = []          # output order: ["c", off, len] | ["l", off, len] | ["z", ...] | ["t", ...]
    lits = bytearray()  # every literal byte, compressed once at the end
    blobs = bytearray()  # per-entry zstd patches and the tail patch
    blob_pos = 0

    for e in new_entries:
        o = old_by_name.get(e.name)
        header = new_data[e.start:e.data_start]
        # The header is always literal: alignment padding in the extra field follows the entry's offset.
        plan.append(["l", len(lits), len(header)])
        lits += header
        if o is not None and o.crc == e.crc and o.method == e.method and o.comp_size == e.comp_size:
            plan.append(["c", o.data_start, e.comp_size])
        else:
            stored = new_data[e.data_start:e.data_start + e.comp_size]
            level = level_for(raw_content(new_data, e), stored) if e.method == 8 else 0
            if o is None or (e.method == 8 and level is None):
                plan.append(["l", len(lits), len(stored)])
                lits += stored
            else:
                new_raw = raw_content(new_data, e)
                old_raw = raw_content(old_data, o)
                patch = zpack(new_raw, old_raw)
                plan.append(["z", o.data_start, o.comp_size, e.method, len(new_raw), blob_pos, len(patch), level])
                blobs += patch
                blob_pos += len(patch)
        padding = e.end - (e.data_start + e.comp_size)
        if padding:
            plan.append(["l", len(lits), padding])
            lits += new_data[e.data_start + e.comp_size:e.end]

    old_tail = old_data[old_cd:]
    new_tail = new_data[new_cd:]
    tail_patch = zpack(new_tail, old_tail)
    plan.append(["t", old_cd, old_size - old_cd, len(new_tail), blob_pos, len(tail_patch)])
    blobs += tail_patch

    lit_patch = zpack(bytes(lits))
    header = {
        "v": 2,
        "old_sha256": sha256_file(old_path),
        "new_sha256": sha256_file(new_path),
        "new_size": new_size,
        "lit_size": len(lits),
        "lit_patch": [0, len(lit_patch)],
        "blob_base": len(lit_patch),
        "ops": plan,
    }
    hj = json.dumps(header, separators=(",", ":")).encode()
    out = bytearray(MAGIC)
    out += struct.pack("<I", len(hj))
    out += hj
    out += lit_patch
    out += blobs
    return bytes(out), header


def apply_patch(old_path, patch_bytes, out_path):
    if patch_bytes[:len(MAGIC)] != MAGIC:
        raise SystemExit("not a WIRDDELTA patch")
    (hlen,) = struct.unpack("<I", patch_bytes[len(MAGIC):len(MAGIC) + 4])
    base = len(MAGIC) + 4
    header = json.loads(patch_bytes[base:base + hlen])
    payload = patch_bytes[base + hlen:]
    lits = zunpack(payload[header["lit_patch"][0]:header["lit_patch"][0] + header["lit_patch"][1]], header["lit_size"])
    bb = header["blob_base"]
    old_data = open(old_path, "rb").read()
    out = bytearray()
    for op in header["ops"]:
        kind = op[0]
        if kind == "c":
            out += old_data[op[1]:op[1] + op[2]]
        elif kind == "l":
            out += lits[op[1]:op[1] + op[2]]
        elif kind == "z":
            data_off, comp_len, method, new_raw_len, blob_off, blob_len, level = op[1:]
            old_raw = raw_content(old_data, Entry("x", 0, data_off, comp_len, comp_len, 0, method))
            new_raw = zunpack(payload[bb + blob_off:bb + blob_off + blob_len], new_raw_len, old_raw)
            out += new_raw if method == 0 else deflate_raw(new_raw, level)
        elif kind == "t":
            off, ln, new_len, blob_off, blob_len = op[1:]
            out += zunpack(payload[bb + blob_off:bb + blob_off + blob_len], new_len, old_data[off:off + ln])
        else:
            raise SystemExit("unknown op %r" % (op,))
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

    patch, header = build(a.old, a.new)
    rebuilt = a.out + ".rebuilt"
    got = apply_patch(a.old, patch, rebuilt)
    want = header["new_sha256"]
    ok = got == want and os.path.getsize(rebuilt) == header["new_size"]
    os.unlink(rebuilt)
    if not ok:
        print("REFUSED: the patch did not rebuild the new APK (got %s, want %s)" % (got, want), file=sys.stderr)
        return 1
    with open(a.out, "wb") as f:
        f.write(patch)
    info = {"patch_bytes": len(patch), "old_bytes": os.path.getsize(a.old),
            "new_bytes": os.path.getsize(a.new), "sha256": want, "verified": True,
            "ops": len(header["ops"])}
    print(json.dumps(info) if a.json else
          "patch %d bytes from %d -> %d, rebuild sha256 %s (verified)" %
          (info["patch_bytes"], info["old_bytes"], info["new_bytes"], want))
    return 0


if __name__ == "__main__":
    sys.exit(main())
