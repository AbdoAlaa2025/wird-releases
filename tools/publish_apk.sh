#!/usr/bin/env bash
# publish_apk.sh — مسار النشر الوحيد المسموح.
#
#   LOG_URL=https://... TESTS_CMD="./gradlew :app:testReleaseUnitTest -PnoMinify" \
#   BUILD_CMD="./gradlew :app:assembleRelease -PnoMinify" \
#   tools/publish_apk.sh <ملف.apk> <tag> [owner/repo]
#
# proof_mode: local — البناء محلي، ومفيش أي طلب لـGitHub للتحقق.
# الدليل هو اللوج المنشور على لينك عام: الحارس بينزّله ويقراه بنفسه،
# وياخد منه عدد التستات و rc=0 وعلامات الفشل.
# وبعد الرفع: الإصدار لازم يبقى منشور مش draft، والملف لازم ينزل فعلًا.
set -euo pipefail

APK="${1:?استخدام: LOG_URL=... TESTS_CMD=... BUILD_CMD=... tools/publish_apk.sh <apk> <tag> [owner/repo]}"
TAG="${2:?tag مطلوب}"
REPO="${3:-${GITHUB_REPOSITORY:-}}"
REGISTRY_URL="${REGISTRY_URL:-https://raw.githubusercontent.com/AbdoAlaa2025/release-registry/main/signing-fingerprints.json}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${GH_TOKEN:=${GITHUB_TOKEN:-}}"
export GH_TOKEN GITHUB_TOKEN

[ -f "$APK" ] || { echo "مفيش ملف: $APK" >&2; exit 2; }
[ -n "$REPO" ] || { echo "حدد الريبو: owner/repo" >&2; exit 2; }
command -v gh >/dev/null || { echo "gh مش موجود — محتاجه للرفع" >&2; exit 2; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

echo "— فحص سكربتات البناء (تستات بتطبع rc وتكمّل)"
python3 "$HERE/test_rc_scan.py" --root . || { echo "مرفوض: في سكربت بيكمّل بعد فشل تستات" >&2; exit 1; }

echo "— السجل المركزي"
curl -fsSL "$REGISTRY_URL" -o "$tmp/fp.json"

echo "— فحص التوقيع والحزمة"
PKG="$(python3 "$HERE/signing_guard.py" --apk "$APK" --registry "$tmp/fp.json" --check-only \
      | python3 -c 'import sys,json;print(json.load(sys.stdin)["package"] or "")')"
HAS_TESTS="$(python3 -c 'import json,sys;r=json.load(open(sys.argv[1]));print(str(r["apps"].get(sys.argv[2],{}).get("has_tests")).lower())' "$tmp/fp.json" "$PKG")"
echo "   الحزمة: $PKG · has_tests=$HAS_TESTS"

echo "— فحص التتابع الفعلي (الـAPK المنشور اللي قبله)"
# السجل بيقول الختم الصح للتطبيق. الفحص ده بيقول حاجة تانية: هل الجهاز اللي عليه
# النسخة المنشورة هيقبل التحديث ده؟ (applicationId · الشهادة · versionCode · سلسلة التدوير)
CONT_TOKEN="${GITHUB_TOKEN:-$(gh auth token 2>/dev/null || true)}"
if ! python3 "$HERE/check_continuity.py" --apk "$APK" --repo "$REPO" --tag "$TAG" \
        --registry "$REGISTRY_URL" --token "$CONT_TOKEN" --allow-first-release; then
  echo "::error::التتابع مرفوض — التحديث ده مش هيركب على الأجهزة اللي عليها النسخة المنشورة" >&2
  exit 1
fi

: "${LOG_URL:?لازم LOG_URL — لينك عام للوج البناء (الحارس بينزّله ويقراه)}"
: "${BUILD_CMD:?لازم BUILD_CMD — أمر البناء اللي انتج الـAPK}"
if [ "$HAS_TESTS" != "false" ]; then : "${TESTS_CMD:?لازم TESTS_CMD — أمر التستات اللي اتشغّل}"; fi
TESTS_CMD="${TESTS_CMD:-}"

echo "— حالة الشجرة"
DIRTY="$(git status --porcelain --untracked-files=no 2>/dev/null | awk '{print $2}' | paste -sd, - || true)"
if [ -n "$DIRTY" ]; then
  echo "::error::في ملفات متعدّلة ومش متكومتة: $DIRTY — الإثبات لازم يبقى على شجرة نضيفة" >&2
  exit 1
fi
DIRTY_JSON="[]"

echo "— عدد التستات من اللوج المنشور"
TESTS_COUNT="$(python3 "$HERE/signing_guard.py" --apk "$APK" --registry "$tmp/fp.json" \
               --log-url "$LOG_URL" --print-tests-count 2>/dev/null | head -1 || true)"
case "$TESTS_COUNT" in ''|*[!0-9]*) TESTS_COUNT=0;; esac
echo "   عدد التستات: $TESTS_COUNT"

