#!/usr/bin/env bash
# publish_apk.sh — النشر الوحيد المسموح: الحارس الأول، والرفع بعده.
#
# الاستخدام:
#   tools/publish_apk.sh <ملف.apk> <tag> [owner/repo]
#
# لو الحارس رفض (حزمة مش مسجّلة · ختم مختلف · debug · debuggable · testOnly · مفيش توقيع)
# السكربت بيخرج بكود 1 و**مفيش أي رفع بيحصل**.
set -euo pipefail

APK="${1:?استخدام: publish_apk.sh <apk> <tag> [owner/repo]}"
TAG="${2:?tag مطلوب}"
REPO="${3:-${GITHUB_REPOSITORY:-}}"
REGISTRY_URL="${REGISTRY_URL:-https://raw.githubusercontent.com/AbdoAlaa2025/release-registry/main/signing-fingerprints.json}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[ -f "$APK" ] || { echo "مفيش ملف: $APK" >&2; exit 2; }
[ -n "$REPO" ] || { echo "حدد الريبو: owner/repo" >&2; exit 2; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "— بنجيب السجل المركزي"
curl -fsSL "$REGISTRY_URL" -o "$tmp/fp.json"

echo "— فحص التوقيع قبل أي رفع"
python3 "$HERE/signing_guard.py" --apk "$APK" --registry "$tmp/fp.json"

echo "— الحارس عدّى، الرفع مسموح"
if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$TAG" --repo "$REPO" --title "$TAG" --notes "release $TAG"
fi
gh release upload "$TAG" "$APK" --repo "$REPO" --clobber
gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[] | "  \(.name)  \(.size) bytes"'
echo "تم الرفع: $TAG"
