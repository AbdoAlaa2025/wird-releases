#!/usr/bin/env bash
# إثبات ستايل «زجاج لامع»: بيمشي نفس المسار اللي بيمشيه المستخدم
# (الإعدادات ← ثيمات ← شكل الأيقونات ← زجاج لامع)، وبيسجّل اللي التطبيق نفسه بيقوله،
# وبعدها يرجع للرئيسية ويصوّرها. الفحص مابيقولش «نجاح» غير لو التطبيق كتب «المطبّق الآن: زجاج لامع».
set -u
fail() { echo "::error::$1"; exit 1; }

adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

[ -f app.apk ] || fail "مفيش app.apk"
AAPT2="$(ls -d /usr/local/lib/android/sdk/build-tools/*/aapt2 2>/dev/null | sort -V | tail -1)"
[ -n "$AAPT2" ] && [ -x "$AAPT2" ] || AAPT2="$(command -v aapt2 2>/dev/null || true)"
[ -n "$AAPT2" ] || fail "مفيش aapt2"
BADGING="$("$AAPT2" dump badging app.apk 2>/dev/null | head -1)"
PKG="$(printf '%s' "$BADGING" | sed -nE "s/^package: name='([^']+)'.*/\1/p")"
[ -n "$PKG" ] || fail "مش قادر أقرا اسم الحزمة"
echo "GLASS-PKG: $PKG"
echo "== sha256: $(sha256sum app.apk | cut -d' ' -f1)"

adb install -r app.apk || fail "التركيب فشل"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || adb shell monkey -p "$PKG" 1 >/dev/null 2>&1
sleep 14

dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$1" >/dev/null 2>&1; }
probe() { python3 tools/ui_probe.py "$@"; }

# نوافذ الإذن بتقعد فوق الشاشة وتخفي التاب، فبنقفلها الأول
for round in 1 2 3; do
  dump /tmp/perm-$round.xml
  T=""
  for L in 'Allow' 'السماح' 'While using the app' 'أثناء استخدام التطبيق' 'OK' 'حسنًا' 'Got it' 'تم' 'Skip' 'تخطي'; do
    T="$(probe /tmp/perm-$round.xml tap "$L" 2>/dev/null)"; [ -n "$T" ] && break
  done
  [ -z "$T" ] && break
  echo "   قفلت نافذة عند $T"; adb shell input tap $T; sleep 3
done

tap_needle() {
  local i=0 n=${2:-3} xy
  while [ $i -lt $n ]; do
    dump /tmp/u.xml
    xy="$(probe /tmp/u.xml tap "$1" 2>/dev/null)"
    if [ -n "$xy" ]; then echo "== دوس «$1» عند $xy"; adb shell input tap $xy; return 0; fi
    i=$((i+1)); sleep 2
  done
  return 1
}

echo "== المسار: الإعدادات ← ثيمات ← شكل الأيقونات ← زجاج لامع"
tap_needle "الإعدادات" 3 || fail "مش لاقي تاب الإعدادات"
sleep 4
tap_needle "ثيمات" 4 || fail "مش لاقي زر ثيمات في الإعدادات"
sleep 4

FOUND=no
for i in $(seq 1 10); do
  dump /tmp/u.xml
  if probe /tmp/u.xml has "شكل الأيقونات"; then FOUND=yes; break; fi
  adb shell input swipe 540 1900 540 900 300 >/dev/null 2>&1; sleep 2
done
[ "$FOUND" = yes ] || fail "مش لاقي كارت «شكل الأيقونات» في صفحة الثيمات"
echo "GLASS-CARD: found"

ROWY=""
for L in 'زجاج سائل' 'ثلاثي الأبعاد' 'صلصال ناعم' 'تدرج شبكي' 'ثنائي اللون ناعم'; do
  B="$(probe /tmp/u.xml bounds "$L" 2>/dev/null)"
  if [ -n "$B" ]; then set -- $B; ROWY=$(( ($2 + $4) / 2 )); echo "== صف الأيقونات عند y=$ROWY (من «$L»)"; break; fi
done
[ -n "$ROWY" ] || fail "مش لاقي صف أشكال الأيقونات على الشاشة"

GOT=no
for i in $(seq 1 25); do
  dump /tmp/u.xml
  if probe /tmp/u.xml has "زجاج لامع"; then GOT=yes; break; fi
  adb shell input swipe 950 $ROWY 120 $ROWY 250 >/dev/null 2>&1; sleep 1
done
[ "$GOT" = yes ] || fail "مش لاقي «زجاج لامع» في الصف بعد ٢٥ سحبة"
echo "GLASS-TILE: found"
tap_needle "زجاج لامع" 3 || fail "مش قادر أدوس على «زجاج لامع»"
sleep 3

adb exec-out screencap -p > shot-glass-picker.png 2>/dev/null || true
dump ui-glass-picker.xml
APPLIED=no
if probe ui-glass-picker.xml has "المطبّق الآن: زجاج لامع"; then APPLIED=yes; fi
echo "GLASS-APPLIED: $APPLIED"
echo "== اللي التطبيق بيقوله دلوقتي:"; probe ui-glass-picker.xml texts 2>/dev/null | grep -E 'المطبّق الآن|زجاج' | head -5

adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1; sleep 2
adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1; sleep 4
adb exec-out screencap -p > shot-glass-home.png 2>/dev/null || true
dump ui-glass-home.xml
echo "== نص الرئيسية:"; probe ui-glass-home.xml texts 2>/dev/null | head -20

RUNNING="$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')"
echo "GLASS-PID: ${RUNNING:-none}"
CRASH="$(adb logcat -d 2>/dev/null | grep -A20 -E "FATAL EXCEPTION" | grep -E "Process: $PKG|FATAL" | head -5)"
[ -n "$CRASH" ] && { echo "$CRASH"; echo "GLASS-CRASH: YES"; exit 1; }
echo "GLASS-CRASH: NO"
[ -n "$RUNNING" ] || fail "التطبيق مش شغال في الآخر"
[ "$APPLIED" = yes ] || fail "الستايل مااتطبقش: التطبيق مقلش «المطبّق الآن: زجاج لامع»"
COLORS="$(python3 tools/png_colors.py shot-glass-home.png 2>/dev/null | head -1)"
echo "GLASS-SHOT-COLORS: ${COLORS:-?}"
echo "GLASS: PASS ($PKG — الستايل اتطبق من الشاشة نفسها، والرئيسية اتصوّرت)"
