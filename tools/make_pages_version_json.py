#!/usr/bin/env python3
"""يبني ملف الفيد اللي صفحة التحميل بتقراه (wird-download.pages.dev/version.json) من version.json الإصدار.

الصفحة بتقرا شكل مختلف شوية عن فيد جيتهاب (version/build/apk_url/…)، والملف ده لازم يتحدّث مع كل إصدار،
وإلا الصفحة تفضل بتعلن نسخة قديمة واللي بيدوس تحديث ياخد القديمة.
"""
import argparse, json

ap = argparse.ArgumentParser()
ap.add_argument("--release-version-json", required=True)
ap.add_argument("--published-at", default="")
ap.add_argument("--out", required=True)
a = ap.parse_args()
v = json.load(open(a.release_version_json, encoding="utf-8"))
out = {
    "version": v["versionName"],
    "build": str(v["versionCode"]),
    "apk_url": v["apkUrl"],
    "page_url": "",
    "size_mb": max(1, round(v["size"] / 1048576)),
    "sha256": v["sha256"],
    "versionCode": v["versionCode"],
    "versionName": v["versionName"],
    "apkUrl": v["apkUrl"],
    "apk": v["apkUrl"],
    "size": v["size"],
    "publishedAt": a.published_at,
    "notes_ar": v.get("notes_ar", ""),
    "patches": v.get("patches", []),
}
json.dump(out, open(a.out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
print("pages feed:", out["version"], out["build"], out["sha256"][:12])
