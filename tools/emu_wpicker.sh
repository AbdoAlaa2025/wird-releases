#!/usr/bin/env bash
# يفتح منتقي الودجت في اللانشر ويعدّ ودجتات وِرد كلها (مع السكرول لآخر القايمة).
set -u
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell svc power stayon true >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
[ -f app.apk ] || { echo "::error::مفيش app.apk"; exit 1; }
adb install -r app.apk || { echo "::error::التركيب فشل"; exit 1; }
adb shell pm grant com.aladdinadv.wird android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
echo "== عدد المزوّدين المسجلين عند النظام:"
adb shell dumpsys appwidget 2>/dev/null | grep -o 'com.aladdinadv.wird/[A-Za-z0-9_.]*' | sort -u | tee aw-providers.txt | sed 's/^/   /'
echo "   providers: $(wc -l < aw-providers.txt)"
OUTDIR=. python3 tools/emu_widget_picker_count.py
adb exec-out screencap -p > shot-picker-final.png 2>/dev/null || true
