#!/usr/bin/env bash
# فحص كامل على المحاكي. بيشتغل من الوركفلو بأمر واحد لأن runner بيقسّم الـscript سطر سطر.
set -uo pipefail
adb wait-for-device
adb shell settings put global hide_error_dialogs 1
adb install -r app.apk || { echo "::error::التركيب فشل"; exit 1; }
adb shell pm list packages | tr -d '\r' | grep -q "package:com.aladdinadv.wird" || { echo "::error::الحزمة مش متثبتة"; exit 1; }
echo "== version"; adb shell dumpsys package com.aladdinadv.wird | grep -E "versionCode|versionName" | head -2
echo "== providers before"; adb shell dumpsys appwidget > aw-before.txt; echo "refs=$(grep -c 'com.aladdinadv.wird' aw-before.txt || true)"
echo "== boot receivers: $(adb shell dumpsys package com.aladdinadv.wird | grep -c 'BOOT_COMPLETED' || true)"
adb logcat -c
adb shell am start -W -n com.aladdinadv.wird/com.aladdinadv.wird.MainActivity || adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1
sleep 25
adb exec-out screencap -p > shot-1-launch.png
echo "== crash check"
if adb logcat -d | grep -qE "FATAL EXCEPTION"; then
  echo "::error::التطبيق كراش"; adb logcat -d | grep -A15 "FATAL EXCEPTION" | head -60; exit 1
fi
if adb logcat -d | grep -qE "ANR in com.aladdinadv.wird"; then echo "::error::ANR"; exit 1; fi
echo "== foreground"; adb shell dumpsys activity activities | tr -d '\r' | grep -E "mResumedActivity|topResumedActivity" | head -3
adb shell dumpsys activity activities | tr -d '\r' | grep -q "com.aladdinadv.wird" || { echo "::error::التطبيق مش في المقدمة"; exit 1; }
echo "== شاشة تانية"; adb shell input tap 540 2200; sleep 6; adb exec-out screencap -p > shot-2-tab.png
adb shell input keyevent 4; sleep 2
echo "== محاولة تحط ودجت على الشاشة الرئيسية"
adb shell cmd appwidget grantbind --package com.aladdinadv.wird --user 0 || true
python3 tools/emu_add_widget.py || echo "::warning::تحطيط الودجت ما كملش - شوف اللقطات"
echo "== ريستارت الجهاز وفحص تسجيل الودجت بعده"
adb reboot || true
sleep 90
adb wait-for-device
sleep 45
adb shell dumpsys appwidget > aw-after-boot.txt
echo "providers after boot: $(grep -c 'com.aladdinadv.wird' aw-after-boot.txt || true)"
grep -q "com.aladdinadv.wird" aw-after-boot.txt || { echo "::error::الودجت مش متسجلة بعد الريستارت"; exit 1; }
adb exec-out screencap -p > shot-5-after-boot-home.png
adb logcat -c
adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1 >/dev/null
sleep 20
adb exec-out screencap -p > shot-3-after-boot.png
if adb logcat -d | grep -qE "FATAL EXCEPTION"; then echo "::error::كراش بعد الريستارت"; exit 1; fi
adb logcat -d | grep -E "E/AndroidRuntime|E/ActivityManager.*com.aladdinadv.wird" | head -30 || true
echo "EMU: PASS"
