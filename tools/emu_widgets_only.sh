#!/usr/bin/env bash
# مسار سريع لإثبات الودجت بس: تركيب النسخة، وبعدين تحطيط الودجتات على الشاشة الرئيسية ولقطات.
# (الفحص الكامل في emu_check.sh — ده بيشيل الريستارت والترقية عشان نجرب التحطيط بسرعة.)
set -u
fail() { echo "::error::$1"; exit 1; }

adb wait-for-device
adb shell settings put global hide_error_dialogs 1
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

adb install -r app.apk || fail "تركيب النسخة فشل"
adb shell dumpsys package com.aladdinadv.wird | grep -m2 -E "versionCode=|versionName=" | tr -d '\r'
adb shell cmd appwidget grantbind --package com.aladdinadv.wird --user 0 >/dev/null 2>&1 || true

LAUNCHER="$(adb shell cmd package resolve-activity --brief -c android.intent.category.HOME | tr -d '\r' | grep / | head -1 | cut -d/ -f1)"
echo "launcher: ${LAUNCHER:-unknown}"

echo "== ٠أ) قفل شاشات أول فتح من التفضيلات قبل أي تشغيل"
# «شوف الجديد» بتظهر أول فتح بعد أي تحديث، وبوب-أب «تسمع القرآن بدون نت؟» بيظهر أول فتح — الاتنين بيقفلوا
# التطبيق عن أي تنقّل. بنكتب التفضيلات قبل ما التطبيق يشتغل خالص، وده أضمن من الدوس على أزرار مش ظاهرة.
adb root >/dev/null 2>&1 || true; sleep 4; adb wait-for-device
PKGDIR=/data/data/com.aladdinadv.wird
UIDGID="$(adb shell stat -c '%u:%g' $PKGDIR 2>/dev/null | tr -d '\r')"
if [ -n "$UIDGID" ]; then
  adb shell mkdir -p $PKGDIR/shared_prefs 2>/dev/null || true
  printf '%s\n' '<?xml version="1.0" encoding="utf-8" standalone="yes" ?>' '<map>' '    <int name="seen_code" value="527" />' '</map>' > /tmp/p_whatsnew.xml
  printf '%s\n' '<?xml version="1.0" encoding="utf-8" standalone="yes" ?>' '<map>' '    <boolean name="alafasy_offer_done" value="true" />' '</map>' > /tmp/p_prompts.xml
  adb push /tmp/p_whatsnew.xml $PKGDIR/shared_prefs/wird_whatsnew.xml >/dev/null 2>&1 || true
  adb push /tmp/p_prompts.xml $PKGDIR/shared_prefs/wird_prompts.xml >/dev/null 2>&1 || true
  adb shell chown $UIDGID $PKGDIR/shared_prefs/wird_whatsnew.xml $PKGDIR/shared_prefs/wird_prompts.xml 2>/dev/null || true
  adb shell chmod 660 $PKGDIR/shared_prefs/wird_whatsnew.xml $PKGDIR/shared_prefs/wird_prompts.xml 2>/dev/null || true
  echo "   prefs written (owner $UIDGID)"
  adb shell ls -l $PKGDIR/shared_prefs 2>/dev/null | head -4
else
  echo "   ::warning::مقدرتش أوصل لمجلد بيانات التطبيق (محتاج root)"
fi

echo "== ٠) بناء وِرد في التطبيق عشان ودجت «وِردي الحالي» يعرض البند وزرار «تم»"
OUTDIR=. python3 tools/emu_wird_seed.py || echo "::warning::بناء الورد ما كملش - شوف shot-seed-*"
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 2

echo "== ١) الودجتات الناقصة، كل واحد على شاشة نضيفة"
WIDGETS="${WIDGETS:-تسبيح سريع|آية اليوم (زر تم)|مواقيت الصلاة}" RESIZE=0 OUTDIR=. \
  python3 tools/emu_place_widgets.py || echo "::warning::بعض الودجتات ما اتحطتش - شوف shot-6-*"

echo "== ١ب) اللي ما اتلقاش في البيكر: مسار الـpin من جوه التطبيق (requestPinAppWidget)"
PIN_WIDGETS="آية اليوم|تسبيح سريع" OUTDIR=. python3 tools/emu_pin_widget.py || echo "::warning::مسار الـpin ما كملش - شوف shot-8-*"
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 3
adb exec-out screencap -p > shot-8-home-after-pin.png

echo "== ٢) الاتنين بتوع الأزرار على نفس الشاشة، عشان لقطة واحدة تبيّن «قريتها» و«تم»"
[ -n "$LAUNCHER" ] && adb shell pm clear "$LAUNCHER" >/dev/null 2>&1 && sleep 6
KEEP_HOME=1 WIDGETS="وِردي الحالي (زر تم)" RESIZE=0 OUTDIR=. \
  python3 tools/emu_place_widgets.py || echo "::warning::لقطة الزرارين ما كملتش - شوف shot-6-*"
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 3
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 2
adb exec-out screencap -p > shot-9-both-buttons.png
adb shell uiautomator dump /sdcard/f.xml >/dev/null 2>&1; adb shell cat /sdcard/f.xml > ui-final-home.xml 2>/dev/null || true

adb shell dumpsys appwidget > aw-proof.txt 2>&1 || true
echo "== إشارات التطبيق في dumpsys appwidget: $(grep -c 'com.aladdinadv.wird' aw-proof.txt)"
grep -o 'com\.aladdinadv\.wird[^ ]*Receiver' aw-proof.txt | sort -u || true
ls -l shot-6-*.png shot-9-*.png 2>/dev/null || true
echo "WIDGETS-ONLY: done"
