#!/usr/bin/env bash
# إثبات إن الودجت بتنزل على الهوم من جوه التطبيق نفسه (requestPinAppWidget) — المسار اللي مش محتاج سحب
# من لستة اللانشر. بنفتح المعرض، وبنضيف الخمسة واحد واحد، وبنعدّ اللي نزل فعلًا.
set -u
fail() { echo "::error::$1"; exit 1; }
PKG=com.aladdinadv.wird
export OUTDIR=.

adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

[ -f app.apk ] || fail "مفيش app.apk"
adb install -r app.apk || fail "التركيب فشل"
VC_LINE="$(adb shell dumpsys package $PKG | grep -m1 versionCode | tr -d '\r')"
echo "   $VC_LINE"
[ -n "$VC_LINE" ] || fail "التطبيق مش مركّب بعد المحاولة"
for PERM in POST_NOTIFICATIONS ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION; do
  adb shell pm grant $PKG android.permission.$PERM >/dev/null 2>&1 || true
done
adb shell appops set $PKG SCHEDULE_EXACT_ALARM allow >/dev/null 2>&1 || true
adb shell dumpsys deviceidle whitelist +$PKG >/dev/null 2>&1 || true
adb logcat -c >/dev/null 2>&1 || true

# providers بتتسجّل عند أول استعلام من النظام، فبنسأل بعد ما نفتح التطبيق مرة
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 8
echo "== providers المسجّلة عند النظام"
adb shell dumpsys appwidget 2>/dev/null | grep -o "$PKG/[A-Za-z0-9_.]*" | sort -u > aw-providers.txt
echo "   providers: $(wc -l < aw-providers.txt)"
sed 's/^/   /' aw-providers.txt

dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml /tmp/ui.xml >/dev/null 2>&1; cp /tmp/ui.xml ./ui-pin.xml 2>/dev/null || true; }
# بيدوّر على نص ويدوسه، وبيجرّب الاتجاهين: فوق الأول (المحتوى اللي فات) وبعدين تحت.
tap_text() {
  local label="$1" tries="${2:-14}"
  for i in $(seq 1 "$tries"); do
    dump
    P="$(python3 tools/emu_pin_widgets.py find "$label" 2>/dev/null)"
    if [ -n "$P" ]; then adb shell input tap $P; return 0; fi
    if [ "$i" -le 5 ]; then
      adb shell input swipe 540 900 540 1800 250 >/dev/null 2>&1   # لفوق (نشوف اللي فوق)
    else
      adb shell input swipe 540 1800 540 900 250 >/dev/null 2>&1   # لتحت
    fi
    sleep 1
  done
  return 1
}

echo "== قفل شاشة الأذونات والوصول للإعدادات"
# نستنى لغاية ما شاشة معروفة تبان
for i in $(seq 1 20); do
  dump
  if python3 tools/emu_pin_widgets.py find 'تم' >/dev/null 2>&1 ||      python3 tools/emu_pin_widgets.py find 'الودجت وإزاي تضيفها' >/dev/null 2>&1 ||      python3 tools/emu_pin_widgets.py find 'الإعدادات' >/dev/null 2>&1; then break; fi
  sleep 2
done
# اقفل شاشة الأذونات بـ«تم» (بتظهر مرة واحدة بعد أول فتح)
# زرار «تم» في آخر صفحة الأذونات — بننزل لتحت الصفحة الأول وبعدين ندوسه، ونتأكد إن الشاشة اتغيّرت
for i in $(seq 1 8); do
  dump
  if python3 tools/emu_pin_widgets.py find 'الودجت وإزاي تضيفها' >/dev/null 2>&1; then break; fi
  P="$(python3 tools/emu_pin_widgets.py find 'تم' 2>/dev/null)"
  if [ -n "$P" ]; then
    echo "   دوس «تم» عند $P (محاولة $i)"
    adb shell input tap $P; sleep 3
    dump
    if ! python3 tools/emu_pin_widgets.py find 'تم' >/dev/null 2>&1; then break; fi
  fi
  adb shell input swipe 540 1800 540 700 300 >/dev/null 2>&1
  sleep 1
done
# لو الشاشة لسه مصمّمة، اخرج منها بالرجوع
for i in 1 2 3; do
  dump
  if python3 tools/emu_pin_widgets.py find 'الودجت وإزاي تضيفها' >/dev/null 2>&1; then break; fi
  adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
  sleep 2
done
dump
echo "   الشاشة الحالية:"; python3 tools/emu_pin_widgets.py texts 2>/dev/null | head -6 | sed 's/^/     /' 
adb exec-out screencap -p > shot-pin-home.png 2>/dev/null

echo "== الإعدادات ← الودجت"
dump
if python3 tools/emu_pin_widgets.py find 'الودجت وإزاي تضيفها' >/dev/null 2>&1; then
  echo "   كارت الودجت ظاهر"
