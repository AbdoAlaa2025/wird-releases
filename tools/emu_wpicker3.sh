#!/usr/bin/env bash
# إعادة عدّ ودجتات وِرد في منتقي اللانشر بتمرير متحقَّق منه + لوج اللانشر بالتفصيل.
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
adb logcat -c 2>/dev/null || true
OUTDIR=. python3 tools/emu_wpicker3.py || echo "::warning::المنتقي مفتحش"
adb exec-out screencap -p > shot-picker3.png 2>/dev/null || true
adb logcat -d -v brief > logcat-picker3.txt 2>/dev/null || true
echo "== لوج اللانشر عن مزوّدين وِرد:"
grep -ai 'com.aladdinadv.wird' logcat-picker3.txt | head -40 | cut -c1-220
echo "== أي استثناء/فشل نفخ في اللوج:"
grep -aiE 'InflateException|ClassNotFound|Resources\$NotFound|WidgetsModel|addWidget|skip' logcat-picker3.txt | head -30 | cut -c1-220
