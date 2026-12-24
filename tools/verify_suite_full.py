#!/usr/bin/env python3
"""verify_suite_full.py — بوابة «الرن الكامل».

السبب: رن مخصص (18 كلاس / 82 تست) عدّى بوابة النشر وهو مش السويت الكامل،
فكلاس بره القايمة ممكن يكون مكسور ومحدش شايفه. البوابة دي بترفض أي إثبات
مش من رن كامل، وبتطبع الرقم في اللوج.

  python3 tools/verify_suite_full.py --log-url URL [--count N] [--min-tests N] [--log-file PATH]

خروج 0 = رن كامل ومقبول · 9 = مرفوض (والسبب على stderr).
"""
import argparse
import re
import sys
import urllib.request

# أي علامة من دول معناها رن مخصص. القديمة (قبل العلامة الجديدة) بتتقرا كمان.
TARGETED = re.compile(r'SUITE:\s*TARGETED|tests only:\s*\S', re.I)
FULL = re.compile(r'SUITE:\s*FULL', re.I)
COUNT = re.compile(r'(\d+)\s+tests completed,\s*(\d+)\s+failed')
PASS = re.compile(r'TESTS:\s*PASS\s*\((\d+)\s+tests?\)')
# How much of the suite the run actually touched. A green count that skipped 82 classes looked exactly
# like a green count that covered everything, so the log now states both and the gate compares them.
CLASSES = re.compile(r'CLASSES:\s*(\d+)\s+of\s+(\d+)\s+ran')
# Named classes that produced no result at all: the set comparison the run prints when it finds any.
MISSING = re.compile(r'^MISSING:\s*(.+)$', re.M)


def fetch(url):
    req = urllib.request.Request(url, headers={'User-Agent': 'suite-gate'})
    return urllib.request.urlopen(req, timeout=90).read().decode('utf-8', 'replace')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--log-url')
    ap.add_argument('--log-file')
    ap.add_argument('--count', type=int, default=0, help='عدد التستات اللي الحارس قراه من اللوج')
    ap.add_argument('--min-tests', type=int, default=0, help='أقل عدد تستات مقبول لرن كامل')
    a = ap.parse_args()

    if a.log_file:
        text = open(a.log_file, encoding='utf-8', errors='replace').read()
    elif a.log_url:
        text = fetch(a.log_url)
    else:
        print('لازم --log-url أو --log-file', file=sys.stderr)
        return 2

    if TARGETED.search(text):
        print('مرفوض: اللوج بيقول إن الرن مخصص (tests only / SUITE: TARGETED) — '
              'ده مش إثبات للسويت الكامل.', file=sys.stderr)
        return 9

    if not FULL.search(text):
        print('مرفوض: اللوج مش فيه سطر SUITE: FULL — يعني الرن ده مش مثبت إنه السويت الكامل. '
              'شغّل الرن من غير ONLY.', file=sys.stderr)
        return 9

    n = a.count
    if n <= 0:
        m = PASS.search(text) or COUNT.search(text)
        n = int(m.group(1)) if m else 0
    if n <= 0:
        print('مرفوض: مقدرتش أقرا عدد التستات من اللوج.', file=sys.stderr)
        return 9

    if a.min_tests and n < a.min_tests:
        print('مرفوض: الرن فيه %d تست والحد الأدنى للسويت الكامل %d — ده رن مخصص مستخبي.' % (n, a.min_tests),
              file=sys.stderr)
        return 9

    m = CLASSES.search(text)
    if not m:
        print('مرفوض: اللوج مش فيه سطر CLASSES: كم كلاس اشتغل من كام — مش مثبت إن الرن غطى السويت كله.', file=sys.stderr)
        return 9
    ran, expected = int(m.group(1)), int(m.group(2))
    if expected <= 0:
        print('مرفوض: عدد كلاسات السويت في اللوج صفر.', file=sys.stderr)
        return 9
    if ran != expected:
        print('مرفوض: %d كلاس اشتغل من %d في السويت — الرن غطى جزء منه بس.' % (ran, expected), file=sys.stderr)
        return 9
    miss = MISSING.search(text)
    if miss:
        print('مرفوض: كلاسات في الشجرة ما اشتغلتش: %s' % miss.group(1).strip(), file=sys.stderr)
        return 9

    print('SUITE: FULL · %d tests · %d/%d classes' % (n, ran, expected))
    return 0


if __name__ == '__main__':
    sys.exit(main())
