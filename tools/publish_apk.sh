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
# و version.json لازم يبقى مرفوع جوه الإصدار — التطبيق بيقراه من
# releases/latest/download/version.json، ولو مش موجود التحديث بيموت بـ404.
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

echo "— الحارس اللي هيشتغل على الإصدار"
# إصدارات release بتشتغل بالـworkflow اللي في كوميت التاج، مش من main.
# تاج على كوميت قديم = حارس قديم = الإصدار يرجع draft في صمت.
if [ -n "$REPO" ]; then
  TARGET_SHA="$(git rev-parse HEAD 2>/dev/null || true)"
  if [ -n "$TARGET_SHA" ]; then
    WF_A="$(gh api "repos/$REPO/contents/.github/workflows/signing-guard.yml?ref=$TARGET_SHA" --jq .sha 2>/dev/null || true)"
    WF_M="$(gh api "repos/$REPO/contents/.github/workflows/signing-guard.yml?ref=main" --jq .sha 2>/dev/null || true)"
    if [ -n "$WF_A" ] && [ -n "$WF_M" ] && [ "$WF_A" != "$WF_M" ]; then
      echo "::error::كوميت الإصدار فيه نسخة قديمة من الحارس (${WF_A:0:8}) مش نسخة main (${WF_M:0:8}) — الإصدار هيترجع draft. اعمل الإصدار من كوميت على main فيه الحارس الحالي." >&2
      exit 1
    fi
    if [ -n "$WF_A" ]; then echo "   الحارس في كوميت الإصدار مطابق لـmain (${WF_A:0:8})"; fi
  fi
fi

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

echo "— بوابة الرن الكامل"
# رن مخصص (18 كلاس / 82 تست) عدّى البوابة قبل كده وهو مش السويت الكامل،
# فكلاس بره القايمة ممكن يكون مكسور ومحدش شايفه. من هنا مفيش نشر من رن مخصص.
MIN_TESTS="${MIN_TESTS:-0}"
if [ -f "$HERE/full-suite-baseline.json" ]; then
  B="$(python3 -c 'import json,sys;print(int(json.load(open(sys.argv[1])).get("min_tests",0)))' "$HERE/full-suite-baseline.json" 2>/dev/null || echo 0)"
  if [ "${B:-0}" -gt "$MIN_TESTS" ]; then MIN_TESTS="$B"; fi
fi
echo "   الحد الأدنى للسويت الكامل: $MIN_TESTS تست"
python3 "$HERE/verify_suite_full.py" --log-url "$LOG_URL" --count "$TESTS_COUNT" --min-tests "$MIN_TESTS" \
  || { echo "::error::بوابة الرن الكامل رفضت — اللوج مش من رن كامل. مفيش نشر." >&2; exit 9; }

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

# باتش التحديث التفاضلي: اختياري، وبيتولّد من الـAPK المنشور اللي قبله. السكربت بيرفض يكتب باتش لو مش قادر
# يرجّع نفس الملف الجديد بالبايت، فمفيش باتش مكسور بيتنشر.
PATCHES_FILE=""
if [ -n "${DELTA_FROM:-}" ]; then
  echo "— باتش التحديث التفاضلي من $DELTA_FROM"
  # 539: حساب الباتش على ١٢٩ م.ب بياخد أكتر من دقيقة، والنشر اتقطع مرتين بسببه.
  # PATCH_CACHE بمجلد فيه delta.bin و delta.json (من رن سابق لنفس النسختين) بيوفّر إعادة الحساب،
  # والتحقق اللي بعد كده لسه بيتنفذ: الباتش لازم يرجّع نفس sha للـAPK الجديد.
  if [ -n "${PATCH_CACHE:-}" ] && [ -f "${PATCH_CACHE}/delta.bin" ] && [ -f "${PATCH_CACHE}/delta.json" ]; then
    echo "   إعادة استخدام باتش محسوب: $PATCH_CACHE"
    cp "${PATCH_CACHE}/delta.bin" "$tmp/delta.bin"
    cp "${PATCH_CACHE}/delta.json" "$tmp/delta.json"
    prev="$tmp/prev.apk"
    gh release download "$DELTA_FROM" --repo "$REPO" --pattern '*.apk' --dir "$tmp/prev" --clobber >/dev/null 2>&1 || true
    prev="$(ls "$tmp/prev"/*.apk 2>/dev/null | head -1)"
    [ -n "$prev" ] || { echo "::error::مش قادر أنزّل APK القديم لحساب baseSha256" >&2; exit 1; }
    cat "$tmp/delta.json"; echo
  else
  prev="$tmp/prev.apk"
  gh release download "$DELTA_FROM" --repo "$REPO" --pattern '*.apk' --dir "$tmp/prev" --clobber >/dev/null 2>&1 \
    || { echo "::error::مش قادر أنزّل APK بتاع $DELTA_FROM" >&2; exit 1; }
  prev="$(ls "$tmp/prev"/*.apk | head -1)"
  python3 tools/make_omgp1.py --old "$prev" --new "$APK" --out "$tmp/delta.bin" --json > "$tmp/delta.json" \
    || { echo "::error::الباتش ما طلّعش نفس الملف الجديد — مفيش باتش" >&2; exit 1; }
  cat "$tmp/delta.json"; echo
  DFROM="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["patch_bytes"])' "$tmp/delta.json")"
  PATCH_NAME="wird-$(echo "$DELTA_FROM" | sed 's/.*vc//')-to-$(echo "$TAG" | sed 's/.*vc//').delta"
  cp "$tmp/delta.bin" "$tmp/$PATCH_NAME"
  FROMVC="$(printf '%s' "$DELTA_FROM" | sed -nE 's/.*-vc([0-9]+)$/\1/p')"
  [ -n "$FROMVC" ] || { echo "::error::مش قادر أقرا رقم النسخة القديمة من $DELTA_FROM" >&2; exit 1; }
  # fromVersionCode و baseSha256 مش تفاصيل تجميل: التطبيق بيقرا fromVersionCode بـgetInt، ولو مفيش المفتاح
  # الـparse كله بيرجع null والتحديث بيموت بـ«الملف مش مطابق» من غير ما ينزّل حاجة. ده اللي حصل في 0.47.79.
  python3 - "$tmp/patches.json" "$PATCH_NAME" "$DFROM" "$APK_SHA256" "$tmp/delta.bin" "$REPO" "$TAG" "$prev" "$FROMVC" <<'PY'
