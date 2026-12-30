#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check_version_json.py - fail a publish when the app on a phone could not read version.json.

This mirrors com.aladdinadv.wird.util.update.UpdateRules.parse exactly, key for key, because a manifest the
app cannot parse is an update that never happens: parse() returns null, the check throws "bad_json", and the
phone shows «التحديث ماكملش (النت أو الملف مش مطابق)». That is exactly how 0.47.79 shipped a patch entry the
app rejects (no fromVersionCode), so this runs on every publish from now on.

Usage: check_version_json.py FILE
Exit 0 = the app's parser accepts it, 1 = it does not (reason on stderr).
"""
import json
import re
import sys
from urllib.parse import urlparse

MAX_APK_BYTES = 800 * 1024 * 1024
MAX_JSON_BYTES = 256 * 1024
HOSTS = ("github.com", "githubusercontent.com", "github.io")
HEX64 = re.compile(r"^[0-9a-f]{64}$")


def host_allowed(url):
    try:
        u = urlparse(url)
    except ValueError:
        return False
    if u.scheme != "https" or u.username or not u.hostname:
        return False
    return any(u.hostname == h or u.hostname.endswith("." + h) for h in HOSTS)


def check(doc):
    """Return a list of problems; empty means the app parses this file."""
    bad = []
    if not isinstance(doc, dict):
        return ["not a JSON object"]
    code = doc.get("versionCode")
    if not isinstance(code, int) or isinstance(code, bool) or code <= 0:
        bad.append("versionCode must be a positive int (app: getInt)")
    apk = doc.get("apkUrl")
    if not isinstance(apk, str) or not host_allowed(apk):
        bad.append("apkUrl must be https on github.com / githubusercontent.com / github.io")
    sha = doc.get("sha256")
    if not isinstance(sha, str) or not HEX64.match(sha.lower()):
        bad.append("sha256 must be 64 hex characters")
    size = doc.get("size", 0)
    if not isinstance(size, int) or size < 0 or size > MAX_APK_BYTES:
        bad.append("size must be 0..800 MB")
    patches = doc.get("patches", [])
    if patches is None:
        patches = []
    if not isinstance(patches, list):
        bad.append("patches must be a list")
        return bad
    for i, p in enumerate(patches):
        where = "patches[%d]" % i
        if not isinstance(p, dict):
            bad.append(where + ": not an object")
            continue
        # getString throws when the key is absent, and the whole parse then returns null.
        for key in ("url", "sha256"):
            if not isinstance(p.get(key), str):
                bad.append(where + ": missing " + key + " (app: getString)")
        if isinstance(p.get("url"), str) and not host_allowed(p["url"]):
            bad.append(where + ": url host not allowed")
        if isinstance(p.get("sha256"), str) and not HEX64.match(p["sha256"].lower()):
            bad.append(where + ": sha256 must be 64 hex")
        psz = p.get("size", 0)
        if not isinstance(psz, int) or not (1 <= psz <= MAX_APK_BYTES):
            bad.append(where + ": size must be 1..800 MB")
        # getInt throws when the key is absent - this is the key that broke 0.47.79.
        fvc = p.get("fromVersionCode")
        if not isinstance(fvc, int) or isinstance(fvc, bool):
            bad.append(where + ": missing fromVersionCode (app: getInt) - the app cannot read this file at all")
        base = p.get("baseSha256", "")
        if base and not (isinstance(base, str) and HEX64.match(base.lower())):
            bad.append(where + ": baseSha256 must be 64 hex when present")
    return bad


def main():
    if len(sys.argv) != 2:
        print("usage: check_version_json.py FILE", file=sys.stderr)
        return 2
    raw = open(sys.argv[1], "rb").read()
    if len(raw) > MAX_JSON_BYTES:
        print("version.json is larger than the app's %d byte limit" % MAX_JSON_BYTES, file=sys.stderr)
        return 1
    try:
        doc = json.loads(raw.decode("utf-8"))
    except Exception as e:
        print("not valid JSON: %s" % e, file=sys.stderr)
        return 1
    bad = check(doc)
    if bad:
        print("the app cannot read this version.json:", file=sys.stderr)
        for b in bad:
            print("  - " + b, file=sys.stderr)
        return 1
    patches = doc.get("patches") or []
    print("version.json OK for the app: versionCode=%s patches=%d%s" % (
        doc.get("versionCode"), len(patches),
        "".join(" [from %s]" % p.get("fromVersionCode") for p in patches)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
