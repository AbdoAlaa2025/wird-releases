#!/usr/bin/env bash
# فحص كامل على المحاكي. set -u بس بدون pipefail: grep -q مع pipefail بيرجّع 141 بسبب SIGPIPE وبيوقف الفحص غلط.
set -u
fail() { echo "::error::$1"; exit 1; }

adb wait-for-device
adb shell settings put global hide_error_dialogs 1

echo "== الترقية من 519 (النسخة اللي على الفلاشة/الموبايل) للنسخة الجديدة"
curl -sL -o prev.apk "https://github.com/AbdoAlaa2025/wird-releases/releases/download/v0.47.69-vc519/wird-519-signed.apk" || fail "تنزيل 519 فشل"
adb install -r prev.apk || fail "تركيب 519 فشل"
adb shell dumpsys package com.aladdinadv.wird > p519.txt 2>&1
echo "   قبل الترقية: $(grep -m1 versionCode p519.txt | tr -d '\r')"
adb install -r app.apk || fail "الترقية فشلت — يعني النسخة الجديدة مش بتركب فوق 519"
adb shell dumpsys package com.aladdinadv.wird > pkg.txt 2>&1
echo "   بعد الترقية: $(grep -m1 versionCode pkg.txt | tr -d '\r')"
echo "   firstInstallTime: $(grep -m1 firstInstallTime pkg.txt | tr -d '\r')"
echo "   lastUpdateTime:   $(grep -m1 lastUpdateTime pkg.txt | tr -d '\r')"
grep -q "versionCode=${EXPECTED_VC:-521}" pkg.txt || fail "النسخة المثبتة مش ${EXPECTED_VC:-521} بعد الترقية"
adb shell pm list packages > pkgs.txt 2>&1
grep -q "package:com.aladdinadv.wird" pkgs.txt || fail "الحزمة مش متثبتة"

adb shell dumpsys package com.aladdinadv.wird > pkg.txt 2>&1
echo "== version: $(grep -m1 versionCode pkg.txt | tr -d '\r') / $(grep -m1 versionName pkg.txt | tr -d '\r')"
echo "== boot receivers: $(grep -c BOOT_COMPLETED pkg.txt)"
adb shell dumpsys appwidget > aw-before.txt 2>&1
echo "== appwidget refs before: $(grep -c 'com.aladdinadv.wird' aw-before.txt)"

adb logcat -c
adb shell am start -W -n com.aladdinadv.wird/com.aladdinadv.wird.MainActivity || adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1
sleep 25
adb exec-out screencap -p > shot-1-launch.png

echo "== crash check"
adb logcat -d > log-launch.txt 2>&1
if grep -q "FATAL EXCEPTION" log-launch.txt; then
  echo "::error::التطبيق كراش"; grep -A15 "FATAL EXCEPTION" log-launch.txt | head -60; exit 1
fi
grep -q "ANR in com.aladdinadv.wird" log-launch.txt && fail "ANR"

adb shell dumpsys activity activities > acts.txt 2>&1
echo "== foreground: $(grep -m1 topResumedActivity acts.txt | tr -d '\r')"
grep -q "com.aladdinadv.wird" acts.txt || fail "التطبيق مش في المقدمة"

echo "== شاشة تانية"; adb shell input tap 540 2200; sleep 6; adb exec-out screencap -p > shot-2-tab.png
adb shell input keyevent 4; sleep 2

echo "== إثبات إن الفحص بقى بيحصل عند الفتح (مش بعد ٦ ساعات)"
adb root >/dev/null 2>&1 || true; sleep 3; adb wait-for-device
PREFS=/data/data/com.aladdinadv.wird/shared_prefs
adb shell am force-stop com.aladdinadv.wird; sleep 1
adb shell "ls $PREFS" > prefs-list.txt 2>&1 || true
adb shell "cat $PREFS/*.xml" > prefs-before.txt 2>&1 || true
echo "   before: $(grep -o 'name=\"last_check_ms\">[0-9]*' prefs-before.txt | head -1)"
OLD=$(( $(date +%s) * 1000 - 60000 ))
adb shell "sed -i 's/name=\"last_check_ms\">[0-9]*/name=\"last_check_ms\">$OLD/' $PREFS/*.xml" >/dev/null 2>&1 || echo "   ::warning::مقدرتش أكتب في التفضيلات"
echo "   stamped one minute ago: $(adb shell "cat $PREFS/*.xml" | grep -o 'name=\"last_check_ms\">[0-9]*' | head -1)"
adb shell am force-stop com.aladdinadv.wird; sleep 1
adb shell am start -W -n com.aladdinadv.wird/com.aladdinadv.wird.MainActivity >/dev/null 2>&1
sleep 15
AFTER=$(adb shell "cat $PREFS/*.xml" | grep -o 'name=\"last_check_ms\">[0-9]*' | head -1)
echo "   after opening the app: $AFTER"
echo "$AFTER" > updater-open-check.txt
echo "   (لو الرقم اتغيّر بعد الفتح، يعني الفحص حصل رغم إن آخر فحص كان قبل دقيقة)"

echo "== محاولة تحط ودجت على الشاشة الرئيسية"
adb shell cmd appwidget grantbind --package com.aladdinadv.wird --user 0 >/dev/null 2>&1 || true
python3 tools/emu_add_widget.py || echo "::warning::تحطيط الودجت ما كملش - شوف اللقطات"

echo "== تحطيط الودجتات الخمسة المعدّلة واحد واحد"
WIDGETS="${WIDGETS:-}" OUTDIR=. python3 tools/emu_place_widgets.py || echo "::warning::بعض الودجتات ما اتحطتش - شوف اللقطات"

echo "== ريستارت الجهاز وفحص تسجيل الودجت بعده"
adb reboot || true
sleep 90
adb wait-for-device
sleep 45
adb exec-out screencap -p > shot-5-after-boot-home.png
adb shell dumpsys appwidget > aw-after-boot.txt 2>&1
echo "== appwidget refs after boot: $(grep -c 'com.aladdinadv.wird' aw-after-boot.txt)"
grep -q "com.aladdinadv.wird" aw-after-boot.txt || fail "الودجت مش متسجلة بعد الريستارت"

adb logcat -c
adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 20
adb exec-out screencap -p > shot-3-after-boot.png
adb logcat -d > log-after.txt 2>&1
grep -q "FATAL EXCEPTION" log-after.txt && fail "كراش بعد الريستارت"
grep -E "E/AndroidRuntime|E/ActivityManager.*com.aladdinadv.wird" log-after.txt | head -30 || true
echo "EMU: PASS"
