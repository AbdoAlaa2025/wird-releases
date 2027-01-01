#!/usr/bin/env bash
# تشخيص منتقي الودجت: بيفتح المنتقي ويعدّ بالسكرول، وبعدها بيسجّل
# (١) اللي النظام عارفه عن المزوّدين بعد ما اللانشر طلبهم، (٢) لوج اللانشر وقت فتح المنتقي.
# الهدف: نفرّق بين «المزوّد مش مسجّل» و«مسجّل لكن اللانشر بيسقطه».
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
echo "== قبل فتح المنتقي:"
adb shell dumpsys appwidget 2>/dev/null | grep -o 'com.aladdinadv.wird/[A-Za-z0-9_.]*' | sort -u | tee aw-before.txt | sed 's/^/   /'
echo "   COUNT-BEFORE: $(wc -l < aw-before.txt)"
OUTDIR=. python3 tools/emu_widget_picker_count.py || echo "::warning::المنتقي مفتحش"
adb exec-out screencap -p > shot-picker-final.png 2>/dev/null || true
adb shell dumpsys appwidget > aw-after-picker.txt 2>/dev/null || true
adb logcat -d -v brief > logcat-picker.txt 2>/dev/null || true
echo "== المزوّدين بعد ما اللانشر طلبهم (min/resize/initialLayout):"
grep -A2 'com.aladdinadv.wird/' aw-after-picker.txt | grep -E 'com.aladdinadv.wird/|min=' | sed 's/^/   /'
echo "== سطور اللانشر/الودجت في اللوج (أول ٤٠):"
grep -aiE 'appwidget|widgetsmodel|launcher|inflate|preview' logcat-picker.txt | grep -aiE 'wird|error|exception|fail|skip|invalid' | head -40 | cut -c1-200
echo "== أي استثناء في اللوج:"
grep -aE 'Exception|FATAL' logcat-picker.txt | head -20 | cut -c1-200
