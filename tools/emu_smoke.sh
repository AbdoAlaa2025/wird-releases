#!/usr/bin/env bash
# فحص دخان لأي تطبيق: يتركّب، يفتح، يتصوّر، ونتأكد إنه مكراشش.
# مش خاص بوِرد — بياخد اسم الحزمة من الـAPK نفسه، فبيشتغل على أي نسخة تتبعتله.
set -u

# إثبات مقروء للبوابة: الـworkflow بيطلّعه كـartifact، وسكربت النشر بيرفض ينشر من غيره.
PROOF_FILE=emu-proof.json
write_proof() {  # $1 = PASS | NOT_VERIFIED | FAIL
  EMU_STATUS="$1" EMU_PKG="${PKG:-}" EMU_VERSION="${EMU_VERSION:-${GITHUB_REF_NAME:-}}" \
  EMU_VC="${VC:-}" EMU_COLORS="${COLORS:-0}" EMU_AREA="${AREA:-0}" EMU_TEXTS="${TEXTS:-0}" EMU_FG="${FG_OK:-0}" \
  EMU_TEXT_MODE="${EMU_TEXT_MODE:-uiautomator}" EMU_FP="${FP:-0}" EMU_FP_LIST="${FPLIST:-}" EMU_BAD="${BAD:-}" \
  EMU_RUN_ID="${GITHUB_RUN_ID:-}" EMU_REPO="${GITHUB_REPOSITORY:-}" \
  python3 - <<'PYPROOF'
import datetime, hashlib, json, os
def env(k, d=''):
    return os.environ.get(k, d) or d
sha = ''
try:
    sha = hashlib.sha256(open('app.apk', 'rb').read()).hexdigest()
except Exception:
    pass
run_id = env('EMU_RUN_ID')
proof = {
    'status': env('EMU_STATUS'),
    'package': env('EMU_PKG'),
    'version': env('EMU_VERSION'),
    'versionCode': env('EMU_VC'),
    'apk_sha256': sha,
    'colors': int(env('EMU_COLORS', '0')),
    'area': float(env('EMU_AREA', '0')),
    'texts': int(env('EMU_TEXTS', '0')),
    'text_mode': env('EMU_TEXT_MODE', 'uiautomator'),
    'fingerprint_markers': int(env('EMU_FP', '0')),
    'fingerprint_found': env('EMU_FP_LIST'),
    'error_texts': env('EMU_BAD'),
    'foreground': 'app' if env('EMU_FG') == '1' else 'not-app',
    'run_id': run_id,
    'run_url': ('https://github.com/%s/actions/runs/%s' % (env('EMU_REPO'), run_id)) if run_id else '',
    'verified_at': datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace('+00:00', 'Z'),
}
json.dump(proof, open('emu-proof.json', 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
print('EMU-PROOF: %s %s' % (proof['status'], proof['apk_sha256'][:12]))
PYPROOF
}

fail() { write_proof FAIL; echo "::error::$1"; exit 1; }

adb wait-for-device
# الشاشة كانت بتنطفي في نص الفحص، فاللقطة التانية بتطلع سودا كلها (لون واحد) والنتيجة
# «الصورة فاضية» على شاشة سليمة. stayon بيخلي الشاشة مولّعة طول الفحص.
adb shell svc power stayon true >/dev/null 2>&1 || true
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
# دايلوج «Viewing full screen» بتاع أندرويد بيتصور بدل شاشة التطبيق وبيعدّي البوابة
# (٦٨ لون بس، والتطبيق في المقدمة). بنقفله من أصله قبل أي فحص.
adb shell settings put secure immersive_mode_confirmations confirmed >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

[ -f app.apk ] || fail "مفيش app.apk"
echo "== sha256: $(sha256sum app.apk | cut -d' ' -f1)"

unzip -tq app.apk >/dev/null 2>&1 || fail "الملف اللي نزل مش APK سليم (zip مكسور)"
# aapt2 مش مضمون إنه على الـPATH ولا إن الـglob بيمشي في sh؛ بندوّر عليه بترتيب
AAPT2="$(ls -d /usr/local/lib/android/sdk/build-tools/*/aapt2 2>/dev/null | sort -V | tail -1)"
[ -n "$AAPT2" ] && [ -x "$AAPT2" ] || AAPT2="$(command -v aapt2 2>/dev/null || true)"
[ -n "$AAPT2" ] && [ -x "$AAPT2" ] || AAPT2="$(find /usr/local/lib/android /opt /usr -name aapt2 -type f 2>/dev/null | head -1)"
[ -n "$AAPT2" ] || fail "مفيش aapt2 على الجهاز — مش قادر أقرا اسم الحزمة"
echo "== aapt2: $AAPT2"
BADGING_FULL="$("$AAPT2" dump badging app.apk 2>/dev/null)"
BADGING="$(printf '%s' "$BADGING_FULL" | head -1)"
echo "$BADGING"
PKG="$(printf '%s' "$BADGING" | sed -nE "s/^package: name='([^']+)'.*/\1/p")"
[ -n "$PKG" ] || fail "مش قادر أقرا اسم الحزمة من الـAPK"
echo "SMOKE-PKG: $PKG"
VC="$(printf '%s' "$BADGING" | grep -o "versionCode='[0-9]*'" | cut -d"'" -f2)"
echo "SMOKE-VC: ${VC:-none}"

