#!/usr/bin/env bash
# عدّ الودجتات بعد تصغير الكثافة **قبل** فتح المنتقي (المحاولة السابقة غيّرتها والمنتقي مفتوح فخرجنا من القايمة).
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
sleep 10
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 3
OUTDIR=. python3 tools/emu_wfit2.py || echo "::warning::العدّ مكملش"
adb shell wm density reset >/dev/null 2>&1 || true
adb exec-out screencap -p > shot-wfit2.png 2>/dev/null || true
