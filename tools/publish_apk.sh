#!/usr/bin/env bash
# publish_apk.sh — النشر الوحيد المسموح: الحارس + إثبات التستات، والرفع بعده.
#
# الاستخدام:
#   TESTS_RC=0 TESTS_CMD="./gradlew test" tools/publish_apk.sh <ملف.apk> <tag> [owner/repo]
#
# ممنوع النشر من غير:
#   TESTS_RC=0   → كود خروج آخر أمر تستات في البناء
#   TESTS_CMD    → الأمر اللي اتشغّل
# لو أي واحد ناقص أو TESTS_RC مش صفر: مفيش رفع خالص.
set -euo pipefail

APK="${1:?استخدام: TESTS_RC=0 TESTS_CMD=\"...\" publish_apk.sh <apk> <tag> [owner/repo]}"
TAG="${2:?tag مطلوب}"
REPO="${3:-${GITHUB_REPOSITORY:-}}"
REGISTRY_URL="${REGISTRY_URL:-https://raw.githubusercontent.com/AbdoAlaa2025/release-registry/main/signing-fingerprints.json}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[ -f "$APK" ] || { echo "مفيش ملف: $APK" >&2; exit 2; }
[ -n "$REPO" ] || { echo "حدد الريبو: owner/repo" >&2; exit 2; }

: "${TESTS_RC:?لازم تحدد TESTS_RC (كود خروج التستات) — النشر من غير إثبات تستات ممنوع}"
: "${TESTS_CMD:?لازم تحدد TESTS_CMD (أمر التستات اللي اتشغّل)}"
if [ "$TESTS_RC" != "0" ]; then
  echo "مرفوض: التستات فشلت (TESTS_RC=$TESTS_RC) — مفيش نشر." >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "— بنجيب السجل المركزي"
curl -fsSL "$REGISTRY_URL" -o "$tmp/fp.json"

echo "— فحص التوقيع والحزمة قبل أي رفع"
python3 "$HERE/signing_guard.py" --apk "$APK" --registry "$tmp/fp.json"

echo "— بنكتب إثبات التستات"
APK_SHA="$(sha256sum "$APK" | cut -d' ' -f1)"
python3 - "$tmp/proof.json" "$APK_SHA" <<'PY'
import json, os, sys, datetime
out, sha = sys.argv[1], sys.argv[2]
json.dump({
    "tests_rc": int(os.environ["TESTS_RC"]),
    "tests_cmd": os.environ["TESTS_CMD"],
    "apk_sha256": sha,
    "apk": os.path.basename(os.environ.get("APK_PATH", "")),
    "ran_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "by": os.environ.get("GITHUB_ACTOR", "agent"),
}, open(out, "w"), ensure_ascii=False, indent=1)
PY
cat "$tmp/proof.json"

echo "— الحارس والتستات عدّوا، الرفع مسموح"
if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$TAG" --repo "$REPO" --title "$TAG" --notes "release $TAG"
fi
gh release upload "$TAG" "$APK" "$tmp/proof.json" --repo "$REPO" --clobber
gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[] | "  \(.name)  \(.size) bytes"'
echo "تم الرفع: $TAG"
