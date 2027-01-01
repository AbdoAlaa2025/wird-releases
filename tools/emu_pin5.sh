#!/usr/bin/env bash
set -u
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell settings put secure immersive_mode_confirmations confirmed >/dev/null 2>&1 || true
adb shell svc power stayon true >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
[ -f app.apk ] || { echo "::error::مفيش app.apk"; exit 1; }
adb install -r app.apk || { echo "::error::التركيب فشل"; exit 1; }
for P in POST_NOTIFICATIONS ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION; do adb shell pm grant com.aladdinadv.wird android.permission.$P >/dev/null 2>&1 || true; done
adb logcat -c >/dev/null 2>&1 || true
OUTDIR=. python3 tools/emu_pin5.py || echo "::warning::مسار التثبيت مكملش"
adb exec-out screencap -p > shot-pin5-final.png 2>/dev/null || true
adb logcat -d -v brief > logcat-pin5.txt 2>/dev/null || true
