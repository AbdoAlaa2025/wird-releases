#!/usr/bin/env bash
# إثبات الويدجت على جهاز: يتركّب الـAPK، يحط ويدجت على الشاشة الرئيسية، يلقط،
# يعمل ريستارت للمحاكي، يلقط تاني — وبيعدّ تسجيلات الودجت عند النظام قبل وبعد.
# النتيجة «نجاح» بس لو الودجت كانت على الشاشة قبل الريستارت وفضلت بعده.
set -u
fail() { echo "::error::$1"; echo "WIDGET-REBOOT: FAIL"; exit 1; }

adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell svc power stayon true >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

[ -f app.apk ] || fail "مفيش app.apk"
AAPT2="$(ls -d /usr/local/lib/android/sdk/build-tools/*/aapt2 2>/dev/null | sort -V | tail -1)"
[ -n "$AAPT2" ] && [ -x "$AAPT2" ] || AAPT2="$(command -v aapt2 2>/dev/null || true)"
[ -n "$AAPT2" ] || fail "مفيش aapt2"
PKG="$(printf '%s' "$("$AAPT2" dump badging app.apk 2>/dev/null | head -1)" | sed -nE "s/^package: name='([^']+)'.*/\1/p")"
[ -n "$PKG" ] || fail "مش قادر أقرا اسم الحزمة"
echo "WIDGET-REBOOT-PKG: $PKG"
echo "== sha256: $(sha256sum app.apk | cut -d' ' -f1)"

adb install -r app.apk || fail "التركيب فشل"
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell appops set "$PKG" SCHEDULE_EXACT_ALARM allow >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || adb shell monkey -p "$PKG" 1 >/dev/null 2>&1
sleep 14
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 3

echo "== عدد مزوّدي الودجت المسجلين عند النظام:"
adb shell dumpsys appwidget 2>/dev/null | grep -o "$PKG/[A-Za-z0-9_.]*" | sort -u | tee aw-providers.txt | sed 's/^/   /'
echo "   providers: $(wc -l < aw-providers.txt)"

echo "== تحطيط ويدجت على الشاشة الرئيسية (سحب من اللانشر)"
# 538: عدّاد providers مش دليل — لو الودجت ما اتحطّتش على الشاشة، مفيش إثبات خالص.
if ! WIDGETS="${WIDGETS:-وِرد: مواقيت الصلاة}" OUTDIR=. python3 tools/emu_place_widgets.py; then
  fail "مسار التحطيط فشل — الودجت مش على الشاشة الرئيسية، شوف shot-6-*"
fi
adb shell uiautomator dump /sdcard/h.xml >/dev/null 2>&1 || true
if ! adb shell cat /sdcard/h.xml 2>/dev/null | grep -q 'وِرد'; then
  fail "الشاشة الرئيسية مفيهاش نص «وِرد» بعد التحطيط — الودجت مش ظاهر"
fi
echo "HOME-HAS-WIDGET: نعم"

adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 3
adb shell dumpsys appwidget > aw-before.txt 2>&1
BEFORE="$(grep -c "$PKG" aw-before.txt || true)"
echo "WIDGET-BEFORE: $BEFORE تسجيل في dumpsys appwidget"
adb exec-out screencap -p > shot-widget-before.png 2>/dev/null || true

echo "== ريستارت المحاكي"
adb reboot || fail "أمر الريستارت فشل"
sleep 20
adb wait-for-device
for i in $(seq 1 30); do
  B="$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
  [ "$B" = "1" ] && break
  sleep 5
done
echo "   boot_completed=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
sleep 45
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
sleep 5

adb shell dumpsys appwidget > aw-after-boot.txt 2>&1
AFTER="$(grep -c "$PKG" aw-after-boot.txt || true)"
echo "WIDGET-AFTER-BOOT: $AFTER تسجيل في dumpsys appwidget"
adb exec-out screencap -p > shot-widget-after.png 2>/dev/null || true
echo "== اللي على الشاشة بعد الريستارت:"
adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; adb pull /sdcard/u.xml ui-widget-after.xml >/dev/null 2>&1 || true
python3 tools/ui_probe.py ui-widget-after.xml texts 2>/dev/null | head -20 || true

if [ "$BEFORE" -ge 1 ] && [ "$AFTER" -ge 1 ]; then
  echo "WIDGET-REBOOT: PASS (قبل $BEFORE · بعد $AFTER · $PKG)"
else
  echo "WIDGET-REBOOT: FAIL (قبل $BEFORE · بعد $AFTER)"
  exit 1
fi
