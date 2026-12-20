#!/usr/bin/env python3
"""يبني version.json من الـAPK نفسه: الكود والاسم من aapt2، والبصمة والحجم من الملف.

    tools/make_version_json.py --apk FILE --tag TAG --repo owner/repo [--notes "نص عربي"] [--patches-file f.json]

المخرَج على stdout. مسار التحميل لازم يكون على github.com عشان التطبيق يقبله.
"""
import argparse, hashlib, json, os, shutil, subprocess, sys


def find_aapt2():
    for c in (os.environ.get("AAPT2"), "aapt2", "aapt", "/tmp/bt/android-15/aapt2"):
        if c and (os.path.sep in c):
            if os.path.isfile(c) and os.access(c, os.X_OK):
                return c
        elif c and shutil.which(c):
            return shutil.which(c)
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apk", required=True)
    ap.add_argument("--tag", required=True)
    ap.add_argument("--repo", required=True)
    ap.add_argument("--notes", default="تحديث جديد من وِرد.")
    ap.add_argument("--patches-file", default="")
    a = ap.parse_args()

    aapt2 = find_aapt2()
    if not aapt2:
        sys.exit("مفيش aapt2 — لازم نقرا versionCode و versionName من الـAPK نفسه")
    out = subprocess.run([aapt2, "dump", "badging", a.apk], capture_output=True, text=True).stdout
    first = out.splitlines()[0] if out else ""
    if "versionCode='" not in first or "versionName='" not in first:
        sys.exit("مقدرتش أقرا badging من الـAPK: %s" % first[:200])
    code = int(first.split("versionCode='")[1].split("'")[0])
    name = first.split("versionName='")[1].split("'")[0]

    h = hashlib.sha256()
    with open(a.apk, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)

    patches = []
    if a.patches_file and os.path.isfile(a.patches_file):
        patches = json.load(open(a.patches_file, encoding="utf-8"))

    doc = {
        "versionCode": code,
        "versionName": name,
        "apkUrl": "https://github.com/%s/releases/download/%s/%s" % (a.repo, a.tag, os.path.basename(a.apk)),
        "sha256": h.hexdigest(),
        "size": os.path.getsize(a.apk),
        "notes_ar": a.notes,
        "patches": patches,
    }
    print(json.dumps(doc, ensure_ascii=False))


if __name__ == "__main__":
    main()
