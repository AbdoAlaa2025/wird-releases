#!/usr/bin/env bash
# إثبات شاشة الترحيل على المسار الحقيقي: 529 (مالهوش أي كود للشاشة) → 530 (الشاشة كانت بتغيب)
# → 531 (الإصلاح). الشاشة لازم تظهر مرة واحدة بس على 531، ومتظهرش تاني بعد ما تتقفل.
# مش محتاج الفيد يعلن 531: الترقية هنا بتركيب مباشر، والفحص كله عن منطق الشاشة.
set -u
fail() { echo "::error::$1"; exit 1; }
PKG=com.aladdinadv.wird
MID_ASSET=979405121   # 530

adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

[ -f prev.apk ] || fail "مفيش prev.apk (529)"
[ -f app.apk ] || fail "مفيش app.apk (531)"
gh api -H "Accept: application/octet-stream" "repos/$GITHUB_REPOSITORY/releases/assets/$MID_ASSET" > mid.apk || fail "مش قادر أنزّل 530"
echo "== mid sha: $(sha256sum mid.apk | cut -d' ' -f1)"

dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$1" >/dev/null 2>&1; }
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
    target=n; up=n
    while up in parent:
        up=parent[up]
        if up.get('clickable')=='true': target=up; break
    b=box(target)
    if not b: continue
    area=(b[2]-b[0])*(b[3]-b[1])
    if best is None or area>best[0]: best=(area,(b[0]+b[2])//2,(b[1]+b[3])//2)
if best: print(best[1],best[2])
PY
}

open_app() {
  adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || adb shell am start -n $PKG/.MainActivity >/dev/null 2>&1
  for i in $(seq 1 25); do
    dump ui-open-$1-$i.xml
    D=""
    for L in 'بعدين' 'اسمح' 'تخطي' 'ليس الآن' 'تم' 'Skip' 'Later' 'Not now'; do
      D="$(hit ui-open-$1-$i.xml "$L")"; [ -n "$D" ] && break
    done
    if [ -n "$D" ]; then adb shell input tap $D; sleep 2; else sleep 2; [ "$i" -ge 4 ] && break; fi
  done
}

adb install -r prev.apk >/dev/null || fail "تركيب 529 فشل"
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
open_app 529
echo "== 529 مركّب ومفتوح (مالوش كود للشاشة، فمفيش حاجة اتسجّلت)"

adb install -r mid.apk >/dev/null || fail "تركيب 530 فشل"
open_app 530
echo "== 530 مركّب ومفتوح (نسخة العيب: سجّلت أول تشغيل وسكتت)"
adb exec-out screencap -p > shot-530-after.png 2>/dev/null

adb install -r app.apk >/dev/null || fail "تركيب 531 فشل"
VC="$(adb shell dumpsys package $PKG | grep -m1 versionCode | tr -d '\r' | sed -E 's/.*versionCode=([0-9]+).*/\1/')"
echo "UPGRADE: 529 -> 530 -> $VC"
[ "$VC" = "531" ] || fail "النسخة المركّبة $VC مش 531"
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
  D="$(hit ui-mig-$i.xml 'تم')"
  [ -n "$D" ] && adb shell input tap $D
  sleep 3
done
[ "$SHOWN" = "1" ] || { adb exec-out screencap -p > shot-migrate-missing.png 2>/dev/null; fail "شاشة الترحيل ما ظهرتش على 531"; }

adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 4
adb exec-out screencap -p > shot-home-after-update.png 2>/dev/null

echo "== مرة واحدة بس: نقفل التطبيق ونفتحه تاني"
adb shell am force-stop $PKG >/dev/null 2>&1; sleep 2
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || adb shell am start -n $PKG/.MainActivity >/dev/null 2>&1
AGAIN=0
for i in $(seq 1 20); do
  dump ui-again-$i.xml
  P="$(hit ui-again-$i.xml 'الودجتات بقت خمسة')"
  if [ -n "$P" ]; then AGAIN=1; adb exec-out screencap -p > shot-migrate-second-time.png 2>/dev/null; break; fi
  sleep 2
done
if [ "$AGAIN" = "1" ]; then echo "MIGRATE-DIALOG: ONCE-ONLY FAIL (رجعت تاني)"; fail "الشاشة رجعت تاني"; fi
echo "MIGRATE-DIALOG: ONCE-ONLY PASS"
adb exec-out screencap -p > shot-after-relaunch.png 2>/dev/null
