#!/usr/bin/env bash
# 535: يثبّت النسخة، يحدد ودجت «مواقيت الصلاة — ١٢ شكل» من منتقي اللانشر، يسحبه على الشاشة،
# وبعدين يفتح شاشة الشكل بتاعته مباشرة (Activity مصدّرة) ويصوّرها وفيها الـ١٢ شكل.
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
OUTDIR=. python3 tools/emu_looks.py || echo "::warning::سكربت الشكل مكملش"
adb logcat -d -v brief > logcat-looks.txt 2>/dev/null || true
grep -ai 'com.aladdinadv.wird' logcat-looks.txt | grep -aiE 'exception|error|crash' | head -10 | cut -c1-200
adb shell wm density reset >/dev/null 2>&1 || true
