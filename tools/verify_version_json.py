#!/usr/bin/env python3
"""يتأكد إن المانيفست اللايف اللي التطبيق بيقراه مطابق للـAPK اللي اترفع.

    tools/verify_version_json.py --url https://github.com/OWNER/REPO/releases/latest/download/version.json \
        --apk app.apk --version-code 513

بيقارن: versionCode · sha256 · size · apkUrl على github.com.
أي اختلاف → exit 8، لأن التطبيق ساعتها هيرمي «الملف مش مطابق» أو مش هيلاقي المانيفست أصلًا.
"""
import argparse
import hashlib
import json
import os
import sys
import urllib.request


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", required=True)
    ap.add_argument("--apk", required=True)
    ap.add_argument("--version-code", required=True)
    a = ap.parse_args()

    req = urllib.request.Request(a.url, headers={"User-Agent": "wird-publish/1"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            code = r.getcode()
            body = r.read()
    except Exception as e:
        print("::error::المانيفست %s مش بيرد: %s" % (a.url, e))
        return 8
    if code != 200:
        print("::error::المانيفست %s بيرجّع %s" % (a.url, code))
        return 8

    try:
        doc = json.loads(body.decode("utf-8"))
    except Exception as e:
        print("::error::المانيفست مش JSON صالح: %s" % e)
        return 8

    want_sha = sha256_of(a.apk)
    want_size = os.path.getsize(a.apk)
    bad = []
    if str(doc.get("versionCode")) != str(a.version_code):
        bad.append("versionCode=%s مش %s" % (doc.get("versionCode"), a.version_code))
    if str(doc.get("sha256", "")).lower() != want_sha:
        bad.append("sha256=%s مش %s" % (str(doc.get("sha256"))[:16], want_sha[:16]))
    if str(doc.get("size")) != str(want_size):
        bad.append("size=%s مش %s" % (doc.get("size"), want_size))
    if not str(doc.get("apkUrl", "")).startswith("https://github.com/"):
        bad.append("apkUrl مش على github.com")
    if bad:
        print("::error::المانيفست اللايف غلط: " + " · ".join(bad))
        return 8
    print("   المانيفست اللايف مطابق: vc=%s size=%s sha=%s" % (a.version_code, want_size, want_sha[:16]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