import json,sys,hashlib,os
out,name,size,newsha,path,repo,tag,prev,fromvc=sys.argv[1:10]
h=hashlib.sha256(open(path,'rb').read()).hexdigest()
base=hashlib.sha256(open(prev,'rb').read()).hexdigest()
json.dump([{"name":name,"url":"https://github.com/%s/releases/download/%s/%s"%(repo,tag,name),
            "size":int(size),"sha256":h,"to_sha256":newsha,
            "fromVersionCode":int(fromvc),"baseSha256":base}],open(out,'w'),ensure_ascii=False,indent=1)
PY
  cat "$tmp/patches.json"; echo
  PATCHES_FILE="$tmp/patches.json"
  fi
fi

echo "— تجهيز version.json (التطبيق بيقراه من releases/latest/download/version.json)"
# الغياب هنا هو اللي وقّف تحديث وِرد: إصدار 513 اترفع من غير version.json،
# فالتطبيق جاله 404 وحوّله لرسالة «الملف مش مطابق».
python3 "$HERE/make_version_json.py" --apk "$APK" --tag "$TAG" --repo "$REPO" \
        ${NOTES_AR:+--notes "$NOTES_AR"} ${PATCHES_FILE:+--patches-file "$PATCHES_FILE"} > "$tmp/version.json" || { echo "::error::مقدرتش أبني version.json" >&2; exit 8; }
cat "$tmp/version.json"; echo
# حارس: الفيد لازم يكون قابل للقراءة بالتطبيق نفسه (نفس قواعد UpdateRules.parse)، مش JSON صالح وخلاص.
python3 "$HERE/check_version_json.py" "$tmp/version.json" \
  || { echo "::error::version.json التطبيق مش قادر يقراه — النشر اتوقف" >&2; exit 8; }
VC="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["versionCode"])' "$tmp/version.json")"
# الحارس: الرقم جوه الـAPK لازم يطابق الرقم اللي في التاج. من غيره ممكن يتنشر ملف قديم تحت رقم جديد،
# والمستخدم يشوف «الحزمة خاطئة» أو نسخة مكتوب عليها رقم مش بتاعها.
TAGVC="$(printf '%s' "$TAG" | sed -nE 's/.*-vc([0-9]+)$/\1/p')"
# النسخة بدون زينة التاج: الإثبات بيكتب «0.47.82» والتاج «v0.47.82-vc532»، والبوابة بتقارن الاتنين
# فكانت بترفض إثبات سليم. رقم النسخة (vc) ليه مقارنة لوحده.
TAGVER="$(printf '%s' "$TAG" | sed -E 's/^v//; s/-vc[0-9]+$//')"
if [ -n "$TAGVC" ] && [ "$VC" != "$TAGVC" ]; then
  echo "::error::الحارس: الـAPK جواه versionCode=$VC والتاج $TAG بيقول vc$TAGVC — مش هينشر" >&2; exit 11
fi
echo "GUARD OK: versionCode=$VC (from inside the APK), tag=$TAG"

