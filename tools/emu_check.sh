#!/usr/bin/env bash
# فحص كامل على المحاكي. set -u بس بدون pipefail: grep -q مع pipefail بيرجّع 141 بسبب SIGPIPE وبيوقف الفحص غلط.
set -u
fail() { echo "::error::$1"; exit 1; }

adb wait-for-device
adb shell settings put global hide_error_dialogs 1

# 29 Dec: this used to download 519 no matter what prev_asset_id the run was given, so every
# "upgrade" run silently tested 519 -> new and overwrote the previous APK the caller asked for.
# Now the APK the workflow downloaded (prev.apk) wins; 519 is only the fallback when none was given.
if [ -f prev.apk ]; then
  echo "== الترقية من النسخة اللي الوركفلو نزّلها (prev.apk) للنسخة الجديدة"
else
  echo "== الترقية من 519 (مفيش prev.apk، فبنستخدم 519 كاحتياطي)"
  curl -sL -o prev.apk "https://github.com/AbdoAlaa2025/wird-releases/releases/download/v0.47.69-vc519/wird-519-signed.apk" || fail "تنزيل 519 فشل"
fi
adb install -r prev.apk || fail "تركيب النسخة القديمة فشل"
adb shell dumpsys package com.aladdinadv.wird > p519.txt 2>&1
echo "   قبل الترقية: $(grep -m1 versionCode p519.txt | tr -d '\r')"
adb install -r app.apk || fail "الترقية فشلت — يعني النسخة الجديدة مش بتركب فوق 519"
adb shell dumpsys package com.aladdinadv.wird > pkg.txt 2>&1
echo "   بعد الترقية: $(grep -m1 versionCode pkg.txt | tr -d '\r')"
echo "   firstInstallTime: $(grep -m1 firstInstallTime pkg.txt | tr -d '\r')"
echo "   lastUpdateTime:   $(grep -m1 lastUpdateTime pkg.txt | tr -d '\r')"
grep -q "versionCode=${EXPECTED_VC:-521}" pkg.txt || fail "النسخة المثبتة مش ${EXPECTED_VC:-521} بعد الترقية"
adb shell pm list packages > pkgs.txt 2>&1
grep -q "package:com.aladdinadv.wird" pkgs.txt || fail "الحزمة مش متثبتة"

adb shell dumpsys package com.aladdinadv.wird > pkg.txt 2>&1
echo "== version: $(grep -m1 versionCode pkg.txt | tr -d '\r') / $(grep -m1 versionName pkg.txt | tr -d '\r')"
echo "== boot receivers: $(grep -c BOOT_COMPLETED pkg.txt)"
adb shell dumpsys appwidget > aw-before.txt 2>&1
echo "== appwidget refs before: $(grep -c 'com.aladdinadv.wird' aw-before.txt)"

adb logcat -c
adb shell am start -W -n com.aladdinadv.wird/com.aladdinadv.wird.MainActivity || adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1
sleep 25
adb exec-out screencap -p > shot-1-launch.png

echo "== crash check"
adb logcat -d > log-launch.txt 2>&1
if grep -q "FATAL EXCEPTION" log-launch.txt; then
  echo "::error::التطبيق كراش"; grep -A15 "FATAL EXCEPTION" log-launch.txt | head -60; exit 1
fi
grep -q "ANR in com.aladdinadv.wird" log-launch.txt && fail "ANR"

adb shell dumpsys activity activities > acts.txt 2>&1
echo "== foreground: $(grep -m1 topResumedActivity acts.txt | tr -d '\r')"
grep -q "com.aladdinadv.wird" acts.txt || fail "التطبيق مش في المقدمة"

echo "== شاشة تانية"; adb shell input tap 540 2200; sleep 6; adb exec-out screencap -p > shot-2-tab.png
adb shell input keyevent 4; sleep 2

echo "== إثبات إن الفحص بقى بيحصل عند الفتح (مش بعد ٦ ساعات)"
echo "   adb root: $(adb root 2>&1 | tr -d '\r')"
sleep 4; adb wait-for-device
PREFS=""
for d in /data/user/0/com.aladdinadv.wird/shared_prefs /data/data/com.aladdinadv.wird/shared_prefs; do
  L="$(adb shell "ls $d" 2>&1 | tr -d '\r')"
  echo "   $d -> $L"
  if echo "$L" | grep -q '\.xml'; then PREFS="$d"; break; fi
done
if [ -z "$PREFS" ]; then
  echo "   ::warning::مقدرتش أوصل لتفضيلات التطبيق — إثبات الفحص عند الفتح محتاج صلاحية root"
  echo "unreadable" > updater-open-check.txt
