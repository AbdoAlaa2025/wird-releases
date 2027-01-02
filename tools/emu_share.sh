#!/usr/bin/env bash
# 536: يفتح كارت الدعوة جوه التطبيق، يتأكد إن الـ١٥ جملة ظاهرة في الشيبس، يضغط «شارك»،
# ويشوف اللي اتفتح: لازم يكون SEND فيه صورة (typ=image/png) ونص مع بعض.
set -u
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell svc power stayon true >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
[ -f app.apk ] || { echo "::error::مفيش app.apk"; exit 1; }
adb install -r app.apk || { echo "::error::التركيب فشل"; exit 1; }
adb shell pm grant com.aladdinadv.wird android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell am force-stop com.aladdinadv.wird >/dev/null 2>&1 || true
adb logcat -c 2>/dev/null || true
adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 14
OUTDIR=. python3 tools/emu_share.py || echo "::warning::سكربت الشير مكملش"
adb logcat -d -v brief > logcat-share.txt 2>/dev/null || true
echo "=== SEND intents seen ==="
grep -a 'act=android.intent.action.SEND' logcat-share.txt | head -6 | cut -c1-300
echo "=== errors ==="
grep -ai 'com.aladdinadv.wird' logcat-share.txt | grep -aiE 'exception|fatal' | head -8 | cut -c1-200