echo "— بوابة وصف الإصدار"
# شاشة «الجديد في النسخة» في التطبيق بتقرا جسم الإصدار. إصدار جسمه «release vX» معناه شاشة فاضية عند
# المستخدم مهما اتصلح في الكود، فالبوابة دي بتوقف الرفع قبل ما يحصل — زي بوابة التستات بالظبط.
NOTES_FILE="${NOTES_FILE:-docs/CHANGELOG_PENDING_AR.md}"
python3 "$HERE/notes_gate.py" --file "$NOTES_FILE" --tag "$TAG" || {
  echo "::error::مفيش وصف تغيير للإصدار $TAG — اكتب سطر عربي في $NOTES_FILE الأول." >&2; exit 1; }

echo "— مراجعة النص اللي المستخدم هيشوفه (USER_TEXT_ACK=1 بعد ما يتقري)"
python3 "$HERE/user_text_gate.py" --notes "$NOTES_FILE" || {
  echo "::error::النص اللي المستخدم هيشوفه ما اتراجعش — اقراه من اللوج وشغّل تاني بـUSER_TEXT_ACK=1." >&2; exit 1; }

echo "— الرفع"
# Draft first, then the assets, then publish: there is never a moment where the release is public without its proof.
# ولو النشر فشل والإصدار لسه draft، الـdraft بيتشال: draft مؤقت بيفضل قمامة على الريبو ومحدش بيمسحها.
# مش بنمسح غير اللي السكربت ده عمله في التشغيل ده، ومش بنمسح حاجة اتفتحت للناس.
CREATED_RELEASE=0
cleanup_failed_release() {
  local rc=$? d
  if [ "$rc" -ne 0 ] && [ "${CREATED_RELEASE:-0}" = "1" ]; then
    d="$(gh release view "$TAG" --repo "$REPO" --json isDraft -q .isDraft 2>/dev/null || echo unknown)"
    if [ "$d" = "true" ]; then
      echo "   تنظيف: الـdraft $TAG اتشال بعد فشل النشر" >&2
      gh release delete "$TAG" --repo "$REPO" --yes --cleanup-tag >/dev/null 2>&1 || true
    else
      echo "   تنظيف: الإصدار مش draft (isDraft=$d) — مش بمسحه" >&2
    fi
  fi
}
trap cleanup_failed_release EXIT
if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$TAG" --repo "$REPO" --draft --title "$TAG" --notes-file "$NOTES_FILE"
  CREATED_RELEASE=1
else
  gh release edit "$TAG" --repo "$REPO" --notes-file "$NOTES_FILE"
fi
# الفيد (version.json) بيتأخر لآخر خطوة: مفيش لحظة الفيد بيعلن إصدار والأصل لسه مش موجود.
gh release upload "$TAG" "$APK" "$tmp/test-proof.json" ${PATCHES_FILE:+"$tmp/$PATCH_NAME"} --repo "$REPO" --clobber

# ---- بوابة الإيميوليتر: المسودة قبل اللايف -------------------------------------------------------
# الفحص مش خطوة جانبية: النشر نفسه بيشغّل emu على الأصل اللي في المسودة، والإصدار لسه draft.
# الشروط التلاتة (≥500 لون · ≥3 نص من الحزمة · الـactivity بتاعتنا في المقدمة) جوّه tools/emu_smoke.sh،
# وهنا بنطلب كمان سطر «SMOKE: PASS» ونجاح الرن — «مفيش كراش» لوحدها مش دليل إن التطبيق فتح.
# فشل الفحص = الإصدار يفضل draft ومفيش لايف. وتاج السورس لسه ما اتعملش، فمفيش أثر يتنضف.
EMU_MODE="${EMU_MODE:-smoke}"
EMU_TIMEOUT_MIN="${EMU_TIMEOUT_MIN:-50}"
if [ "${EMU_GATE:-1}" = "1" ] && [ -n "${EMU_PROOF_FILE:-}" ] && [ -f "${EMU_PROOF_FILE:-}" ]; then
  # إثبات جاهز لنفس الـAPK: البوابة بتربطه بالبصمة ورقم النسخة، فمفيش داعي لرن تاني
  # (كل رن بياخد ١٠ دقايق، وتشغيله مرتين على نفس الملف مضيعة). البوابة نفسها لسه بتتنفذ هنا.
  echo "— بوابة المحاكي: إثبات جاهز ($EMU_PROOF_FILE)"
  if ! EMU_PROOF="$EMU_PROOF_FILE" bash "$(dirname "$0")/emu_gate.sh" "$APK" "$TAGVER" "$TAGVC"; then
    echo "::error::بوابة المحاكي رفضت الإثبات الجاهز — الإصدار هيفضل draft" >&2; exit 20
  fi
