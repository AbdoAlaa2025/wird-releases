#!/usr/bin/env bash
# publish_apk.sh — مسار النشر الوحيد المسموح.
#
#   tools/publish_apk.sh <ملف.apk> <tag> [owner/repo]
#
# الإثبات مايتكتبش بالإيد:
#  · run_id + commit_sha + workflow_name بيتجيبوا من GitHub للكوميت الحالي.
#  · عدد التستات بيتقرا من لوج الـrun نفسه، والحارس بيعيد قراءته ويتأكد إنه هو.
#  · البناء محلي، فالإثبات بيقول local_build: true والسبب مكتوب (وضع run-only).
#  · بصمة الـAPK في الإثبات = بصمة الملف المرفوع.
#  · فحص test_rc_scan لازم يعدي قبل أي رفع.
# وبعد الرفع: الإصدار لازم يبقى منشور مش draft، والملف لازم ينزل فعلًا.
set -euo pipefail

APK="${1:?استخدام: tools/publish_apk.sh <apk> <tag> [owner/repo]}"
TAG="${2:?tag مطلوب}"
REPO="${3:-${GITHUB_REPOSITORY:-}}"
REGISTRY_URL="${REGISTRY_URL:-https://raw.githubusercontent.com/AbdoAlaa2025/release-registry/main/signing-fingerprints.json}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${GH_TOKEN:=${GITHUB_TOKEN:-}}"
export GH_TOKEN GITHUB_TOKEN

[ -f "$APK" ] || { echo "مفيش ملف: $APK" >&2; exit 2; }
[ -n "$REPO" ] || { echo "حدد الريبو: owner/repo" >&2; exit 2; }
command -v gh >/dev/null || { echo "gh مش موجود — مش قادر أتأكد من الـrun" >&2; exit 2; }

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

APK_SHA256="$(sha256sum "$APK" | cut -d' ' -f1)"; export APK_SHA256
SHA="$(git rev-parse HEAD 2>/dev/null || true)"
[ -n "$SHA" ] || { echo "مش جوه ريبو git — مفيش كوميت أربطه بالإثبات" >&2; exit 1; }
if [ -n "$(git status --porcelain 2>/dev/null | grep -v '^??' || true)" ]; then
  echo "::warning::في تعديلات مش متكومتة — الإثبات هيبقى على الكوميت $SHA"
fi

echo "— بدوّر على run ناجح على الكوميت $SHA"
RUN_JSON="$(gh api "repos/$REPO/actions/runs?head_sha=$SHA&per_page=50")"
RUN_ID="$(printf '%s' "$RUN_JSON" | python3 - "$HAS_TESTS" "$REPO" <<'PY'
import json,sys,subprocess
has=sys.argv[1]; repo=sys.argv[2]
runs=[r for r in json.load(sys.stdin).get("workflow_runs",[]) if r.get("conclusion")=="success"]
pat=("build","assemble","smoke","emulator","محاكي","تثبيت") if has=="false" else ("test",)
for r in runs:
    j=json.loads(subprocess.run(["gh","api",f"repos/{repo}/actions/runs/{r['id']}/jobs?per_page=100"],
                                capture_output=True,text=True).stdout or "{}")
    steps=[s.get("name","") for job in j.get("jobs",[]) for s in (job.get("steps") or []) if s.get("conclusion")=="success"]
    if any(any(k in s.lower() for k in pat) for s in steps):
        print(f"{r['id']}\t{r['name']}\t{r['head_sha']}"); break
PY
)"
if [ -z "$RUN_ID" ]; then
  echo "::error::مفيش run ناجح على الكوميت $SHA فيه خطوة $([ "$HAS_TESTS" = false ] && echo 'بناء/محاكي' || echo 'تستات') — النشر مرفوض." >&2
  exit 1
fi
IFS=$'\t' read -r RID RWNAME RSHA <<<"$RUN_ID"
echo "   run $RID ($RWNAME) على $RSHA"

TESTS_COUNT="$(python3 "$HERE/signing_guard.py" --apk "$APK" --registry "$tmp/fp.json" \
               --repo "$REPO" --run-id "$RID" --print-tests-count 2>/dev/null || echo 0)"
echo "   عدد التستات من اللوج: $TESTS_COUNT"

TESTS_CMD="${TESTS_CMD:-}"
BUILD_CMD="${BUILD_CMD:-}"
[ -n "$TESTS_CMD" ] || { echo "حدد TESTS_CMD (أمر التستات اللي اتشغّل، بنفس نسخة البناء Release/Debug)" >&2; exit 2; }
[ -n "$BUILD_CMD" ] || { echo "حدد BUILD_CMD (أمر البناء اللي انتج الـAPK، بنفس النسخة)" >&2; exit 2; }

python3 - "$tmp/proof.json" "$RID" "$RSHA" "$REPO" "$RWNAME" "$HAS_TESTS" "$TESTS_COUNT" "$TESTS_CMD" "$BUILD_CMD" <<'PY'
import json,sys,datetime,os
out,rid,sha,repo,wf,has,count,tcmd,bcmd=sys.argv[1:10]
json.dump({"run_id":int(rid),"commit_sha":sha,"repo":repo,"workflow_name":wf,
           "local_build":True,"local_build_reason":"no CI minutes / builds run locally",
           "has_tests":has=="true","tests_count":int(count),
           "tests_cmd":tcmd,"build_cmd":bcmd,
           "apk_sha256":os.environ.get("APK_SHA256",""),
           "ran_at":datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")},
          open(out,"w"),ensure_ascii=False,indent=1)
PY
cat "$tmp/proof.json"

echo "— الحارس بيتأكد من الإثبات من GitHub ومن اللوج"
python3 "$HERE/signing_guard.py" --apk "$APK" --registry "$tmp/fp.json" \
        --proof "$tmp/proof.json" --repo "$REPO" --require-proof

echo "— الرفع"
if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$TAG" --repo "$REPO" --title "$TAG" --notes "release $TAG"
fi
gh release upload "$TAG" "$APK" "$tmp/proof.json" --repo "$REPO" --clobber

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
CL="$(curl -sS -L -I -H "Authorization: token ${GH_TOKEN}" -H "Accept: application/octet-stream" "$URL" 2>/dev/null | tr -d '\r' | awk 'tolower($1)=="content-length:"{v=$2} END{print v}')"
if [ -n "$CL" ] && [ "$CL" != "$LOCAL_SIZE" ]; then
  echo "::error::content-length من لينك التحميل ($CL) مش حجم الملف ($LOCAL_SIZE)" >&2; exit 1
fi
echo "   التحميل شغال: $API_SIZE بايت (content-length=${CL:-غير متاح})"

gh release view "$TAG" --repo "$REPO" --json isDraft,assets --jq '"isDraft=\(.isDraft)", (.assets[] | "  \(.name)  \(.size) bytes")'
echo "تم الرفع والنشر: $TAG"