adb install -r app.apk || fail "التركيب فشل"
# إذن الإشعارات (أندرويد 13+): منحة صريحة أحسن من نقر النافذة، والنافذة كانت بتقعد فوق الشاشة الرئيسية
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true

echo "== فتح التطبيق"
# monkey كان بيخرج بصفر من غير ما يفتح حاجة لما فيه ANR في تطبيق نظام تاني (شوفناها على API 34).
# الفتح الصريح بـam start مع اسم الـactivity من الـbadging هو الطريقة اللي بتفتح فعلًا.
ACT="$(printf '%s' "$BADGING_FULL" | grep -oE "launchable-activity: name='[^']+'" | sed -E "s/.*name='([^']+)'/\1/" | head -1)"
echo "SMOKE-ACTIVITY: ${ACT:-none}"
if [ -n "$ACT" ]; then
  adb shell am start -W -n "$PKG/$ACT" 2>&1 | tail -6
fi
# استنى لحد ٣٠ ثانية: العملية بتظهر بعد ثانية أو اتنين عادةً
STARTED=""
for _ in $(seq 1 15); do
  STARTED="$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')"
  [ -n "$STARTED" ] && break
  sleep 2
done
if [ -z "$STARTED" ]; then
  echo "   am start ما فتحش — بنجرب monkey كخطة بديلة"
  adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
fi

sleep 12
shot() {  # $1 = اسم الملف
  adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
  adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
  sleep 1
  adb exec-out screencap -p > "$1" 2>/dev/null || true
}
shot shot-smoke-home.png

# نافذة إذن الإشعارات بتقعد فوق الشاشة الرئيسية وبتخفي نصها، فبنقفلها وبعدها نصوّر تاني
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$1" >/dev/null 2>&1; }
hit() { python3 - "$1" "$2" <<'PY'
import re,sys,xml.etree.ElementTree as ET
path,needle=sys.argv[1],sys.argv[2]
try: root=ET.parse(path).getroot()
except Exception: sys.exit(0)
parent={c:p for p in root.iter() for c in p}
def box(n):
    m=re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', n.get('bounds') or '')
    if not m: return None
    x1,y1,x2,y2=map(int,m.groups()); return (x1,y1,x2,y2)
best=None
for n in root.iter('node'):
    t=(n.get('text') or '')+' '+(n.get('content-desc') or '')
    if needle not in t: continue
    target=n; up=n
    while up in parent:
        up=parent[up]
        if up.get('clickable')=='true': target=up; break
    b=box(target)
    if not b: continue
    area=(b[2]-b[0])*(b[3]-b[1])
    if best is None or area>best[0]: best=(area,(b[0]+b[2])//2,(b[1]+b[3])//2)
if best: print(best[1],best[2])
PY
}
for round in 1 2 3; do
  dump ui-perm-$round.xml
  T=""
  for L in 'Allow' 'السماح' 'While using the app' 'أثناء استخدام التطبيق' 'OK' 'حسنًا' 'Got it' 'تم' 'Skip' 'تخطي'; do
    T="$(hit ui-perm-$round.xml "$L")"; [ -n "$T" ] && break
  done
  [ -z "$T" ] && break
  echo "   قفلت نافذة إذن عند $T (محاولة $round)"
  adb shell input tap $T; sleep 4
done
sleep 3
shot shot-smoke-home-clean.png
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui-smoke-clean.xml >/dev/null 2>&1 || true
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
adb pull /sdcard/ui.xml ui-smoke.xml >/dev/null 2>&1 || true
echo "== نص الشاشة:"
grep -o 'text="[^"]*"' ui-smoke.xml 2>/dev/null | grep -v 'text=""' | head -25 || true

echo "== هل التطبيق شغال؟"
RUNNING="$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')"
echo "SMOKE-PID: ${RUNNING:-none}"

echo "== كراش في اللوج؟ (عملية التطبيق بس)"
LOGCAT_ALL="$(adb logcat -d 2>/dev/null)"
CRASH=""
# ١) FATAL EXCEPTION جوه عملية التطبيق
if [ -n "$RUNNING" ]; then
  CRASH="$(printf '%s' "$LOGCAT_ALL" | grep -A25 -E 'FATAL EXCEPTION' | grep -B3 -A25 "$PKG" | head -30)"
fi
# ٢) استثناء قاتل اتسجل باسم الحزمة حتى لو العملية ماتت
if [ -z "$CRASH" ]; then
  CRASH="$(printf '%s' "$LOGCAT_ALL" | grep -A25 -E "Process: $PKG" | grep -E "FATAL|Exception|Process: $PKG" | head -20)"
fi
# ٣) كراش أصلي (native): «Fatal signal 11 (SIGSEGV) … (com.x)». ده اللي كان بيعدّي
#    «مفيش كراش» على وقع حقيقي في مكتبة أصلية (libflutter.so مثلًا).
if [ -z "$CRASH" ]; then
  CRASH="$(printf '%s' "$LOGCAT_ALL" | grep -E "Fatal signal [0-9]+ .*\($PKG\)" | head -5)"
fi
# ٤) تومبستون: سطر Cmdline أو الترويسة >>> pkg <<<
if [ -z "$CRASH" ]; then
  CRASH="$(printf '%s' "$LOGCAT_ALL" | grep -E "Cmdline: $PKG|>>> $PKG <<<" | head -5)"
fi
# ملاحظة: «has died» مش سبب كراش — دي إشعار موت. استخدامها كسبب بيسمّي الكراش
# «قتل من النظام» ويضيّع السبب الحقيقي.
if [ -n "$CRASH" ]; then
  echo "$CRASH"
  adb logcat -d > logcat-smoke.txt 2>/dev/null || true
  echo "SMOKE-CRASH: YES"
  echo "SMOKE-STATUS: CRASHED"
  write_proof CRASHED
  exit 1
fi
echo "SMOKE-CRASH: NO"

# مفيش كراش بس العملية مش موجودة: النظام قتلها (ذاكرة/سكون). ده مش «التطبيق وقع»،
# بس برضه مش نجاح — بنسميه KILLED-BY-SYSTEM عشان مايتلبسش على CRASHED.
if [ -z "$RUNNING" ]; then
  adb logcat -d > logcat-smoke.txt 2>/dev/null || true
  KILL="$(printf '%s' "$LOGCAT_ALL" | grep -E "am_kill.*$PKG|lowmemorykiller.*$PKG|Killing [0-9]+:$PKG" | head -3)"
  if [ -n "$KILL" ]; then
    echo "$KILL"
    echo "SMOKE-STATUS: KILLED-BY-SYSTEM"
    write_proof KILLED_BY_SYSTEM
    echo "::error::النظام قتل عملية التطبيق بعد الفتح — مش كراش، بس مش دليل نجاح"
    exit 1
  fi
  echo "SMOKE-STATUS: NOT-RUNNING"
  write_proof FAIL
  echo "::error::التطبيق مش شغال بعد الفتح (مفيش pid) — شوف logcat-smoke.txt"
  exit 1
fi

# «مفيش كراش» لوحدها مش دليل: ممكن التطبيق يفتح على شاشة بيضا. الفحص ده بيطلب تلات حاجات
# من الشاشة نفسها، ولو واحدة مش موجودة النتيجة «مش متحقق» مش «نجاح».
echo "== ١) الصورة فيها محتوى فعلي؟"
SHOT=shot-smoke-home-clean.png
[ -f "$SHOT" ] || SHOT=shot-smoke-home.png
# اللقطة «النضيفة» بتتصور بعد قفل نوافذ الإذن، ولو الشاشة نامت في اللحظة دي بتطلع سودا.
# بنقارن باللقطة الأولى وناخد اللي فيها محتوى فعلي.
if [ -f shot-smoke-home.png ] && [ "$SHOT" != "shot-smoke-home.png" ]; then
  C1="$(python3 tools/png_colors.py shot-smoke-home-clean.png 2>/dev/null | sed -nE 's/.*COLORS=([0-9]+).*/\1/p')"
  C2="$(python3 tools/png_colors.py shot-smoke-home.png 2>/dev/null | sed -nE 's/.*COLORS=([0-9]+).*/\1/p')"
  case "${C1:-0}" in ''|*[!0-9]*) C1=0;; esac
  case "${C2:-0}" in ''|*[!0-9]*) C2=0;; esac
  if [ "$C1" -le 2 ] && [ "$C2" -gt "$C1" ]; then
    echo "   (اللقطة النضيفة سودا/فاضية — بستخدم اللقطة الأولى)"
    SHOT=shot-smoke-home.png
  fi
fi
# أول فريم بعد التعديل/الفتح ممكن يطلع أسود أو فاضي. بدل الحكم على أول لقطة، بنصوّر
# لحد ٦ مرات وناخد أعلى عدد ألوان — ده اللي بيمنع «شاشة فاضية» على شاشة سليمة.
BEST="$SHOT"; BESTC="$(python3 tools/png_colors.py "$SHOT" 2>/dev/null | sed -nE 's/.*COLORS=([0-9]+).*/\1/p')"
case "${BESTC:-0}" in ''|*[!0-9]*) BESTC=0;; esac
for attempt in 1 2 3 4 5 6; do
  [ "$BESTC" -ge 400 ] && break
  shot "shot-smoke-retry-$attempt.png"
  C="$(python3 tools/png_colors.py "shot-smoke-retry-$attempt.png" 2>/dev/null | sed -nE 's/.*COLORS=([0-9]+).*/\1/p')"
  case "${C:-0}" in ''|*[!0-9]*) C=0;; esac
  echo "   محاولة تصوير $attempt: $C لون"
  if [ "$C" -gt "$BESTC" ]; then BEST="shot-smoke-retry-$attempt.png"; BESTC="$C"; fi
  sleep 3
