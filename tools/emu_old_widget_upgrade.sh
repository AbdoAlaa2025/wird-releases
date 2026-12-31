#!/usr/bin/env bash
# إثبات أثر الترقية على الودجتات القديمة: نركّب 521 (فيه ٥٢ ودجت)، نحط ودجت «التاريخ» اللي مش موجود
# في 529، نرقّي لـ529، ونشوف الودجت بيعمل إيه والـprovider بيفضل مسجّل ولا لأ.
set -u
fail() { echo "::error::$1"; exit 1; }
PKG=com.aladdinadv.wird
export OUTDIR=.

adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

[ -f prev.apk ] || fail "مفيش prev.apk (النسخة القديمة)"
adb install -r prev.apk || fail "تركيب 521 فشل"
adb shell dumpsys package $PKG | grep -m1 versionCode | tr -d '\r' | sed 's/^/OLD-BASE: /'
adb shell cmd appwidget grantbind --package $PKG --user 0 >/dev/null 2>&1 || true
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true

# providers بتتسجّل عند أول استعلام، فلازم نفتح التطبيق الأول وإلا اللستة تبقى فاضية
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 10
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1
sleep 2

echo "== providers في 521"
adb shell dumpsys appwidget 2>/dev/null | grep -o "$PKG/[A-Za-z0-9_.]*" | sort -u > aw-old-providers.txt
echo "   $(wc -l < aw-old-providers.txt) provider"
grep -c 'DateWidget' aw-old-providers.txt | sed 's/^/   DateWidget موجود؟ /'

echo "== بنحط ودجت «التاريخ» (موجود في 521، مش موجود في 529)"
WIDGETS="وِرد: التاريخ" OUTDIR=. python3 tools/emu_place_widgets.py 2>&1 | tail -12
adb exec-out screencap -p > shot-old-1-placed.png 2>/dev/null
echo "== الودجت اللي اتحط"
adb shell dumpsys appwidget 2>/dev/null | grep -E "appWidgetId=|provider=" | tr -d '\r' | tee aw-old-instances.txt | head -12

echo "== الترقية لـ529 فوق 521"
adb install -r app.apk || fail "الترقية فشلت"
adb shell dumpsys package $PKG | grep -m1 versionCode | tr -d '\r' | sed 's/^/NEW: /'
sleep 8
adb exec-out screencap -p > shot-old-2-after.png 2>/dev/null

echo "== providers بعد الترقية"
adb shell dumpsys appwidget 2>/dev/null | grep -o "$PKG/[A-Za-z0-9_.]*" | sort -u > aw-new-providers.txt
echo "   $(wc -l < aw-new-providers.txt) provider"
cat aw-new-providers.txt | sed 's/^/   /'
echo "== الودجت المركّب بعد الترقية"
adb shell dumpsys appwidget 2>/dev/null | grep -E "appWidgetId=|provider=" | tr -d '\r' | tee aw-new-instances.txt | head -12
adb logcat -d 2>/dev/null | grep -iE "appwidget|DateWidget" | tail -15 | tee aw-old-logcat.txt

echo "== الحكم"
OLD_INST=$(grep -c 'appWidgetId=' aw-old-instances.txt 2>/dev/null || echo 0)
NEW_INST=$(grep -c 'appWidgetId=' aw-new-instances.txt 2>/dev/null || echo 0)
DATE_AFTER=$(grep -c 'DateWidget' aw-new-providers.txt 2>/dev/null || echo 0)
echo "OLD-INSTANCES: $OLD_INST | NEW-INSTANCES: $NEW_INST | DateWidget-after-upgrade: $DATE_AFTER"
echo "OLD-WIDGET-UPGRADE: done"
