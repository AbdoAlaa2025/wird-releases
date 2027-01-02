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

echo "== إذن الإشعارات (عشان نافذة أول فتح ما تحجبش الرئيسية)"
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell dumpsys package $PKG | grep -m1 POST_NOTIFICATIONS | tr -d '\r'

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
parent={c:p for p in root.iter() for c in p}
def box(n):
    m=re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', n.get('bounds') or '')
    if not m: return None
    x1,y1,x2,y2=map(int,m.groups()); return (x1,y1,x2,y2)
best=None
for n in root.iter('node'):
    t=(n.get('text') or '')+' '+(n.get('content-desc') or '')
    if needle not in t: continue
    target=n
    up=n
    while up in parent:
        up=parent[up]
        if up.get('clickable')=='true':
            target=up; break
    b=box(target)
    if not b: continue
    area=(b[2]-b[0])*(b[3]-b[1])
    if best is None or area>best[0]: best=(area,(b[0]+b[2])//2,(b[1]+b[3])//2)
if best: print(best[1],best[2])
PY
}

echo "== مستني الرئيسية والبانر (وقافل أي نافذة أول فتح في السكة)"
TAPPED=0
for i in $(seq 1 70); do
  dump ui-update-$i.xml
  P="$(hit ui-update-$i.xml 'حدّث الآن')"
  [ -z "$P" ] && P="$(hit ui-update-$i.xml 'Update now')"
  if [ -n "$P" ]; then
    adb exec-out screencap -p > shot-update-banner.png 2>/dev/null
    echo "   البانر ظهر بعد ${i} محاولة — دوس عند $P"
    adb shell input tap $P
    TAPPED=1; break
  fi
  D=""
  for L in 'بعدين' 'اسمح' 'تخطي' 'ليس الآن' 'Skip' 'Later' 'Not now' 'تم'; do
    D="$(hit ui-update-$i.xml "$L")"
    [ -n "$D" ] && break
  done
  if [ -n "$D" ]; then
    echo "   قفلت نافذة عند $D (محاولة $i)"
    adb shell input tap $D
    sleep 1
    if [ "$D" = "${LASTD:-}" ]; then STRIKE=$(( ${STRIKE:-0} + 1 )); else STRIKE=0; fi
    LASTD="$D"
    if [ "$STRIKE" -ge 3 ]; then adb shell input keyevent KEYCODE_BACK; STRIKE=0; fi
  fi
  sleep 3
done
[ "$TAPPED" = "1" ] || { adb exec-out screencap -p > shot-update-nobanner.png; grep -o 'text="[^"]*"' ui-update-70.xml | grep -v 'text=""' | head -30; fail "البانر ما ظهرش — التطبيق ما لقاش تحديث أو ما قدرش يقرا version.json"; }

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
# 540: طريقة التنزيل (باتش صغير ولا ملف كامل) لازم تتسجّل، مش تتخمّن من الوقت.
adb logcat -d -v brief > logcat-update.txt 2>/dev/null || true
METHOD="$(grep -a 'UPDATE-METHOD' logcat-update.txt | tail -1)"
echo "UPDATE-METHOD-LINE: ${METHOD:-مفيش}"
case "$METHOD" in
  *"UPDATE-METHOD: PATCH"*) echo "UPDATE-METHOD: PATCH";;
  *"UPDATE-METHOD: FULL"*) echo "UPDATE-METHOD: FULL";;
  *) echo "::warning::التطبيق مسجّلش طريقة التنزيل (نسخة قديمة من غير السطر)";;
esac

# 530: شاشة الترحيل. بعد الترقية لازم تظهر مرة واحدة، وفيها الخطوتين، وزر يفتح معرض الودجت.
# 539: بس لما الترقية تيجي من نسخة قبل ٥٣٠. الترقية من ٥٣٤ لـ٥٣٩ عدّت ٥٣٠ من زمان، فالشاشة مش المفروض تظهر،
# والفحص كان بيفشل رن ناجح بسبب كده (الترقية نفسها كانت PASS).
if [ "${BEFORE:-0}" -lt 530 ] 2>/dev/null; then
echo "== شاشة الترحيل بعد الترقية (530)"
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || adb shell am start -n $PKG/.MainActivity >/dev/null 2>&1
SHOWN=0
for i in $(seq 1 40); do
  dump ui-mig-$i.xml
  P="$(hit ui-mig-$i.xml 'الودجتات بقت خمسة')"
  if [ -n "$P" ]; then
    adb exec-out screencap -p > shot-migrate-dialog.png 2>/dev/null
    echo "MIGRATE-DIALOG: SHOWN at $P (try $i)"
    grep -o 'text="[^"]*"' ui-mig-$i.xml | grep -v 'text=""' | head -12
    SHOWN=1
    B="$(hit ui-mig-$i.xml 'افتح معرض الودجت')"
    [ -n "$B" ] && P="$B"
    adb shell input tap $P
    sleep 7
    adb exec-out screencap -p > shot-migrate-picker.png 2>/dev/null
    break
  fi
  sleep 3
done
[ "$SHOWN" = "1" ] || { adb exec-out screencap -p > shot-migrate-missing.png 2>/dev/null; grep -o 'text="[^"]*"' ui-mig-40.xml 2>/dev/null | grep -v 'text=""' | head -30; fail "شاشة الترحيل ما ظهرتش بعد الترقية"; }
else
  echo "== شاشة الترحيل: مش متوقعة (الترقية من ${BEFORE:-?} ≥ 530)"
fi

echo "== الشاشة الرئيسية بعد الترقية (مفيش ودجت فاضي بيفضل)"
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 4
adb exec-out screencap -p > shot-home-after-update.png 2>/dev/null

echo "== الشاشة لازم تظهر مرة واحدة بس: نقفل التطبيق ونفتحه تاني"
adb shell am force-stop $PKG >/dev/null 2>&1; sleep 2
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || adb shell am start -n $PKG/.MainActivity >/dev/null 2>&1
AGAIN=0
for i in $(seq 1 20); do
  dump ui-again-$i.xml
  P="$(hit ui-again-$i.xml 'الودجتات بقت خمسة')"
  if [ -n "$P" ]; then AGAIN=1; adb exec-out screencap -p > shot-migrate-second-time.png 2>/dev/null; break; fi
  sleep 2
done
if [ "$AGAIN" = "1" ]; then echo "MIGRATE-DIALOG: ONCE-ONLY FAIL (رجعت تاني)"; else echo "MIGRATE-DIALOG: ONCE-ONLY PASS"; fi
adb exec-out screencap -p > shot-after-relaunch.png 2>/dev/null
[ "$AGAIN" = "0" ] || fail "شاشة الترحيل رجعت تاني بعد ما اتقفلت"
