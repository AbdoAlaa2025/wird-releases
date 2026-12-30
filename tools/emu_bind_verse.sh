#!/usr/bin/env bash
# إثبات ودجت الآية من غير سحب: تركيب، تفضيلات أول فتح، بناء وِرد، وبعدين bind بأمر النظام
# (`cmd appwidget bind`) — لقطة قبل الدوس على «تم» ولقطة بعدها.
set -u
fail() { echo "::error::$1"; exit 1; }

adb wait-for-device
adb shell settings put global hide_error_dialogs 1
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

adb install -r app.apk || fail "تركيب النسخة فشل"
adb shell dumpsys package com.aladdinadv.wird | grep -m2 -E "versionCode=|versionName=" | tr -d '\r'
adb shell cmd appwidget grantbind --package com.aladdinadv.wird --user 0 >/dev/null 2>&1 || true

echo "== تفضيلات أول فتح (عشان «شوف الجديد» وبوب-أب التلاوة ما يقفلوش الشاشة)"
adb root >/dev/null 2>&1 || true; sleep 4; adb wait-for-device
PKGDIR=/data/data/com.aladdinadv.wird
UIDGID="$(adb shell stat -c '%u:%g' $PKGDIR 2>/dev/null | tr -d '\r')"
if [ -n "$UIDGID" ]; then
  adb shell mkdir -p $PKGDIR/shared_prefs 2>/dev/null || true
  printf '%s\n' '<?xml version="1.0" encoding="utf-8" standalone="yes" ?>' '<map>' '    <int name="seen_code" value="528" />' '</map>' > /tmp/p_whatsnew.xml
  printf '%s\n' '<?xml version="1.0" encoding="utf-8" standalone="yes" ?>' '<map>' '    <boolean name="alafasy_offer_done" value="true" />' '</map>' > /tmp/p_prompts.xml
  adb push /tmp/p_whatsnew.xml $PKGDIR/shared_prefs/wird_whatsnew.xml >/dev/null 2>&1 || true
  adb push /tmp/p_prompts.xml $PKGDIR/shared_prefs/wird_prompts.xml >/dev/null 2>&1 || true
  adb shell chown $UIDGID $PKGDIR/shared_prefs/wird_whatsnew.xml $PKGDIR/shared_prefs/wird_prompts.xml 2>/dev/null || true
  adb shell chmod 660 $PKGDIR/shared_prefs/wird_whatsnew.xml $PKGDIR/shared_prefs/wird_prompts.xml 2>/dev/null || true
  echo "   prefs written (owner $UIDGID)"
fi

echo "== بناء وِرد في التطبيق (عشان ودجت «وِردي الحالي» يبقى له بند)"
OUTDIR=. python3 tools/emu_wird_seed.py || echo "::warning::بناء الورد ما كملش - شوف shot-seed-*"
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 2

# WIDGETS (the workflow input) doubles as the label word to look for, so the same proven path can
# place any of the five widgets, not only the ayah.
if [ -n "${WIDGETS:-}" ]; then export WIDGET_NEEDLE="$WIDGETS"; fi
echo "== bind بأمر النظام + لقطة قبل/بعد دوسة «تم»"
OUTDIR=. python3 tools/emu_bind_verse.py || echo "::warning::bind ما كملش - شوف cmd-appwidget-help.txt"

ls -l shot-bind-*.png ui-bind*.txt 2>/dev/null || true
echo "BIND-VERSE: done"