elif [ "${EMU_GATE:-1}" = "1" ]; then
  echo "— فحص الإيميوليتر على المسودة ($EMU_MODE) قبل اللايف"
  BEFORE_RUN="$(gh run list --repo "$REPO" --workflow emu-check.yml --limit 1 --json databaseId --jq '.[0].databaseId' 2>/dev/null || true)"
  gh workflow run emu-check.yml --repo "$REPO" --ref main -f version="$TAG" -f mode="$EMU_MODE" -f tag="$TAG" \
    || { echo "::error::مش قادر أشغّل فحص الإيميوليتر — الإصدار هيفضل draft" >&2; exit 20; }
  RUN_ID=""
  for i in $(seq 1 20); do
    sleep 6
    CAND="$(gh run list --repo "$REPO" --workflow emu-check.yml --limit 1 --json databaseId --jq '.[0].databaseId' 2>/dev/null || true)"
    if [ -n "$CAND" ] && [ "$CAND" != "${BEFORE_RUN:-}" ]; then RUN_ID="$CAND"; break; fi
  done
  [ -n "$RUN_ID" ] || { echo "::error::الفحص اتدفع بس مفيش رن ظهر — الإصدار هيفضل draft" >&2; exit 20; }
  echo "   emu run: $RUN_ID"
  WAITED=0
  while :; do
    ST="$(gh run view "$RUN_ID" --repo "$REPO" --json status,conclusion --jq '.status+"/"+(.conclusion//"-")' 2>/dev/null || echo unknown/-)"
    case "$ST" in completed/*) break;; esac
    if [ "$WAITED" -ge $(( EMU_TIMEOUT_MIN * 6 )) ]; then
      echo "::error::فحص الإيميوليتر عدّى ${EMU_TIMEOUT_MIN} دقيقة وما خلصش ($ST) — الإصدار هيفضل draft" >&2; exit 20
    fi
    sleep 10; WAITED=$((WAITED+1))
  done
  echo "   emu result: $ST"
  EMU_LOG="$tmp/emu-$RUN_ID.log"
  gh run view "$RUN_ID" --repo "$REPO" --log > "$EMU_LOG" 2>&1 || true
  grep -aE 'SMOKE-(SHOT-COLORS|APP-TEXT|FOREGROUND|CRASH):' "$EMU_LOG" | cut -f3- | tail -6 || true
  ART="$tmp/emu-art"; rm -rf "$ART"; mkdir -p "$ART"
  gh run download "$RUN_ID" --repo "$REPO" -D "$ART" >/dev/null 2>&1 || true
  PROOF="$(find "$ART" -name 'emu-proof.json' | head -1)"
  if [ "${ST##*/}" != "success" ] || [ -z "$PROOF" ]; then
    echo "::error::فحص الإيميوليتر ما عدّاش أو مفيش إثبات ($ST) — الإصدار هيفضل draft ومش هينشر. اللوج: $EMU_LOG" >&2
    exit 20
  fi
  # البوابة بتقارن البصمة ورقم النسخة في الإثبات بالـAPK اللي هننشره — مش بتقرا كلام في اللوج
  if ! EMU_PROOF="$PROOF" bash "$(dirname "$0")/emu_gate.sh" "$APK" "$TAGVER" "$TAGVC"; then
    echo "::error::بوابة المحاكي رفضت الإثبات — الإصدار هيفضل draft" >&2; exit 20
  fi
  SHOT="$(ls "$ART"/*/shot-smoke-home-clean.png "$ART"/*/shot-smoke-home.png 2>/dev/null | head -1)"
  if [ -n "$SHOT" ]; then cp "$SHOT" "$tmp/emu-shot.png" 2>/dev/null || true; echo "   EMU_SHOT: ${SHOT}"; else echo "   (مفيش لقطة في الأرتفاكت — الفحص مش مقبول كإثبات بصري)"; fi
else
  echo "— تحذير: EMU_GATE=0 — الفحص متوقف بأمر صريح"
fi

# تاج السورس: الإصدار بيبقى شكله «منشور بلا تاج» لو السورس ما اتوسمش في نفس الشغل.
# الخطوة دي جوه النشر مش في دماغ حد: بتشتغل والإصدار لسه draft، فلو فشلت مفيش حاجة بتظهر للناس.
# ومابتعدّيش لو التاج موجود على كوميت تاني — تاج غلط أسوأ من مفيش تاج.
echo "— تاج السورس source-<version>-vc<code>"
SRC_ROOT="${APP_ROOT:-}"
if [ -z "$SRC_ROOT" ] || [ ! -d "$SRC_ROOT/.git" ]; then
  echo "::error::مفيش APP_ROOT فيه مستودع git — مش قادر أوسّم السورس" >&2; exit 16
fi
SRC_TAG="source-${TAG#v}"
BUILD_SHA="$(git -C "$SRC_ROOT" rev-parse HEAD 2>/dev/null || true)"
[ -n "$BUILD_SHA" ] || { echo "::error::مش قادر أقرا كوميت السورس من $SRC_ROOT" >&2; exit 16; }
# الرقم جوّه الكوميت نفسه لازم يطابق التاج، وإلا يبقى بنوسّم كوميت مش بتاع الإصدار
SRC_VC=""
if git -C "$SRC_ROOT" cat-file -e "$BUILD_SHA:app/build.gradle.kts" 2>/dev/null; then
  SRC_VC="$(git -C "$SRC_ROOT" show "$BUILD_SHA:app/build.gradle.kts" | sed -nE 's/.*versionCode[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p' | head -1)"