else
  # وِرد ماعندوش شريط تنقل سفلي (اتشال في 473): «الإعدادات» كارت في شبكة الرئيسية تحت،
  # فلازم نسكرول الرئيسية لحد ما يبان. المحاولة القديمة كانت بتدور على تاب مش موجود.
  found=no
  prev=""
  for i in $(seq 1 14); do
    dump
    if python3 tools/emu_pin_widgets.py find 'الإعدادات' >/dev/null 2>&1; then found=yes; break; fi
    # سحبة واحدة من نقطة واحدة مش كفاية: كارت «صدقة جارية» قابل للدوس وممكن يبلع الإيماءة،
    # فبنجرّب أربع هندسات مختلفة ونقارن الـdump قبل وبعد عشان نعرف إن الصفحة بتتسكرول فعلًا.
    cur="$(md5sum ui-pin.xml 2>/dev/null | cut -d' ' -f1)"
    [ "$cur" = "$prev" ] && echo "   السحبة $i ما غيّرتش الشاشة"
    prev="$cur"
    case "$i" in
      1|2|3) adb shell input swipe 1000 2000 1000 700 600 >/dev/null 2>&1 ;;
      4|5|6) adb shell input swipe 200 2000 200 700 600 >/dev/null 2>&1 ;;
      7|8|9) adb shell input swipe 540 2150 540 650 900 >/dev/null 2>&1 ;;
      *)     adb shell input swipe 1000 1900 1000 500 1200 >/dev/null 2>&1 ;;
    esac
    sleep 2
  done
  [ "$found" = yes ] || { dump; python3 tools/emu_pin_widgets.py texts | head -40; fail "مش لاقي كارت الإعدادات في الرئيسية بعد السكرول"; }
  tap_text 'الإعدادات' 8 || { dump; fail "مش قادر أدوس على كارت الإعدادات"; }
  sleep 3
fi
# شاشة الإعدادات أول ما تتفتح بيظهر فوقها جولة إرشاد («1/9 · التالي · تخطي · اقفل كل الإرشادات»)
# وبتمنع الوصول للكروت تحتها. بنقفلها الأول، وبعدين بندور على الكارت.
for L in 'اقفل كل الإرشادات' 'تخطي' 'Skip' 'Close'; do
  dump
  if python3 tools/emu_pin_widgets.py find "$L" >/dev/null 2>&1; then
    echo "   بقفل جولة الإرشاد بـ«$L»"
    tap_text "$L" 3 || true
    sleep 2
    break
  fi
done
# قفل الجولة بيروح لشاشة «الجديد» مش للإعدادات، فبنرجع بالباك لحد ما عنوان الإعدادات يبان تاني.
for i in 1 2 3; do
  dump
  python3 tools/emu_pin_widgets.py find 'الودجت وإزاي تضيفها' >/dev/null 2>&1 && break
  python3 tools/emu_pin_widgets.py find 'الإعدادات' >/dev/null 2>&1 || { adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1; sleep 2; }
  python3 tools/emu_pin_widgets.py find 'الودجت وإزاي تضيفها' >/dev/null 2>&1 && break
  # الكارت ممكن يكون تحت: سحبة واحدة جوه الإعدادات
  adb shell input swipe 1000 2000 1000 800 600 >/dev/null 2>&1; sleep 2
done
tap_text 'الودجت وإزاي تضيفها' 14 || { dump; python3 tools/emu_pin_widgets.py texts | head -40; fail "مش لاقي كارت الودجت"; }
sleep 4
adb exec-out screencap -p > shot-pin-gallery.png 2>/dev/null

pin_one() {
  local name="$1" provider="$2"
  echo "— $name"
  for attempt in 1 2 3 4 5 6; do
    dump
    P="$(python3 tools/emu_pin_widgets.py add-under "$name" 2>/dev/null)"
    if [ -n "$P" ]; then
      adb shell input tap $P
      sleep 4
      # تأكيد اللانشر: «أضف تلقائيًا» أو «Add automatically» أو «إضافة»
      for k in 1 2 3 4 5 6; do
        dump
        C="$(python3 tools/emu_pin_widgets.py find 'أضف تلقائيًا' 2>/dev/null)"
        [ -z "$C" ] && C="$(python3 tools/emu_pin_widgets.py find 'Add automatically' 2>/dev/null)"
        [ -z "$C" ] && C="$(python3 tools/emu_pin_widgets.py find 'إضافة' 2>/dev/null)"
        if [ -n "$C" ]; then adb shell input tap $C; sleep 5; break; fi
        sleep 2
      done
      break
    fi
    adb shell input swipe 540 1800 540 900 300 >/dev/null 2>&1
    sleep 1
  done
  adb logcat -d -s WIRD_WIDGET:* 2>/dev/null | grep -E "pin (request|result)" | tail -3 | sed 's/^/     /'
}

pin_one 'وِردي الحالي (تم)' 'WirdDoneWidgetReceiver'
pin_one 'آية اليوم (تم)' 'halqa.VerseDoneHalqaReceiver'
pin_one 'مواقيت الصلاة (طولية)' 'PrayerWidgetReceiver'
pin_one 'تسبيح سريع' 'TasbeehWidgetReceiver'
pin_one 'ساعة القاهرة ومكة' 'photo.PhClockWorldWidgetReceiver'

sleep 3
adb exec-out screencap -p > shot-pin-after.png 2>/dev/null
echo "== نتيجة الـpin من اللوج"
adb logcat -d -s WIRD_WIDGET:* 2>/dev/null | grep -E "pin request|pin result" | tr -d '\r' | tee aw-pin.txt
echo "== الودجت اللي على الهوم دلوقتي"
adb shell dumpsys appwidget 2>/dev/null | grep -E "provider=|appWidgetId=" | tr -d '\r' | tee aw-instances.txt | head -30

PLACED=$(grep -c "pin result=added" aw-pin.txt 2>/dev/null || echo 0)
echo "PIN-RESULT: placed=$PLACED of 5"
[ "$PLACED" -ge 1 ] || fail "ولا ودجت نزلت من جوه التطبيق"
echo "PIN-PROOF: PASS placed=$PLACED"
