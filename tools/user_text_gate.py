#!/usr/bin/env python3
"""user_text_gate.py — مراجعة النص اللي المستخدم هيشوفه قبل النشر.

بيطبع وصف الإصدار (notes) + سطر «الجديد في النسخة» اللي جوه التطبيق
(Changelog.kt للـversionCode الحالي)، وبعدين يطلب تأكيد إن حد قراه.

  python3 tools/user_text_gate.py --notes docs/CHANGELOG_PENDING_AR.md
  USER_TEXT_ACK=1 python3 tools/user_text_gate.py --notes docs/CHANGELOG_PENDING_AR.md

من غير USER_TEXT_ACK=1 السكربت بيخرج بكود 2، فالنشر بيقف لحد ما النص يتقري.
"""
import argparse, os, re, sys

def read(path):
    try:
        return open(path, encoding='utf-8').read()
    except OSError:
        return None

def version_code(gradle_path):
    text = read(gradle_path)
    if not text:
        return None
    m = re.search(r'versionCode\s*=\s*(\d+)', text)
    return m.group(1) if m else None

def changelog_entry(path, code):
    text = read(path)
    if not text:
        return None
    if code:
        m = re.search(r'Entry\(\s*%s\s*,\s*listOf\((.*?)\)\)\s*,' % code, text, re.S)
        if m:
            return re.findall(r'"((?:[^"\\]|\\.)*)"', m.group(1))
    m = re.search(r'Entry\(\s*(\d+)\s*,\s*listOf\((.*?)\)\)\s*,', text, re.S)
    if not m:
        return None
    return re.findall(r'"((?:[^"\\]|\\.)*)"', m.group(2))

CHANGELOG_REL = 'app/src/main/java/com/aladdinadv/wird/ui/screens/Changelog.kt'
GRADLE_REL = 'app/build.gradle.kts'


def find_app_file(rel, explicit):
    """Locate the app checkout: explicit path, APP_ROOT, cwd, or a sibling checkout."""
    import glob
    if explicit and os.path.isfile(explicit):
        return explicit
    env = os.environ.get('APP_ROOT')
    if env and os.path.isfile(os.path.join(env, rel)):
        return os.path.join(env, rel)
    if os.path.isfile(rel):
        return rel
    for pattern in ('*/' + rel, '../*/' + rel, '../' + rel):
        hits = glob.glob(pattern)
        if hits:
            return hits[0]
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--notes', required=True)
    ap.add_argument('--changelog', default=None)
    ap.add_argument('--gradle', default=None)
    a = ap.parse_args()
    a.changelog = find_app_file(CHANGELOG_REL, a.changelog)
    a.gradle = find_app_file(GRADLE_REL, a.gradle)

    print('==== النص النهائي اللي المستخدم هيشوفه ====', flush=True)
    notes = read(a.notes)
    print('— وصف الإصدار (%s):' % a.notes)
    print(notes.strip() if notes else '(مفيش ملف)', flush=True)

    code = version_code(a.gradle) if a.gradle else None
    items = changelog_entry(a.changelog, code) if a.changelog else None
    print('— «الجديد في %s» جوه التطبيق:' % (code or '؟'))
    if items:
        for it in items:
            print('  • ' + it)
    else:
        print('  (مالقيتش ملف Changelog.kt — مرّر --changelog أو APP_ROOT لمسار التطبيق)')
    print('==========================================', flush=True)

    if os.environ.get('USER_TEXT_ACK') != '1':
        print('::error::النص فوق لازم يتقري ويتظبط قبل النشر — شغّل تاني بـUSER_TEXT_ACK=1 بعد المراجعة.', file=sys.stderr)
        return 2
    print('النص اتراجع (USER_TEXT_ACK=1).', flush=True)
    return 0

if __name__ == '__main__':
    sys.exit(main())