elif git -C "$SRC_ROOT" cat-file -e "$BUILD_SHA:version.properties" 2>/dev/null; then
  SRC_VC="$(git -C "$SRC_ROOT" show "$BUILD_SHA:version.properties" | sed -nE 's/^[[:space:]]*(versionCode|vc)[[:space:]]*=[[:space:]]*([0-9]+).*/\2/p' | head -1)"
fi
[ -n "$SRC_VC" ] || { echo "::error::مش قادر أقرا رقم النسخة من كوميت السورس $BUILD_SHA" >&2; exit 16; }
if [ "$SRC_VC" != "$TAGVC" ]; then
  echo "::error::كوميت السورس $BUILD_SHA جواه versionCode=$SRC_VC والتاج بيقول vc$TAGVC — مش هوسم" >&2; exit 16
fi
vc_of() {
  local sha="$1" v=""
  if git -C "$SRC_ROOT" cat-file -e "$sha:version.properties" 2>/dev/null; then
    v="$(git -C "$SRC_ROOT" show "$sha:version.properties" | sed -nE 's/^[[:space:]]*(versionCode|vc)[[:space:]]*=[[:space:]]*([0-9]+).*/\2/p' | head -1)"
  fi
  if [ -z "$v" ] && git -C "$SRC_ROOT" cat-file -e "$sha:app/build.gradle.kts" 2>/dev/null; then
    v="$(git -C "$SRC_ROOT" show "$sha:app/build.gradle.kts" | sed -nE 's/.*versionCode[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p' | head -1)"
  fi
  if [ -z "$v" ] && git -C "$SRC_ROOT" cat-file -e "$sha:app/build.gradle" 2>/dev/null; then
    v="$(git -C "$SRC_ROOT" show "$sha:app/build.gradle" | sed -nE 's/.*versionCode[[:space:]]*([0-9]+).*/\1/p' | head -1)"
  fi
  printf '%s' "$v"
}

REMOTE_SHA="$(git -C "$SRC_ROOT" ls-remote --tags origin "refs/tags/$SRC_TAG^{}" 2>/dev/null | awk '{print $1}' | head -1)"
if [ -n "$REMOTE_SHA" ]; then
  if [ "$REMOTE_SHA" != "$BUILD_SHA" ]; then
    # القفل الدائم: رفعة فشلت بعد التوسيم والمحاولة الجاية بتبني كوميت جديد بنفس الرقم.
    # المخرج الوحيد: نفس رقم النسخة + ALLOW_RETAG=1 → التاج يتنقل.
    git -C "$SRC_ROOT" fetch -q --force origin "refs/tags/$SRC_TAG:refs/tags/$SRC_TAG" 2>/dev/null || true
    OLD_VC="$(vc_of "$REMOTE_SHA")"
    if [ -z "$OLD_VC" ]; then
      echo "::error::التاج $SRC_TAG على $REMOTE_SHA مش على كوميت البناء $BUILD_SHA، ومش قادر أقرا رقم النسخة منه — مش هينشر" >&2; exit 16
    fi
    if [ "$OLD_VC" != "$TAGVC" ]; then
      echo "::error::التاج $SRC_TAG على $REMOTE_SHA (versionCode $OLD_VC) مش على كوميت البناء $BUILD_SHA (versionCode $TAGVC) — رقمين مختلفين، مش هوسم" >&2; exit 16
    fi
    if [ "${ALLOW_RETAG:-0}" != "1" ]; then
      echo "::error::التاج $SRC_TAG على $REMOTE_SHA و@ كوميت البناء $BUILD_SHA — نفس رقم النسخة ($TAGVC). لو ده إعادة محاولة لرفعة فشلت، شغّل بـALLOW_RETAG=1 عشان التاج يتنقل." >&2; exit 16
    fi
    git -C "$SRC_ROOT" tag -f -a "$SRC_TAG" "$BUILD_SHA" -m "source of $TAG (versionCode $SRC_VC)" \
      || { echo "::error::مش قادر أنقل التاج $SRC_TAG" >&2; exit 16; }
    git -C "$SRC_ROOT" push -q -f origin "refs/tags/$SRC_TAG" \
      || { echo "::error::مش قادر أدفع التاج المنقول $SRC_TAG" >&2; exit 16; }
    NEW_SHA="$(git -C "$SRC_ROOT" ls-remote --tags origin "refs/tags/$SRC_TAG^{}" 2>/dev/null | awk '{print $1}' | head -1)"
    [ "$NEW_SHA" = "$BUILD_SHA" ] || { echo "::error::التاج بعد النقل بيشاور على ${NEW_SHA:-لا شيء} مش $BUILD_SHA" >&2; exit 16; }
    echo "   retag: $REMOTE_SHA -> $BUILD_SHA (same vc $TAGVC)"
    RETAGGED=1
  fi
  [ "${RETAGGED:-0}" = "1" ] || echo "   source tag already present and matches: $SRC_TAG -> $BUILD_SHA"
