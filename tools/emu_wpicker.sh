#!/usr/bin/env bash
# يفتح منتقي الودجت في اللانشر، يفتح مجموعة «وِرد»، ويسكرول لآخر القايمة
# ويسجّل كل أسماء ودجتات وِرد اللي بتظهر — عشان نعرف ٥ ولا ٣ ولا كام.
set -u
fail() { echo "::error::$1"; echo "WIDGET-PICKER: FAIL"; exit 1; }
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell svc power stayon true >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
[ -f app.apk ] || fail "مفيش app.apk"
adb install -r app.apk || fail "التركيب فشل"
PKG="$(python3 tools/ui_probe.py /dev/null has x 2>/dev/null; echo com.aladdinadv.wird)"
adb shell pm grant com.aladdinadv.wird android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 3
dump() { adb shell uiautomator dump /sdcard/p.xml >/dev/null 2>&1; adb pull /sdcard/p.xml /tmp/p.xml >/dev/null 2>&1; cp /tmp/p.xml ./ui-picker.xml 2>/dev/null || true; }
tap() { adb shell input tap $1 $2; }

# الضغط المطوّل على مساحة فاضية في الشاشة الرئيسية يفتح قايمة اللانشر، ومنها «الودجت»
adb shell input swipe 540 1200 540 1200 900 >/dev/null 2>&1; sleep 2
dump
P="$(python3 tools/ui_probe.py ui-picker.xml tap 'الودجت' 2>/dev/null || true)"
if [ -z "$P" ]; then
  adb shell input swipe 540 1200 540 1200 900 >/dev/null 2>&1; sleep 2; dump
  P="$(python3 tools/ui_probe.py ui-picker.xml tap 'Widgets' 2>/dev/null || true)"
fi
[ -n "$P" ] && { tap $P; sleep 3; } || echo "   (مش لاقي «الودجت» في قايمة اللانشر)"
dump
W="$(python3 tools/ui_probe.py ui-picker.xml tap 'وِرد' 2>/dev/null || true)"
[ -n "$W" ] && { tap $W; sleep 3; } || echo "   (مش لاقي صف «وِرد»)"
echo "== كل أسماء ودجتات وِرد الظاهرة:"
: > picker-labels.txt
for i in 1 2 3 4 5 6; do
  dump
  python3 tools/ui_probe.py ui-picker.xml texts 2>/dev/null | grep 'وِرد' | sort -u >> picker-labels.txt
  adb shell input swipe 540 1900 540 900 500 >/dev/null 2>&1; sleep 1
done
sort -u picker-labels.txt | sed 's/^/   /'
N="$(sort -u picker-labels.txt | grep -c ':' || true)"
echo "WIDGET-PICKER-LABELS: $N"
echo "WIDGET-PICKER: done"
