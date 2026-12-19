#!/usr/bin/env bash
# publish_apk.sh — مسار النشر الوحيد المسموح.
#
#   tools/publish_apk.sh <ملف.apk> <tag> [owner/repo]
#
# إثبات التستات مايتكتبش بالإيد. السكربت بيجيب الـrun_id من GitHub نفسه:
# بيدوّر على run ناجح على كوميت الـHEAD، ويتأكد إنه شغّل خطوة تستات (أو بناء/محاكي
# لو التطبيق مسجّل في السجل إنه مالوش تستات)، وبعدها الحارس بيتأكد من نفس الحاجة
# من GitHub تاني قبل الرفع. لو مفيش run متحقق: مفيش رفع.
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

echo "— السجل المركزي"
curl -fsSL "$REGISTRY_URL" -o "$tmp/fp.json"

echo "— فحص التوقيع والحزمة"
PKG="$(python3 "$HERE/signing_guard.py" --apk "$APK" --registry "$tmp/fp.json" --check-only --json \
      | python3 -c 'import sys,json;print(json.load(sys.stdin)["package"] or "")')"
HAS_TESTS="$(python3 -c 'import json,sys;r=json.load(open(sys.argv[1]));print(str(r["apps"].get(sys.argv[2],{}).get("has_tests")).lower())' "$tmp/fp.json" "$PKG")"
echo "   الحزمة: $PKG · has_tests=$HAS_TESTS"

APK_SHA256="$(sha256sum "$APK" | cut -d' ' -f1)"; export APK_SHA256
SHA="$(git rev-parse HEAD 2>/dev/null || true)"
[ -n "$SHA" ] || { echo "مش جوه ريبو git — مفيش كوميت أربطه بالإثبات" >&2; exit 1; }
if [ -n "$(git status --porcelain 2>/dev/null | grep -v '^??' || true)" ]; then
  echo "::warning::في تعديلات مش متكومتة — الإثبات هيبقى على الكوميت $SHA مش على الملف اللي في إيدك"
fi

echo "— بدوّر على run ناجح على الكوميت $SHA"
RUN_JSON="$(gh api "repos/$REPO/actions/runs?head_sha=$SHA&per_page=50")"
RUN_ID="$(printf '%s' "$RUN_JSON" | python3 - "$HAS_TESTS" "$REPO" <<'PY'
import json,sys,subprocess
has=sys.argv[1]; repo=sys.argv[2]
runs=[r for r in json.load(sys.stdin).get("workflow_runs",[]) if r.get("conclusion")=="success"]
pat=("test",) if has=="true" else ("test","build","assemble","smoke","emulator","محاكي","تثبيت")
for r in runs:
    j=json.loads(subprocess.run(["gh","api",f"repos/{repo}/actions/runs/{r['id']}/jobs?per_page=100"],
                                capture_output=True,text=True).stdout or "{}")
    steps=[s.get("name","") for job in j.get("jobs",[]) for s in (job.get("steps") or []) if s.get("conclusion")=="success"]
    if any(any(k in s.lower() for k in pat) for s in steps):
        print(f"{r['id']}\t{r['name']}\t{r['head_sha']}"); break
PY
)"
if [ -z "$RUN_ID" ]; then
  echo "::error::مفيش run ناجح على الكوميت $SHA فيه خطوة $([ "$HAS_TESTS" = true ] && echo 'تستات' || echo 'بناء/محاكي') — النشر مرفوض." >&2
  echo "شغّل الـworkflow على الكوميت ده الأول، وبعدها ارجع انشر." >&2
  exit 1
fi
IFS=$'\t' read -r RID RWNAME RSHA <<<"$RUN_ID"
echo "   run $RID ($RWNAME) على $RSHA"

python3 - "$tmp/proof.json" "$RID" "$RSHA" "$REPO" "$RWNAME" "$HAS_TESTS" <<'PY'
import json,sys,datetime,os
out,rid,sha,repo,wf,has=sys.argv[1:7]
json.dump({"run_id":int(rid),"commit_sha":sha,"repo":repo,"workflow_name":wf,
           "has_tests":has=="true","tests_rc":0,"apk_sha256":os.environ.get("APK_SHA256",""),
           "ran_at":datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")},
          open(out,"w"),ensure_ascii=False,indent=1)
PY
cat "$tmp/proof.json"

echo "— الحارس بيتأكد من الإثبات من GitHub بنفسه"
python3 "$HERE/signing_guard.py" --apk "$APK" --registry "$tmp/fp.json" \
        --proof "$tmp/proof.json" --repo "$REPO" --require-proof

echo "— الرفع"
if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$TAG" --repo "$REPO" --title "$TAG" --notes "release $TAG"
fi
gh release upload "$TAG" "$APK" "$tmp/proof.json" --repo "$REPO" --clobber
gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[] | "  \(.name)  \(.size) bytes"'
echo "تم الرفع: $TAG"