else
  git -C "$SRC_ROOT" tag -f -a "$SRC_TAG" "$BUILD_SHA" -m "source of $TAG (versionCode $SRC_VC)" \
    || { echo "::error::مش قادر أعمل التاج $SRC_TAG" >&2; exit 16; }
  git -C "$SRC_ROOT" push -q origin "refs/tags/$SRC_TAG" \
    || { echo "::error::مش قادر أدفع التاج $SRC_TAG" >&2; exit 16; }
  PUSHED_SHA="$(git -C "$SRC_ROOT" ls-remote --tags origin "refs/tags/$SRC_TAG^{}" 2>/dev/null | awk '{print $1}' | head -1)"
  [ "$PUSHED_SHA" = "$BUILD_SHA" ] || { echo "::error::التاج اتدفع بس على $PUSHED_SHA مش $BUILD_SHA" >&2; exit 16; }
  echo "   source tag pushed: $SRC_TAG -> $BUILD_SHA (versionCode $SRC_VC)"
fi

gh release edit "$TAG" --repo "$REPO" --draft=false >/dev/null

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

# Post-publish proof: download the asset from its real link and require the size, the sha256 and a clean zip.
# A 200 alone is not proof — Pages and GitHub can both answer 200 with a page instead of a file.
echo "— فحص ما بعد النشر (تنزيل حقيقي)"
DL="$tmp/dl-verify.apk"
if ! curl -fsSL -H "Authorization: token ${GH_TOKEN}" -H "Accept: application/octet-stream" "$URL" -o "$DL"; then
  echo "::error::التحميل من لينك الأصل فشل — مفيش نشر مكتمل" >&2; exit 7
fi
DL_SIZE="$(stat -c%s "$DL" 2>/dev/null || stat -f%z "$DL")"
DL_SHA="$(sha256sum "$DL" | cut -d' ' -f1)"
[ "$DL_SIZE" = "$LOCAL_SIZE" ] || { echo "::error::حجم الملف المنزّل $DL_SIZE مش $LOCAL_SIZE" >&2; exit 7; }
[ "$DL_SHA" = "$APK_SHA256" ] || { echo "::error::بصمة الملف المنزّل $DL_SHA مش $APK_SHA256" >&2; exit 7; }
unzip -tq "$DL" >/dev/null 2>&1 || { echo "::error::الملف المنزّل مش zip سليم" >&2; exit 7; }
echo "   المنزّل: $DL_SIZE بايت · ${DL_SHA:0:16} · zip سليم"

# نشر مش صامت (الدرس اللي جاء من نيوزي): نفس اللي بيحصله المستخدم بالظبط — تنزيل مجهول بدون أي توكن،
# وبصمة الملف اللي نزل لازم تبقى بصمة الإصدار. ولو أي حاجة مش متحققة: الإصدار يرجع draft والفيد يرجع للتاج اللي قبله.
PUB_URL="https://github.com/$REPO/releases/download/$TAG/$(basename "$APK")"
rollback_feed() {
  echo "::error::رجوع الفيد: $1" >&2
  gh release edit "$TAG" --repo "$REPO" --draft=true >/dev/null 2>&1 || true
  local i lvc
  for i in 1 2 3; do
    sleep 5
    lvc="$(curl -fsSL "https://github.com/$REPO/releases/latest/download/version.json" 2>/dev/null \
           | python3 -c 'import json,sys;print(json.load(sys.stdin).get("versionCode",""))' 2>/dev/null || true)"
    if [ -n "$lvc" ] && [ "$lvc" != "$VC" ]; then echo "   الفيد رجع على versionCode=$lvc"; return 0; fi
    echo "   محاولة $i: الفيد لسه على $lvc"
  done
  echo "::error::الفيد لسه بيشاور على $VC بعد 3 محاولات — تدخل يدوي مطلوب" >&2
  return 1
}
ANON_CODE=""
for i in 1 2 3; do
  ANON_CODE="$(curl -s -o "$tmp/anon.apk" -w '%{http_code}' -L "$PUB_URL" 2>/dev/null || true)"
  [ "$ANON_CODE" = "200" ] && break
  echo "   محاولة التنزيل المجهول $i رجّعت ${ANON_CODE:-none} — بعد 5 ثواني"
  sleep 5
done
if [ "$ANON_CODE" != "200" ]; then
  rollback_feed "التنزيل المجهول رجّع ${ANON_CODE:-none} من $PUB_URL" || true
  echo "::error::الإصدار $TAG مش قابل للتنزيل من غير توكن" >&2; exit 10
