#!/usr/bin/env bash
# بوابة المحاكي: مفيش نشر من غير إثبات emu-smoke على نفس الـAPK بالظبط.
# الإثبات بيجي من الـworkflow (artifact اسمه emu-proof.json) وبينزل في site/emu-proof.json.
# الشرط: الحالة PASS + نفس البصمة + نفس رقم النسخة + مش أقدم من ٧ أيام.
set -euo pipefail
APK="${1:?usage: emu_gate.sh <apk> <version> <vc>}"
VERSION="${2:?}"
VC="${3:?}"
PROOF="${EMU_PROOF:-site/emu-proof.json}"

[ -f "$APK" ] || { echo "!! مفيش APK: $APK"; exit 17; }
SHA="$(sha256sum "$APK" | cut -d' ' -f1)"

if [ ! -f "$PROOF" ]; then
  echo "!! مفيش إثبات emu-smoke ($PROOF)"
  echo "   الـAPK: $APK · البصمة: $SHA · النسخة: $VERSION (vc$VC)"
  exit 17
fi

python3 - "$PROOF" "$SHA" "$VERSION" "$VC" <<'PY'
import io, json, re, sys, datetime
proof_path, sha, version, vc = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
try:
    p = json.load(io.open(proof_path, encoding='utf-8'))
except Exception as e:
    print('!! الإثبات مش JSON سليم: %s' % e); sys.exit(17)
problems = []
if p.get('status') != 'PASS':
    problems.append('الحالة %r مش PASS' % p.get('status'))
if p.get('apk_sha256') != sha:
    problems.append('البصمة في الإثبات %r مش بصمة الـAPK %r' % (p.get('apk_sha256'), sha))
# 535: الـworkflow بيكتب النسخة بالشكل اللي اتبعتله (تاج كامل زي v0.47.84-vc534)، والنشر بيسأل
# بالنسخة لوحدها (0.47.84). الاتنين نفس الحاجة — بنطبّع الشكل قبل المقارنة، ورقم النسخة بيتفحص لوحده تحت.
def norm(v):
    v = str(v or '').strip()
    v = re.sub(r'^v', '', v)
    v = re.sub(r'-vc\d+$', '', v)
    return v
if norm(p.get('version')) != norm(version):
    problems.append('النسخة في الإثبات %r مش %r' % (p.get('version'), version))
if str(p.get('versionCode', '')) not in ('', vc):
    problems.append('رقم النسخة في الإثبات %r مش %r' % (p.get('versionCode'), vc))
stamp = p.get('verified_at') or ''
try:
    when = datetime.datetime.fromisoformat(stamp.replace('Z', '+00:00'))
    age = datetime.datetime.now(datetime.timezone.utc) - when
    if age.total_seconds() > 7 * 86400:
        problems.append('الإثبات أقدم من ٧ أيام (%s)' % stamp)
except Exception:
    problems.append('تاريخ الإثبات مش مقروء: %r' % stamp)
if problems:
    print('!! إثبات emu-smoke مش صالح:')
    for x in problems:
        print('   - ' + x)
    sys.exit(17)
print('   emu-smoke: PASS · %s · %s لون · %s نص · مقدمة %s · %s'
      % (p.get('package', '?'), p.get('colors', '?'), p.get('texts', '?'),
         p.get('foreground', '?'), p.get('verified_at', '?')))
PY
