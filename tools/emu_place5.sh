#!/usr/bin/env bash
# يركّب ودجتات وِرد على الشاشة الرئيسية واحد واحد بلقطة لكل واحد، ويتأكد إن المحتوى حقيقي.
set -u
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell svc power stayon true >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
[ -f app.apk ] || { echo "::error::مفيش app.apk"; exit 1; }
adb install -r app.apk || { echo "::error::التركيب فشل"; exit 1; }
adb shell pm grant com.aladdinadv.wird android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 12
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 4
adb logcat -c 2>/dev/null || true
OUTDIR=. python3 tools/emu_place5.py || echo "::warning::التركيب مكملش"
adb exec-out screencap -p > shot-place-final.png 2>/dev/null || true
adb logcat -d -v brief > logcat-place.txt 2>/dev/null || true
echo "== لوج عن ودجتات وِرد:"
grep -ai 'com.aladdinadv.wird' logcat-place.txt | grep -aiE 'appwidget|widget|error|exception' | head -20 | cut -c1-200
adb shell wm density reset >/dev/null 2>&1 || true
