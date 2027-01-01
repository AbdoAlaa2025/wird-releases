#!/usr/bin/env bash
# فحص دخان لأي تطبيق: يتركّب، يفتح، يتصوّر، ونتأكد إنه مكراشش.
# مش خاص بوِرد — بياخد اسم الحزمة من الـAPK نفسه، فبيشتغل على أي نسخة تتبعتله.
set -u
fail() { echo "::error::$1"; exit 1; }

adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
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
BADGING="$("$AAPT2" dump badging app.apk 2>/dev/null | head -1)"
echo "$BADGING"
PKG="$(printf '%s' "$BADGING" | sed -nE "s/^package: name='([^']+)'.*/\1/p")"
[ -n "$PKG" ] || fail "مش قادر أقرا اسم الحزمة من الـAPK"
echo "SMOKE-PKG: $PKG"

adb install -r app.apk || fail "التركيب فشل"
# إذن الإشعارات (أندرويد 13+): منحة صريحة أحسن من نقر النافذة، والنافذة كانت بتقعد فوق الشاشة الرئيسية
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true

echo "== فتح التطبيق"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 \
  || adb shell monkey -p "$PKG" 1 >/dev/null 2>&1 \
  || echo "monkey فشل — هنجرب أمر فتح صريح"

sleep 12
adb exec-out screencap -p > shot-smoke-home.png 2>/dev/null || true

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
adb exec-out screencap -p > shot-smoke-home-clean.png 2>/dev/null || true
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui-smoke-clean.xml >/dev/null 2>&1 || true
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
adb pull /sdcard/ui.xml ui-smoke.xml >/dev/null 2>&1 || true
echo "== نص الشاشة:"
grep -o 'text="[^"]*"' ui-smoke.xml 2>/dev/null | grep -v 'text=""' | head -25 || true

echo "== هل التطبيق شغال؟"
RUNNING="$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')"
echo "SMOKE-PID: ${RUNNING:-none}"

echo "== كراش في اللوج؟ (عملية التطبيق بس)"
CRASH=""
if [ -n "$RUNNING" ]; then
  CRASH="$(adb logcat -d --pid="$RUNNING" 2>/dev/null | grep -A25 -E 'FATAL EXCEPTION' | head -30)"
fi
if [ -z "$CRASH" ]; then
  # احتياطي: لو العملية ماتت، بنشوف هل اللوج بيقول إن هي اللي وقعت
  CRASH="$(adb logcat -d 2>/dev/null | grep -A25 -E "Process: $PKG" | grep -E "FATAL|Exception|Process: $PKG" | head -20)"
fi
if [ -n "$CRASH" ]; then
  echo "$CRASH"
  adb logcat -d > logcat-smoke.txt 2>/dev/null || true
  echo "SMOKE-CRASH: YES"
  exit 1
fi
echo "SMOKE-CRASH: NO"

if [ -z "$RUNNING" ]; then
  adb logcat -d > logcat-smoke.txt 2>/dev/null || true
  fail "التطبيق مش شغال بعد الفتح (مفيش pid) — شوف logcat-smoke.txt"
fi

# «مفيش كراش» لوحدها مش دليل: ممكن التطبيق يفتح على شاشة بيضا. الفحص ده بيطلب تلات حاجات
# من الشاشة نفسها، ولو واحدة مش موجودة النتيجة «مش متحقق» مش «نجاح».
echo "== ١) الصورة فيها محتوى فعلي؟"
SHOT=shot-smoke-home-clean.png
[ -f "$SHOT" ] || SHOT=shot-smoke-home.png
COLORS="$(python3 tools/png_colors.py "$SHOT" 2>/dev/null | head -1)"
if [ -z "$COLORS" ] && command -v identify >/dev/null 2>&1; then
  COLORS="$(identify -format '%k' "$SHOT" 2>/dev/null | head -1)"
fi
case "$COLORS" in ''|*[!0-9]*) COLORS=0;; esac
echo "   ألوان فريدة في اللقطة: $COLORS"
[ "$COLORS" -ge 500 ] && SHOT_OK=1 || SHOT_OK=0

echo "== ٢) نص من التطبيق نفسه على الشاشة؟"
DUMP=ui-smoke-clean.xml
[ -f "$DUMP" ] || DUMP=ui-smoke.xml
TEXTS="$(grep -o 'text="[^"]*"' "$DUMP" 2>/dev/null | grep -v 'text=""' | wc -l)"
DUMP_PKG="$(grep -o 'package="[^"]*"' "$DUMP" 2>/dev/null | head -1 | sed 's/package="//;s/"//')"
echo "   عدد النصوص: $TEXTS · الحزمة في الـdump: ${DUMP_PKG:-none}"
grep -o 'text="[^"]*"' "$DUMP" 2>/dev/null | grep -v 'text=""' | head -8
TEXT_OK=0
[ "$TEXTS" -ge 3 ] && [ "$DUMP_PKG" = "$PKG" ] && TEXT_OK=1

echo "== ٣) الـactivity اللي في المقدمة بتاعة التطبيق؟"
FG="$(adb shell dumpsys activity activities 2>/dev/null | tr -d '\r' | grep -m3 -E 'topResumedActivity|ResumedActivity' | head -3)"
echo "   $FG"
FG_OK=0
printf '%s' "$FG" | grep -q "$PKG" && FG_OK=1

# خطوة اختيارية: دوس على نص معيّن (زي تاب الإعدادات) وصوّر الشاشة اللي بعده
if [ -n "${SMOKE_TAP_TEXT:-}" ]; then
  echo "== دوس على \"$SMOKE_TAP_TEXT\" وصوّر"
  for i in 1 2 3 4 5 6; do
    dump ui-tap-$i.xml
    T="$(hit ui-tap-$i.xml "$SMOKE_TAP_TEXT")"
    [ -n "$T" ] && { adb shell input tap $T; sleep 4; adb exec-out screencap -p > shot-smoke-after-tap.png 2>/dev/null; break; }
    sleep 2
  done
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml ui-smoke-after-tap.xml >/dev/null 2>&1 || true
  echo "== نص الشاشة بعد الدوس:"
  grep -o 'text="[^"]*"' ui-smoke-after-tap.xml 2>/dev/null | grep -v 'text=""' | head -25
fi

echo "SMOKE-SHOT-COLORS: $COLORS"
echo "SMOKE-APP-TEXT: $TEXTS nodes (package ${DUMP_PKG:-none})"
echo "SMOKE-FOREGROUND: $([ "$FG_OK" = 1 ] && echo app || echo not-app)"
if [ "$SHOT_OK" = 1 ] && [ "$TEXT_OK" = 1 ] && [ "$FG_OK" = 1 ]; then
  echo "SMOKE: PASS ($PKG — صورة فيها $COLORS لون، $TEXTS نص من التطبيق، والـactivity بتاعته في المقدمة، ومفيش كراش)"
else
  REASONS=""
  [ "$SHOT_OK" = 1 ] || REASONS="$REASONS الصورة فاضية/بلا محتوى($COLORS لون);"
  [ "$TEXT_OK" = 1 ] || REASONS="$REASONS نص التطبيق مش ظاهر($TEXTS);"
  [ "$FG_OK" = 1 ] || REASONS="$REASONS المقدمة مش التطبيق;"
  echo "SMOKE: NOT VERIFIED —$REASONS"
  adb logcat -d > logcat-smoke.txt 2>/dev/null || true
  exit 1
fi