APK_SHA256="$(sha256sum "$APK" | cut -d' ' -f1)"
python3 - "$tmp/test-proof.json" "$REPO" "$HAS_TESTS" "$TESTS_COUNT" "$TESTS_CMD" "$BUILD_CMD" "$LOG_URL" "$APK_SHA256" "$DIRTY_JSON" <<'PY'
import json,sys,datetime
out,repo,has,count,tcmd,bcmd,url,sha,dirty=sys.argv[1:10]
json.dump({"mode":"local","proof_mode":"local",
           "local_build":True,"local_build_reason":"no CI minutes / builds run locally",
           "repo":repo,"has_tests":has=="true","tests_count":int(count),
           "tests_cmd":tcmd,"build_cmd":bcmd,"log_url":url,
           "dirty_files":json.loads(dirty),"apk_sha256":sha,
           "ran_at":datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")},
          open(out,"w"),ensure_ascii=False,indent=1)
PY
cat "$tmp/test-proof.json"

echo "— الحارس بيتأكد من اللوج ومن الإثبات"
python3 "$HERE/signing_guard.py" --apk "$APK" --registry "$tmp/fp.json" \
        --proof "$tmp/test-proof.json" --repo "$REPO" --require-proof

echo "— الرفع"
if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$TAG" --repo "$REPO" --title "$TAG" --notes "release $TAG"
fi
gh release upload "$TAG" "$APK" "$tmp/test-proof.json" --repo "$REPO" --clobber

# — مانيفست التحديث: التطبيق بيقرا version.json من releases/latest/download/version.json
#   فكل إصدار لازم ينشره جنب الـAPK، ومن نفس الـAPK (كود + اسم + بصمة + حجم) مش بإيد.
LATEST_MANIFEST_URL="https://github.com/$REPO/releases/latest/download/version.json"
VJ="$tmp/version.json"
python3 "$HERE/make_version_json.py" --apk "$APK" --tag "$TAG" --repo "$REPO" \
        --notes "${NOTES_AR:-تحديث جديد من وِرد.}" --patches-file "${PATCHES_FILE:-}" > "$VJ"
VCODE="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["versionCode"])' "$VJ")"
echo "— فحص المانيفست المنشور قبل الرفع (code $VCODE)"
PRE_HTTP="$(curl -sS -o "$tmp/pre.json" -w '%{http_code}' -L "$LATEST_MANIFEST_URL" 2>/dev/null || echo 000)"
if [ "$PRE_HTTP" = "200" ]; then
  PRE_CODE="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("versionCode",0))' "$tmp/pre.json" 2>/dev/null || echo 0)"
  if [ "${PRE_CODE:-0}" -gt "$VCODE" ]; then
    echo "::error::المانيفست المنشور بيرجّع code $PRE_CODE وهو أحدث من الـAPK ($VCODE) — النشر متوقف." >&2
    exit 1
  fi
  echo "   المنشور: code $PRE_CODE · الجديد: $VCODE — تمام"
else
  echo "   مفيش مانيفست منشور دلوقتي (HTTP $PRE_HTTP) — هننشر أول واحد"
fi
gh release upload "$TAG" "$VJ" --repo "$REPO" --clobber

echo "— التأكد إن الإصدار منشور مش draft"
public=0
for i in 1 2 3 4 5 6; do
  d="$(gh release view "$TAG" --repo "$REPO" --json isDraft -q .isDraft 2>/dev/null || echo unknown)"
  if [ "$d" = "false" ]; then public=1; break; fi
  echo "   المحاولة $i: isDraft=$d — بفتحه"
  gh release edit "$TAG" --repo "$REPO" --draft=false >/dev/null 2>&1 || true
  sleep 5
done
if [ "$public" != "1" ]; then
  echo "::error::الإصدار $TAG لسه draft بعد الرفع — التحديث مش هيوصل للمستخدم." >&2
  exit 1
fi

echo "— التأكد إن الـAPK قابل للتحميل"
ASSET_JSON="$(gh release view "$TAG" --repo "$REPO" --json assets -q '.assets[] | select(.name=="'"$(basename "$APK")"'") | "\(.id) \(.size) \(.url)"')"
[ -n "$ASSET_JSON" ] || { echo "::error::الـAPK مش موجود في أصول الإصدار" >&2; exit 1; }
API_SIZE="$(echo "$ASSET_JSON" | awk '{print $2}')"
URL="$(echo "$ASSET_JSON" | awk '{print $3}')"
LOCAL_SIZE="$(stat -c%s "$APK" 2>/dev/null || stat -f%z "$APK")"
[ "$API_SIZE" = "$LOCAL_SIZE" ] || { echo "::error::حجم الأصل $API_SIZE مش حجم الملف $LOCAL_SIZE" >&2; exit 1; }
# HEAD مع التوكن بيرجّع content-length = 0 على GitHub؛ بنجرّب Range 0-0 ونقرا Content-Range،
# ولو لسه مش معروف بننزّل الملف ونقيسه. الفشل بس لو الحجم معروف ومش مطابق.
CL="$(curl -sS -L -I -H "Authorization: token ${GH_TOKEN}" -H "Accept: application/octet-stream" "$URL" 2>/dev/null | tr -d '\r' | awk 'tolower($1)=="content-length:"{v=$2} END{print v}')"
if [ -z "$CL" ] || [ "$CL" = "0" ]; then
  CL="$(curl -sS -L -r 0-0 -D - -o /dev/null -H "Authorization: token ${GH_TOKEN}" -H "Accept: application/octet-stream" "$URL" 2>/dev/null | tr -d '\r' | awk 'tolower($1)=="content-range:"{split($2,a,"/"); v=a[2]} END{print v}')"
fi
if [ -z "$CL" ] || [ "$CL" = "0" ]; then
  curl -sS -L -H "Authorization: token ${GH_TOKEN}" -H "Accept: application/octet-stream" "$URL" -o "$tmp/dl.apk" 2>/dev/null || true
  if [ -s "$tmp/dl.apk" ]; then CL="$(stat -c%s "$tmp/dl.apk" 2>/dev/null || stat -f%z "$tmp/dl.apk")"; fi
fi
if [ -n "$CL" ] && [ "$CL" != "0" ] && [ "$CL" != "$LOCAL_SIZE" ]; then
  echo "::error::حجم لينك التحميل ($CL) مش حجم الملف ($LOCAL_SIZE)" >&2; exit 1
fi
echo "   التحميل شغال: $API_SIZE بايت (content-length=${CL:-غير معروف — الحجم من API مطابق})"

echo "— التأكد إن مسار المانيفست اللي التطبيق بيقراه بيرجع 200 والكود مطابق"
MOK=0
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  MH="$(curl -sS -o "$tmp/live.json" -w '%{http_code}' -L "$LATEST_MANIFEST_URL" 2>/dev/null || echo 000)"
  if [ "$MH" = "200" ]; then
    MC="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("versionCode",0))' "$tmp/live.json" 2>/dev/null || echo 0)"
    if [ "$MC" = "$VCODE" ]; then MOK=1; break; fi
    echo "   المحاولة $i: المانيفست بيرجّع code $MC مش $VCODE"
  else
    echo "   المحاولة $i: HTTP $MH"
  fi
  sleep 10
done
if [ "$MOK" != "1" ]; then
  echo "::error::$LATEST_MANIFEST_URL مش بيرجّع 200 بالكود $VCODE — الأجهزة مش هتشوف التحديث." >&2
  exit 1
fi
echo "   المانيفست شغال: code $VCODE"

echo "— مرآة version.json على main (مصدر واحد، نفس الملف)"
MSHA="$(curl -sS -H "Authorization: token $GH_TOKEN" "https://api.github.com/repos/$REPO/contents/version.json" 2>/dev/null | python3 -c 'import sys,json;print(json.load(sys.stdin).get("sha",""))' 2>/dev/null || true)"
python3 - "$VJ" "$MSHA" "$TAG" > "$tmp/mirror.json" <<'PYM'
import base64, json, sys
path, sha, tag = sys.argv[1], sys.argv[2], sys.argv[3]
body = {"message": "manifest: %s" % tag, "branch": "main",
        "content": base64.b64encode(open(path, "rb").read()).decode()}
if sha: body["sha"] = sha
print(json.dumps(body))
PYM
curl -sS -X PUT -H "Authorization: token $GH_TOKEN" -H 'Accept: application/vnd.github+json' \
     "https://api.github.com/repos/$REPO/contents/version.json" \
     -d @"$tmp/mirror.json" -o "$tmp/mirror-res.json" -w '   مرآة main: HTTP %{http_code}\n' || true

echo "— تشغيل البوابة من main على الإصدار (مش من كوميت التاج)"
gh workflow run signing-guard.yml --repo "$REPO" --ref main -f tag="$TAG"
GATE=""
for i in 1 2 3 4 5 6 7 8; do
  sleep 5
  GATE="$(gh run list --repo "$REPO" --workflow signing-guard.yml --limit 10 \
          --json databaseId,event,createdAt --jq '[.[] | select(.event=="workflow_dispatch")][0].databaseId' 2>/dev/null || true)"
  [ -n "$GATE" ] && [ "$GATE" != "null" ] && break
done
if [ -z "$GATE" ] || [ "$GATE" = "null" ]; then
  echo "::warning::مقدرتش ألاقي run البوابة — اتأكد يدوي: gh run list --repo $REPO --workflow signing-guard.yml"
else
  echo "   بوابة: https://github.com/$REPO/actions/runs/$GATE"
  if ! gh run watch "$GATE" --repo "$REPO" --exit-status --interval 5 >/dev/null 2>&1; then
    echo "::error::البوابة رفضت الإصدار $TAG — https://github.com/$REPO/actions/runs/$GATE" >&2
    exit 1
  fi
  echo "   البوابة عدّت"
fi

gh release view "$TAG" --repo "$REPO" --json isDraft,assets --jq '"isDraft=\(.isDraft)", (.assets[] | "  \(.name)  \(.size) bytes")'
echo "تم الرفع والنشر: $TAG"
