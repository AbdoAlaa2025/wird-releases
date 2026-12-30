#!/usr/bin/env bash
# إثبات تحديث التطبيق من جوه التطبيق نفسه: نركّب النسخة القديمة (521)، نفتح وِرد، نستنى البانر،
# ندوس «حدّث الآن»، نستنى التحميل والباتش، ندوس «تثبيت» في شاشة النظام، ونتأكد إن versionCode بقى 529.
# المطلوب: prev.apk = النسخة المثبتة القديمة، app.apk = النسخة الجديدة (للمقارنة بعد التحديث).
set -u
fail() { echo "::error::$1"; exit 1; }
PKG=com.aladdinadv.wird

adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

[ -f prev.apk ] || fail "مفيش prev.apk"
echo "== النسخة الجديدة اللي المفروض توصل:"
sha256sum app.apk | cut -d' ' -f1
adb install -r prev.apk || fail "تركيب النسخة القديمة فشل"
BEFORE="$(adb shell dumpsys package $PKG | grep -m1 versionCode | tr -d '\r' | sed -E 's/.*versionCode=([0-9]+).*/\1/')"
echo "UPDATE-BASE: versionCode=$BEFORE"
[ -n "$BEFORE" ] || fail "مش قادر أقرا versionCode بعد التركيب"

echo "== صلاحية التثبيت من مصادر غير معروفة"
adb shell appops set $PKG REQUEST_INSTALL_PACKAGES allow >/dev/null 2>&1 || true
adb shell settings put global verifier_verify_adb_installs 0 >/dev/null 2>&1 || true
adb shell settings put secure install_non_market_apps 1 >/dev/null 2>&1 || true
adb shell appops get $PKG REQUEST_INSTALL_PACKAGES 2>/dev/null | tr -d '\r' | head -2

echo "== فتح وِرد (الفحص التلقائي بيشتغل مع أول فتح)"
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || adb shell am start -n $PKG/.MainActivity >/dev/null 2>&1

dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$1" >/dev/null 2>&1; }
# يطبع "x y" لمركز أول عنصر فيه النص، أو لا شيء
hit() { python3 - "$1" "$2" <<'PY'
import re,sys,xml.etree.ElementTree as ET
path,needle=sys.argv[1],sys.argv[2]
try: root=ET.parse(path).getroot()
except Exception: sys.exit(0)
best=None
for n in root.iter('node'):
    t=(n.get('text') or '')+' '+(n.get('content-desc') or '')
    if needle in t:
        m=re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', n.get('bounds') or '')
        if m:
            x1,y1,x2,y2=map(int,m.groups())
            area=(x2-x1)*(y2-y1)
            if best is None or area>best[0]: best=(area,(x1+x2)//2,(y1+y2)//2)
if best: print(best[1],best[2])
PY
}

echo "== قفل نوافذ أول فتح (إشعارات/جديد/تخطي) عشان الرئيسية تبان"
for i in $(seq 1 12); do
  dump ui-first-$i.xml
  T=""
  for L in 'بعدين' 'تخطي' 'ليس الآن' 'Skip' 'Later' 'Not now' 'تم' 'موافق'; do
    T="$(hit ui-first-$i.xml "$L")"
    [ -n "$T" ] && break
  done
  if [ -n "$T" ]; then
    echo "   قفلت نافذة عند $T (محاولة $i)"
    adb shell input tap $T; sleep 2
  else
    break
  fi
done
adb exec-out screencap -p > shot-update-home.png 2>/dev/null

echo "== مستني بانر التحديث «حدّث الآن»"
TAPPED=0
for i in $(seq 1 40); do
  dump ui-update-$i.xml
  P="$(hit ui-update-$i.xml 'حدّث الآن')"
  if [ -z "$P" ]; then P="$(hit ui-update-$i.xml 'Update now')"; fi
  if [ -n "$P" ]; then
    adb exec-out screencap -p > shot-update-banner.png 2>/dev/null
    echo "   البانر ظهر بعد ${i} محاولة — دوس عند $P"
    adb shell input tap $P
    TAPPED=1; break
  fi
  sleep 3
done
[ "$TAPPED" = "1" ] || { dump ui-update-final.xml; adb exec-out screencap -p > shot-update-nobanner.png; grep -o 'text="[^"]*"' ui-update-final.xml | head -40; fail "البانر ما ظهرش — التطبيق ما لقاش تحديث أو ما قدرش يقرا version.json"; }

echo "== مستني شاشة التثبيت بتاعة النظام"
INSTALLED=0
for i in $(seq 1 120); do
  VC="$(adb shell dumpsys package $PKG | grep -m1 versionCode | tr -d '\r' | sed -E 's/.*versionCode=([0-9]+).*/\1/')"
  if [ -n "$VC" ] && [ "$VC" != "$BEFORE" ]; then
    INSTALLED=1; echo "   النسخة اتغيّرت لـ$VC"; break
  fi
  dump ui-inst-$i.xml
  P="$(hit ui-inst-$i.xml 'تثبيت')"
  if [ -z "$P" ]; then P="$(hit ui-inst-$i.xml 'Install')"; fi
  if [ -z "$P" ]; then P="$(hit ui-inst-$i.xml 'تحديث')"; fi
  if [ -z "$P" ]; then P="$(hit ui-inst-$i.xml 'Update')"; fi
  if [ -n "$P" ]; then
    adb exec-out screencap -p > shot-update-installer.png 2>/dev/null
    echo "   شاشة التثبيت ظهرت — دوس عند $P"
    adb shell input tap $P
    sleep 12
    # بعض الشاشات بتسأل «تثبيت على أي حال» أو «تم»
    dump ui-inst2.xml
    P2="$(hit ui-inst2.xml 'تثبيت على أي حال')"
    [ -n "$P2" ] && { adb shell input tap $P2; sleep 10; }
    continue
  fi
  sleep 3
done

AFTER="$(adb shell dumpsys package $PKG | grep -m1 versionCode | tr -d '\r' | sed -E 's/.*versionCode=([0-9]+).*/\1/')"
echo "UPDATE-AFTER: versionCode=$AFTER (was $BEFORE)"
adb shell dumpsys package $PKG | grep -m2 -E "versionCode=|versionName=" | tr -d '\r'
adb exec-out screencap -p > shot-update-after.png 2>/dev/null
adb shell dumpsys package $PKG | grep -m1 lastUpdateTime | tr -d '\r'
adb logcat -d -s WIRD_UPDATE:* 2>/dev/null | tail -20 || true
adb logcat -d 2>/dev/null | grep -iE 'update check|patch failed|bad_json|delta_sha|no patch published|patch base mismatch' | tail -20 || true

if [ "$AFTER" = "$BEFORE" ]; then
  echo "UPDATE-FROM-APP: FAIL — النسخة ما اتغيّرتش (لسه $AFTER)"
  dump ui-after-fail.xml; grep -o 'text="[^"]*"' ui-after-fail.xml | head -30
  exit 1
fi
echo "UPDATE-FROM-APP: PASS $BEFORE -> $AFTER"
