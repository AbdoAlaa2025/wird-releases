#!/usr/bin/env python3
"""بوابة وصف الإصدار: إصدار من غير سطر تغيير حقيقي مينفعش ينشر.

شاشة «الجديد في النسخة» جوه اللعبة بتقرا الوصف. 57 إصدار في يوم من غير وصف
معناه إن الشاشة فاضية عند اللاعب، مهما كان اللي اتصلح في الكود. البوابة دي
بتقف قبل الرفع، زي بوابة التستات بالظبط، وبتشتغل على نفسها الأول عشان تتأكد
إنها بترفض الحالة الغلط.

    python3 tools/notes_gate.py --self-test
    python3 tools/notes_gate.py --file docs/CHANGELOG_PENDING_AR.md --tag v0.10.60-vc118
"""
import argparse
import os
import re
import sys

ARABIC = re.compile(r"[\u0600-\u06FF]")
PLACEHOLDERS = ("مفيش حاجة معلّقة", "مفيش حاجة معلقة", "no notes", "tbd", "todo")


def problem(text, tag=""):
    """السبب اللي الوصف بسببه مش صالح، أو نص فاضي لو صالح."""
    body = (text or "").strip()
    if not body:
        return "الوصف فاضي"
    low = body.lower()
    for bad in PLACEHOLDERS:
        if bad in body:
            return "الوصف لسه placeholder: %s" % bad
    if tag and body.strip().lower() in ("release " + tag.lower(), tag.lower()):
        return "الوصف هو اسم التاج بس"
    if not body.startswith("#") and not body.startswith("-"):
        # ملف فيه سطر واحد بدون شرطة مقبول، لكن لازم يبقى جملة.
        pass
    bullets = [line for line in body.splitlines() if line.strip().startswith("-")]
    letters = len(ARABIC.findall(body))
    if letters < 40:
        return "الوصف فيه %d حرف عربي بس — محتاج سطر تغيير حقيقي" % letters
    if not bullets and len(body.splitlines()) > 3:
        return "مفيش ولا سطر تغيير (سطر بيبدأ بشرطة)"
    return ""


BAD = {
    "empty": "",
    "placeholder": "# سجل تحديثات لسه ما اتنشرتش\n\nمفيش حاجة معلّقة دلوقتي.\n",
    "tag_only": "release v0.10.60-vc118",
    "latin": "fix the download\nfix the install\n",
}


def self_test():
    ok = True
    for name, text in BAD.items():
        if not problem(text, "v0.10.60-vc118"):
            print("SELF-TEST FAIL: قبل الوصف الغلط: %s" % name)
            ok = False
    good = ("# سجل تحديثات لسه ما اتنشرتش\n\n"
            "زرار «ثبّت» بقى بيتنفّذ بدل ما الكارت يستنى للأبد.\n")
    if problem(good, "v0.10.60-vc118"):
        print("SELF-TEST FAIL: رفض الوصف الصح: %s" % problem(good, "v0.10.60-vc118"))
        ok = False
    if ok:
        print("SELF-TEST PASS: بترفض الفاضي والـplaceholder واسم التاج والإنجليزي، وبتقبل السطر العربي")
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--file", default="")
    ap.add_argument("--tag", default="")
    args = ap.parse_args()
    if args.self_test:
        return self_test()
    if not args.file:
        print("مرفوض: لازم --file لملف الوصف", file=sys.stderr)
        return 1
    if not os.path.isfile(args.file):
        print("مرفوض: ملف الوصف مش موجود: %s" % args.file, file=sys.stderr)
        return 1
    text = open(args.file, encoding="utf-8").read()
    why = problem(text, args.tag)
    if why:
        print("مرفوض: %s (%s)" % (why, args.file), file=sys.stderr)
        return 1
    print("   الوصف مقبول: %d حرف عربي · %d سطر" % (
        len(ARABIC.findall(text)), len([l for l in text.splitlines() if l.strip()])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