else
  adb shell am force-stop com.aladdinadv.wird; sleep 1
  BEFORE="$(adb shell "cat $PREFS/*.xml" 2>&1 | tr -d '\r' | grep -o 'name=\"last_check_ms\">[0-9]*' | head -1)"
  echo "   before: $BEFORE"
  OLD=$(( $(date +%s) * 1000 - 60000 ))
  adb shell "sed -i 's/name=\"last_check_ms\">[0-9]*/name=\"last_check_ms\">$OLD/' $PREFS/*.xml" 2>&1 | tr -d '\r'
  STAMPED="$(adb shell "cat $PREFS/*.xml" 2>&1 | tr -d '\r' | grep -o 'name=\"last_check_ms\">[0-9]*' | head -1)"
  echo "   stamped one minute ago: $STAMPED"
  adb shell am force-stop com.aladdinadv.wird; sleep 1
  adb shell am start -W -n com.aladdinadv.wird/com.aladdinadv.wird.MainActivity >/dev/null 2>&1
  sleep 15
  AFTER="$(adb shell "cat $PREFS/*.xml" 2>&1 | tr -d '\r' | grep -o 'name=\"last_check_ms\">[0-9]*' | head -1)"
  echo "   after opening the app: $AFTER"
  { echo "before=$BEFORE"; echo "stamped=$STAMPED"; echo "after=$AFTER"; } > updater-open-check.txt
  if [ "$AFTER" != "$STAMPED" ] && [ -n "$AFTER" ]; then
    echo "   PROOF: the app checked version.json on open even though the last check was a minute old"
  else
    echo "   ::warning::الرقم ما اتغيّرش — يا إما الفحص ما حصلش يا إما التفضيلات ما اتقرتش"
  fi
fi

echo "== محاولة تحط ودجت على الشاشة الرئيسية"
adb shell cmd appwidget grantbind --package com.aladdinadv.wird --user 0 >/dev/null 2>&1 || true
python3 tools/emu_add_widget.py || echo "::warning::تحطيط الودجت ما كملش - شوف اللقطات"

echo "== تحطيط الودجتات واحد واحد (مع logcat وقت المحاولة)"
adb logcat -c || true
PIN_WIDGETS="${WIDGETS:-آية اليوم}" OUTDIR=. python3 tools/emu_pin_widget.py || echo "::warning::اختبار الإضافة من جوه التطبيق ما كملش - شوف shot-8-*"
WIDGETS="${WIDGETS:-}" RESIZE="${RESIZE:-1}" OUTDIR=. python3 tools/emu_place_widgets.py || echo "::warning::بعض الودجتات ما اتحطتش - شوف اللقطات"
adb logcat -d > logcat-widget.txt 2>&1 || true
echo "== أسطر الخطأ من logcat وقت تحطيط الودجت:"
grep -iE "RemoteViews|inflate|BadTokenException|AppWidgetHostView|IllegalArgumentException|aladdinadv" logcat-widget.txt | head -40 || echo "   (مفيش)"

echo "== ريستارت الجهاز وفحص تسجيل الودجت بعده"
adb reboot || true
sleep 90
adb wait-for-device
sleep 45
adb exec-out screencap -p > shot-5-after-boot-home.png
adb shell dumpsys appwidget > aw-after-boot.txt 2>&1
echo "== appwidget refs after boot: $(grep -c 'com.aladdinadv.wird' aw-after-boot.txt)"
grep -q "com.aladdinadv.wird" aw-after-boot.txt || fail "الودجت مش متسجلة بعد الريستارت"

adb logcat -c
adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 20
adb exec-out screencap -p > shot-3-after-boot.png
adb logcat -d > log-after.txt 2>&1
grep -q "FATAL EXCEPTION" log-after.txt && fail "كراش بعد الريستارت"
grep -E "E/AndroidRuntime|E/ActivityManager.*com.aladdinadv.wird" log-after.txt | head -30 || true
echo "EMU: PASS"

# التثبيت فوق النسخة القديمة: ٥٢١ ثم ٥٢٦ فوقها. أكبر وجع عند المستخدم هو «الحزمة خاطئة»،
# فالتشغيل ده بيثبت إن التحديث بيتركب فوق اللي متثبت مش بيترفض.
if [ -f prev.apk ]; then
  echo "== ترقية: نسخة قديمة ثم الجديدة فوقها =="
  adb uninstall com.aladdinadv.wird >/dev/null 2>&1 || true
  adb install -r prev.apk > upgrade-install-prev.txt 2>&1 || { echo "::error::تثبيت النسخة القديمة فشل"; cat upgrade-install-prev.txt; }
  adb shell dumpsys package com.aladdinadv.wird | grep -E "versionCode=|firstInstallTime|lastUpdateTime" | head -4 > upgrade-before.txt 2>&1 || true
  adb install -r app.apk > upgrade-install-new.txt 2>&1 || { echo "::error::تثبيت النسخة الجديدة فوق القديمة فشل"; cat upgrade-install-new.txt; }
  adb shell dumpsys package com.aladdinadv.wird | grep -E "versionCode=|firstInstallTime|lastUpdateTime" | head -4 > upgrade-after.txt 2>&1 || true
  echo "-- قبل:"; cat upgrade-before.txt
  echo "-- بعد:"; cat upgrade-after.txt
  if grep -q "Success" upgrade-install-new.txt && grep -q "versionCode=526" upgrade-after.txt; then
    echo "UPGRADE OK: 526 installed over the previous version"
  else
    echo "::error::الترقية ما نجحتش"
  fi
fi
