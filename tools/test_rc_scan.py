#!/usr/bin/env python3
"""test_rc_scan.py — بيمسك النمط اللي بيخلي البوابة كذبة:

أمر تستات بيشتغل، كود الخروج بيتطبع بـsay/echo، والسكربت بيكمّل عادي —
من غير set -e ولا exit. الرقم في اللوج بيقول الحقيقة والسكربت بيكمّل.

الاستخدام: python3 tools/test_rc_scan.py [--root .]
خروج 1 لو لقى حاجة.
"""
import sys, os, re

TEST_CMD = re.compile(
    r'\b(?:\./)?gradlew?\b[^\n|;&]*\b(?:test|check|connectedAndroidTest|testReleaseUnitTest|testDebugUnitTest)\b'
    r'|\bflutter\s+test\b|\bnpm\s+(?:run\s+)?test\b|\byarn\s+test\b|\bpnpm\s+test\b'
    r'|\bpytest\b|\bpython3?\s+-m\s+(?:pytest|unittest)\b|\bgo\s+test\b|\bcargo\s+test\b'
    r'|\bdotnet\s+test\b|\bxcodebuild\b[^\n]*\btest\b|\bmvn\b[^\n]*\b(?:test|verify)\b')
RC_ECHO = re.compile(r'\b(?:say|echo|printf|step)\b[^\n]*\$\?')
SET_E = re.compile(r'^\s*set\s+(?:-[A-Za-z]*e[A-Za-z]*\b|-[A-Za-z]*o\s+errexit\b)')

def scan_file(path):
    try:
        lines = open(path, encoding='utf-8', errors='replace').read().splitlines()
    except Exception:
        return []
    head = lines[:40]
    set_e = any(SET_E.search(l) for l in head)
    findings = []
    for i, line in enumerate(lines):
        s = line.strip()
        if not s or s.startswith('#'):
            continue
        if not TEST_CMD.search(line):
            continue
        if '|| exit' in line or '|| return' in line or '|| {' in line or '&& exit' in line:
            continue
        if set_e:
            continue
        window = lines[i:i + 4]
        echoed = [w.strip() for w in window if RC_ECHO.search(w)]
        findings.append({
            'line': i + 1,
            'code': s[:140],
            'why': ('كود الخروج بيتطبع والسكربت بيكمّل' if echoed
                    else 'أمر تستات من غير set -e ومن غير || exit'),
            'echo': echoed[0][:100] if echoed else '',
        })
    return findings

def main():
    root = '.'
    args = sys.argv[1:]
    if '--root' in args:
        root = args[args.index('--root') + 1]
    bad = []
    scanned = 0
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in ('.git', 'build', 'node_modules', '.gradle', 'dist')]
        for fn in filenames:
            if not fn.endswith(('.sh', '.bash')):
                continue
            p = os.path.join(dirpath, fn)
            scanned += 1
            for f in scan_file(p):
                bad.append((p, f))
    for p, f in bad:
        print('::error file=%s,line=%d::%s | %s' % (p, f['line'], f['why'], f['code']))
    print('اتفحص %d سكربت — %d مشكلة' % (scanned, len(bad)))
    if bad:
        print('\nالقاعدة: أمر التستات لازم يوقف البناء لو فشل. حط set -euo pipefail في أول السكربت،')
        print('أو خُد الكود: rc=$?; [ "$rc" -eq 0 ] || exit 1. الطبع لوحده مش فشل.')
        return 1
    return 0

if __name__ == '__main__':
    sys.exit(main())
