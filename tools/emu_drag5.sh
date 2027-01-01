#!/usr/bin/env bash
# يركّب كل ودجت من الخمسة على الشاشة الرئيسية بسحب حقيقي، بلقطة ونصوص لكل واحد.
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
echo "== اختبار قدرة سحب: $(adb shell input motionevent 2>&1 | head -2)"
OUTDIR=. python3 tools/emu_drag5.py || echo "::warning::السحب مكملش"
adb exec-out screencap -p > shot-drag-final.png 2>/dev/null || true
adb logcat -d -v brief > logcat-drag.txt 2>/dev/null || true
echo "== لوج عن ودجتات وِرد:"
grep -ai 'com.aladdinadv.wird' logcat-drag.txt | grep -aiE 'appwidget|widget|error|exception' | head -20 | cut -c1-200
adb shell wm density reset >/dev/null 2>&1 || true