done
SHOT="$BEST"
echo "   أفضل إطار: $SHOT ($BESTC لون)"
RAW="$(python3 tools/png_colors.py "$SHOT" 2>/dev/null | head -1)"
COLORS="$(printf '%s' "$RAW" | sed -nE 's/.*COLORS=([0-9]+).*/\1/p')"
AREA="$(printf '%s' "$RAW" | sed -nE 's/.*AREA=([0-9.]+).*/\1/p')"
if [ -z "$COLORS" ] && command -v identify >/dev/null 2>&1; then
  COLORS="$(identify -format '%k' "$SHOT" 2>/dev/null | head -1)"
fi
case "$COLORS" in ''|*[!0-9]*) COLORS=0;; esac
case "$AREA" in ''|*[!0-9.]*) AREA=0.000;; esac
echo "   ألوان فريدة: $COLORS · مساحة غير الخلفية: $AREA"
# العدّاد لوحده مؤشر ضعيف على تصميم مسطّح (شاشة سليمة بتطلع ١٧٦ لون). المساحة **أرضية فقط**
# ضد الشاشة الفاضية — مش حكم على التصميم: تصميم كروت بيضا على خلفية فاتحة بيطلع ٠٫٠٨ وهو سليم.
SHOT_OK=0
if [ "$COLORS" -ge 400 ] && python3 -c "import sys; sys.exit(0 if float('$AREA') >= 0.05 else 1)"; then
  SHOT_OK=1
