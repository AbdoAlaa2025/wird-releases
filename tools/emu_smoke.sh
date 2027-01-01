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

PKG="$(/usr/local/lib/android/sdk/build-tools/*/aapt2 dump badging app.apk 2>/dev/null | sed -nE "s/^package: name='([^']+)'.*/\1/p" | head -1)"
[ -n "$PKG" ] || PKG="$(aapt2 dump badging app.apk 2>/dev/null | sed -nE "s/^package: name='([^']+)'.*/\1/p" | head -1)"
[ -n "$PKG" ] || fail "مش قادر أقرا اسم الحزمة من الـAPK"
echo "SMOKE-PKG: $PKG"
aapt2 dump badging app.apk 2>/dev/null | head -1 || true

adb install -r app.apk || fail "التركيب فشل"
adb logcat -c >/dev/null 2>&1 || true

echo "== فتح التطبيق"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 \
  || adb shell monkey -p "$PKG" 1 >/dev/null 2>&1 \
  || echo "monkey فشل — هنجرب أمر فتح صريح"

sleep 12
adb exec-out screencap -p > shot-smoke-home.png 2>/dev/null || true
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
adb pull /sdcard/ui.xml ui-smoke.xml >/dev/null 2>&1 || true
echo "== نص الشاشة:"
grep -o 'text="[^"]*"' ui-smoke.xml 2>/dev/null | grep -v 'text=""' | head -25 || true

echo "== هل التطبيق شغال؟"
RUNNING="$(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r')"
echo "SMOKE-PID: ${RUNNING:-none}"

echo "== كراش في اللوج؟"
CRASH="$(adb logcat -d 2>/dev/null | grep -E "FATAL EXCEPTION|AndroidRuntime.*$PKG|Process: $PKG" | head -20)"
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
echo "SMOKE: PASS ($PKG شغال، مفيش كراش)"