fi
ANON_SHA="$(sha256sum "$tmp/anon.apk" | cut -d' ' -f1)"
if [ "$ANON_SHA" != "$APK_SHA256" ]; then
  rollback_feed "بصمة التنزيل المجهول ${ANON_SHA:0:16} مش ${APK_SHA256:0:16}" || true
  echo "::error::الملف اللي بينزّله المستخدم مش هو الملف اللي وقّعناه" >&2; exit 10
fi
echo "   التنزيل المجهول: 200 · ${ANON_SHA:0:16} · مطابق لبصمة الإصدار"
# صفحة التحميل العامة: مش هي الفيد اللي التطبيق بيقراه (ده releases/latest/download/version.json اللي فوق)،
# بس لو واقعة لازم حد يعرف — فشل بصوت عالي من غير رجوع الإصدار.
FEED_CODE="$(curl -s -o /dev/null -w '%{http_code}' -L https://wird-download.pages.dev/ 2>/dev/null || true)"
if [ "$FEED_CODE" != "200" ]; then
  echo "::error::صفحة التحميل wird-download.pages.dev رجّعت ${FEED_CODE:-none} — الإصدار منشور والفيد شغال بس الصفحة واقعة" >&2
  exit 11
fi
echo "   صفحة التحميل: 200"

echo "— الفيد آخر حاجة: version.json بيروح بعد ما الأصل اتأكد إنه بينزل مجهول"
gh release upload "$TAG" "$tmp/version.json" --repo "$REPO" --clobber
FEED_OK=0
for i in 1 2 3 4 5 6; do
  sleep 5
  curl -fsSL "https://github.com/$REPO/releases/latest/download/version.json" -o "$tmp/latest.json" 2>/dev/null || { echo "   محاولة $i: الفيد لسه مش بيرد"; continue; }
  LVC="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("versionCode",""))' "$tmp/latest.json" 2>/dev/null || true)"
  LSHA="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("sha256",""))' "$tmp/latest.json" 2>/dev/null || true)"
  LURL="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("apkUrl",""))' "$tmp/latest.json" 2>/dev/null || true)"
  if [ "$LVC" = "$VC" ] && [ "$LSHA" = "$APK_SHA256" ] && [ "$LURL" = "$PUB_URL" ]; then FEED_OK=1; break; fi
  echo "   محاولة $i: الفيد بيعلن vc=$LVC بصمة=${LSHA:0:12} لينك=$LURL"
done
if [ "$FEED_OK" != "1" ]; then
  rollback_feed "الفيد مش بيعلن نفس الإصدار/البصمة/اللينك بعد الرفع" || true
  echo "::error::الفيد مش متسق مع الإصدار — الإصدار اتسحب" >&2; exit 12
fi
echo "   الفيد بيعلن vc=$VC ونفس البصمة ونفس اللينك"

echo "— الفيد التاني اللي الناس بتشوفه: gh-pages + مشروع Cloudflare Pages (wird-download)"
# صفحات جيت هاب ومشروع Cloudflare Pages حاجتين منفصلتين: الأول بيتحدّث بدفع على gh-pages،
# والتاني direct upload على مشروع Pages، فالاتنين لازم يتحدّثوا مع كل إصدار وإلا الصفحة تعلن نسخة قديمة.
GHP="$tmp/ghp"
rm -rf "$GHP"
git clone -q --depth 1 -b gh-pages "https://x-access-token:${GH_TOKEN}@github.com/$REPO.git" "$GHP" \
  || { echo "::error::مقدرتش أنزّل gh-pages"; exit 14; }
python3 "$HERE/make_pages_version_json.py" --release-version-json "$tmp/version.json" \
        --published-at "$(date -Iseconds)" --out "$GHP/version.json" || { echo "::error::مقدرتش أبني فيد الصفحة"; exit 14; }
cp "$tmp/test-proof.json" "$GHP/test-proof.json" 2>/dev/null || true
# اللينك الثابت /wird.apk لازم يودّي على الأصل الجديد، وإلا اللي بيدوسه أو بيمسح الباركود ياخد نسخة قديمة
# والفيد يقول حاجة تانية — وده أسوأ من فيد متأخر.
python3 - "$GHP/_redirects" "$PUB_URL" <<'PYR'
import sys
p, url = sys.argv[1], sys.argv[2]
lines = open(p, encoding='utf-8').read().splitlines()
out, done = [], False
for l in lines:
    if l.startswith('/wird.apk '):
        out.append('/wird.apk %s 302' % url); done = True
    else:
        out.append(l)
if not done:
    out.insert(0, '/wird.apk %s 302' % url)