fi

TEXT_MODE="${EMU_TEXT_MODE:-uiautomator}"
echo "== ٢) نص من التطبيق نفسه على الشاشة؟ (الوضع: $TEXT_MODE)"
TEXT_OK=0
if [ "$TEXT_MODE" = "internal" ]; then
  # تطبيقات بترسم بنفسها (Godot · Unity · Flutter) مش بتعمل Views، فـuiautomator أعمى عنها
  # حتى لو الشاشة مليانة كلام. العقد: التطبيق بيطبع «EMU-SCREEN: <اسم الشاشة>» في اللوج
  # بعد ما الشاشة تظهر فعلًا — والأداة بتقبل السطر ده بديل معتمد لشرط النصوص.
  SCREENS="$(printf '%s' "$LOGCAT_ALL" | grep -o 'EMU-SCREEN: .*' | sed 's/EMU-SCREEN: //' | tail -5)"
  TEXTS="$(printf '%s' "$SCREENS" | grep -c . || true)"
  DUMP_PKG="$PKG"
  echo "   بصمة داخلية: $TEXTS سطر · آخرها: $(printf '%s' "$SCREENS" | tail -1)"
  [ "$TEXTS" -ge 1 ] && TEXT_OK=1
else
  DUMP=ui-smoke-clean.xml
  [ -f "$DUMP" ] || DUMP=ui-smoke.xml
  TEXTS="$(grep -o 'text="[^"]*"' "$DUMP" 2>/dev/null | grep -v 'text=""' | wc -l)"
  DUMP_PKG="$(grep -o 'package="[^"]*"' "$DUMP" 2>/dev/null | head -1 | sed 's/package="//;s/"//')"
  echo "   عدد النصوص: $TEXTS · الحزمة في الـdump: ${DUMP_PKG:-none}"
  grep -o 'text="[^"]*"' "$DUMP" 2>/dev/null | grep -v 'text=""' | head -8
  [ "$TEXTS" -ge 3 ] && [ "$DUMP_PKG" = "$PKG" ] && TEXT_OK=1
fi

# بوابة البصمة: «فيه ألوان وفيه نصوص» مش معناها «التطبيق على الشاشة». شاشة خطأ مليانة ألوان
# ونصوص وبتعدّي. الشرط الجديد: لازم نلاقي **علامتين معروفتين من التطبيق نفسه** على الشاشة،
# ومفيش أي نص خطأ/استثناء. لو أي واحد ناقص، النتيجة فشل مش نجاح.
echo "== ٢ب) بصمة الشاشة ونصوص الخطأ"
DUMP_FP="${DUMP:-ui-smoke.xml}"
# العلامات: SMOKE_MARKERS من الـworkflow (مفصولة بفاصلة) لو موجودة، وإلا اسم التطبيق من الـAPK.
# الأداة مشتركة بين تطبيقات كتير، فقائمة علامات تطبيق معيّن مش تنفع تكون الافتراضي للكل.
if [ -n "${SMOKE_MARKERS:-}" ]; then
  IFS=',' read -r -a MARKERS <<< "$SMOKE_MARKERS"
  NEED_FP=2
else
  APP_LABEL="$(printf '%s' "$BADGING_FULL" | grep -oE "application-label:'[^']*'" | head -1 | sed -E "s/application-label:'([^']*)'/\1/")"
  MARKERS=("${APP_LABEL:-}")
  NEED_FP=1
fi
FP=0; FPLIST=""
for m in "${MARKERS[@]}"; do
  if grep -q "text=\"[^\"]*${m}" "$DUMP_FP" 2>/dev/null; then FP=$((FP+1)); FPLIST="${FPLIST}${m}، "; fi
done
BAD="$(grep -o 'text="[^"]*"' "$DUMP_FP" 2>/dev/null | grep -iE "isn't responding|not responding|has stopped|لا يستجيب|توقف التطبيق|force close|FATAL EXCEPTION|Unfortunately" | head -3 | tr '\n' ' ')"
echo "   بصمة معروفة: $FP من $NEED_FP مطلوبة (${FPLIST:-لا شيء})"
echo "   نصوص خطأ على الشاشة: ${BAD:-لا شيء}"
if [ -n "$BAD" ]; then
  echo "SMOKE-STATUS: ERROR-SCREEN"
  echo "::error::شاشة التطبيق فيها نص خطأ/استثناء — ده مش نجاح مهما كانت الألوان"
  write_proof FAIL
  exit 1
fi
if [ "$FP" -lt "$NEED_FP" ]; then
  echo "SMOKE-STATUS: NO-FINGERPRINT"
  echo "::error::مفيش علامتين معروفتين من التطبيق على الشاشة — مش قادر أثبت إن دي شاشة التطبيق الحقيقية"
  write_proof NOT_VERIFIED
  exit 1
fi

echo "== ٣) الـactivity اللي في المقدمة بتاعة التطبيق؟"
FG="$(adb shell dumpsys activity activities 2>/dev/null | tr -d '\r' | grep -m3 -E 'topResumedActivity|ResumedActivity' | head -3)"
echo "   $FG"
FG_OK=0
printf '%s' "$FG" | grep -q "$PKG" && FG_OK=1

echo "SMOKE-SHOT-COLORS: $COLORS"
echo "SMOKE-SHOT-AREA: $AREA"
echo "SMOKE-APP-TEXT: $TEXTS nodes (package ${DUMP_PKG:-none}) · mode ${TEXT_MODE:-uiautomator}"
echo "SMOKE-FOREGROUND: $([ "$FG_OK" = 1 ] && echo app || echo not-app)"
if [ "$SHOT_OK" = 1 ] && [ "$TEXT_OK" = 1 ] && [ "$FG_OK" = 1 ] && [ "$FP" -ge "$NEED_FP" ] && [ -z "$BAD" ]; then
  echo "SMOKE: PASS ($PKG — صورة فيها $COLORS لون و$AREA مساحة غير الخلفية، $TEXTS نص من التطبيق، والـactivity بتاعته في المقدمة، ومفيش كراش)"
  write_proof PASS
else
  REASONS=""
  [ "$SHOT_OK" = 1 ] || REASONS="$REASONS الصورة فاضية/بلا محتوى($COLORS لون · مساحة $AREA);"
  [ "$TEXT_OK" = 1 ] || REASONS="$REASONS نص التطبيق مش ظاهر($TEXTS);"
  [ "$FG_OK" = 1 ] || REASONS="$REASONS المقدمة مش التطبيق;"
  [ "$FP" -ge "$NEED_FP" ] || REASONS="$REASONS بصمة الشاشة ناقصة($FP);"
  echo "SMOKE: NOT VERIFIED —$REASONS"
  write_proof NOT_VERIFIED
  adb logcat -d > logcat-smoke.txt 2>/dev/null || true
  exit 1
fi