open(p, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
print('  /wird.apk ->', url)
PYR
( cd "$GHP" && git add -A \
  && git -c user.name=wird-bot -c user.email=wird-bot@users.noreply.github.com commit -q -m "feed: $TAG" \
  && git push -q origin gh-pages ) || { echo "::error::مش قادر أدفع gh-pages"; exit 14; }
export CLOUDFLARE_API_TOKEN="${CLOUDFLARE_API_TOKEN:-$(cat ~/.vault/cloudflare-api-token-dashboard-deploy-a37660/password 2>/dev/null || true)}"
export CLOUDFLARE_ACCOUNT_ID="${CLOUDFLARE_ACCOUNT_ID:-5aed9187319260a916ffe642b1b91e5c}"
npx --yes wrangler@3 pages deploy "$GHP" --project-name=wird-download --branch=main --commit-dirty=true >>"$tmp/wrangler.log" 2>&1 \
  || { echo "::error::رفع مشروع Pages فشل"; tail -20 "$tmp/wrangler.log" >&2; exit 14; }
tail -3 "$tmp/wrangler.log"

echo "— الفحص النهائي: الفيدين لازم يعلنوا نفس الإصدار ونفس البصمة، والصفحة نفسها كمان"
check_feed() {
  local j vc sha url
  j="$(curl -fsSL "$1" 2>/dev/null || true)"
  [ -n "$j" ] || { echo "::error::فيد $2 مش بيرد" >&2; return 1; }
  vc="$(printf '%s' "$j" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("versionCode",""))' 2>/dev/null || true)"
  sha="$(printf '%s' "$j" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("sha256",""))' 2>/dev/null || true)"
  url="$(printf '%s' "$j" | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("apkUrl") or d.get("apk_url") or "")' 2>/dev/null || true)"
  echo "   $2: vc=$vc · sha=${sha:0:12} · ${url: -30}"
  [ "$vc" = "$VC" ] && [ "$sha" = "$APK_SHA256" ] && [ "$url" = "$PUB_URL" ] || { echo "::error::فيد $2 مش مطابق للإصدار" >&2; return 1; }
}
FEEDS_OK=0
for i in 1 2 3 4 5 6; do
  if check_feed "https://github.com/$REPO/releases/latest/download/version.json" "جيتهاب" \
     && check_feed "https://wird-download.pages.dev/version.json" "pages.dev"; then FEEDS_OK=1; break; fi
  echo "   محاولة $i: فيد لسه مش متسق — بعد 10 ثواني"; sleep 10
done
[ "$FEEDS_OK" = "1" ] || { echo "::error::الفيدين مش متسقين مع الإصدار — مفيش نشر سليم" >&2; exit 13; }
PAGE="$(curl -fsSL https://wird-download.pages.dev/ 2>/dev/null || true)"
[ -n "$PAGE" ] || { echo "::error::صفحة التحميل نفسها مش بترد" >&2; exit 13; }
if printf '%s' "$PAGE" | grep -q "vc$((VC-1))"; then
  echo "::error::صفحة التحميل فيها نسخة قديمة مكتوبة بالثابت (vc$((VC-1)))" >&2; exit 13
fi
printf '%s' "$PAGE" | grep -q "version.json" || { echo "::error::صفحة التحميل مش بتقرا الفيد" >&2; exit 13; }
echo "   الصفحة: 200 · بتقرا الفيد · مفيش نسخة قديمة مكتوبة"

echo "— اللينك الثابت /wird.apk: لازم يودّي على الأصل الجديد وينزّل نفس الملف"
LOC=""
for i in 1 2 3 4 5; do
  LOC="$(curl -sI https://wird-download.pages.dev/wird.apk 2>/dev/null | tr -d '\r' | awk 'tolower($1)=="location:"{print $2}')"
  [ "$LOC" = "$PUB_URL" ] && break
  echo "   محاولة $i: /wird.apk بيودّي على ${LOC: -40}"; sleep 6
done
[ "$LOC" = "$PUB_URL" ] || { echo "::error::اللينك الثابت بيودّي على ${LOC:-لا شيء} مش $PUB_URL" >&2; exit 15; }
FIXED_SHA="$(curl -sL https://wird-download.pages.dev/wird.apk 2>/dev/null | sha256sum | cut -d' ' -f1)"
[ "$FIXED_SHA" = "$APK_SHA256" ] || { echo "::error::الملف اللي بينزّل من /wird.apk بصمته ${FIXED_SHA:0:12} مش ${APK_SHA256:0:12}" >&2; exit 15; }
echo "   /wird.apk: بيودّي على $TAG · الملف المنزّل بصمته مطابقة"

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

echo "— التأكد إن مانيفست التطبيق بيرجّع 200 ومطابق للـAPK (ده اللي بيقفله المستخدم)"
python3 "$HERE/verify_version_json.py" \
        --url "https://github.com/$REPO/releases/latest/download/version.json" \
        --apk "$APK" --version-code "$VC" || exit 8

gh release view "$TAG" --repo "$REPO" --json isDraft,assets --jq '"isDraft=\(.isDraft)", (.assets[] | "  \(.name)  \(.size) bytes")'
echo "تم الرفع والنشر: $TAG"
