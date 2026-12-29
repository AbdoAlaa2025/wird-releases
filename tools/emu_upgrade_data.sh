#!/usr/bin/env bash
# فحص الترقية الحقيقي: التطبيق القديم، بيانات مستخدم حقيقية من جوه التطبيق، ترقية، وبعدين
# نتأكد إن نفس البيانات لسه موجودة.
#
# الدرس (٢٩ ديسمبر، من AI Community): فحص ترقية بيدوّر على اسم ملف ثابت أو بيتأكد إن التطبيق
# فتح بس، بيقول «تمام» وهو مش بيفحص حاجة. هنا:
#   ١) ملفات قاعدة البيانات بتتكتشف من مجلد databases نفسه — ولو مفيش ملف، الفحص بيفشل.
#   ٢) البيانات بتتعمل من جوه التطبيق (خطة وِرد)، مش بحقن صفوف في جدول مش عارفين أعمدته.
#   ٣) بعد الترقية: عدد صفوف كل جدول ما ينقصش، وخطة الوِرد لسه في DataStore.
set -u
fail() { echo "::error::$1"; exit 1; }
PKG=com.aladdinadv.wird
PKGDIR=/data/data/$PKG

adb wait-for-device
adb shell settings put global hide_error_dialogs 1
adb root >/dev/null 2>&1 || true; sleep 4; adb wait-for-device
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

adb install -r prev.apk || fail "تثبيت النسخة القديمة فشل"
VC_BEFORE=$(adb shell dumpsys package $PKG | grep -m1 -o 'versionCode=[0-9]*' | tr -d '\r')
echo "== النسخة القديمة: $VC_BEFORE"
[ -n "$VC_BEFORE" ] || fail "مقدرتش أقرا versionCode للنسخة القديمة"

echo "== بنقفل شاشات أول فتح قبل أي تشغيل (زي مسار الودجتات)"
PKGDIR=/data/data/$PKG
UIDGID="$(adb shell stat -c '%u:%g' $PKGDIR 2>/dev/null | tr -d '\r')"
if [ -n "$UIDGID" ]; then
  adb shell mkdir -p $PKGDIR/shared_prefs 2>/dev/null || true
  printf '%s\n' '<?xml version="1.0" encoding="utf-8" standalone="yes" ?>' '<map>' '    <int name="seen_code" value="9999" />' '</map>' > /tmp/p_whatsnew.xml
  printf '%s\n' '<?xml version="1.0" encoding="utf-8" standalone="yes" ?>' '<map>' '    <boolean name="alafasy_offer_done" value="true" />' '</map>' > /tmp/p_prompts.xml
  adb push /tmp/p_whatsnew.xml $PKGDIR/shared_prefs/wird_whatsnew.xml >/dev/null 2>&1 || true
  adb push /tmp/p_prompts.xml $PKGDIR/shared_prefs/wird_prompts.xml >/dev/null 2>&1 || true
  adb shell chown $UIDGID $PKGDIR/shared_prefs/wird_whatsnew.xml $PKGDIR/shared_prefs/wird_prompts.xml 2>/dev/null || true
  adb shell chmod 660 $PKGDIR/shared_prefs/wird_whatsnew.xml $PKGDIR/shared_prefs/wird_prompts.xml 2>/dev/null || true
  echo "   prefs written (owner $UIDGID)"
fi

echo "== بنعمل بيانات مستخدم حقيقية من جوه التطبيق (خطة وِرد)"
OUTDIR=. python3 tools/emu_wird_seed.py || fail "بناء خطة وِرد في التطبيق فشل — مفيش بيانات نختبر بيها"
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 2

echo "== ملفات قاعدة البيانات، من المجلد نفسه مش من اسم محفوظ"
adb shell "ls -la $PKGDIR/databases" > databases-list-before.txt 2>&1 || true
cat databases-list-before.txt
DBS=$(adb shell "ls $PKGDIR/databases 2>/dev/null" | tr -d '\r' | grep -E '\.db$' || true)
[ -n "$DBS" ] || fail "مفيش ملف .db في $PKGDIR/databases — فحص الترقية ده هيكون أعمى، فمش بنعدّيه"
rm -rf db-before; mkdir -p db-before
for db in $DBS; do
  adb pull "$PKGDIR/databases/$db" "db-before/$db" >/dev/null 2>&1 || fail "سحب $db فشل"
done

: > db-counts-before.txt
for f in db-before/*.db; do
  for t in $(sqlite3 "$f" ".tables" | tr -s ' \t' '\n' | grep -v '^$'); do
    printf '%s\t%s\t%s\n' "$(basename "$f")" "$t" "$(sqlite3 "$f" "select count(*) from \"$t\"")" >> db-counts-before.txt
  done
done
echo "-- عدد الصفوف قبل:"; cat db-counts-before.txt
TOTAL_BEFORE=$(awk -F'\t' '{s+=$3} END {print s+0}' db-counts-before.txt)
echo "== إجمالي الصفوف قبل الترقية: $TOTAL_BEFORE"
[ "$TOTAL_BEFORE" -gt 0 ] || fail "قاعدة البيانات موجودة بس فاضية — مفيش صفوف نتحقق منها، والفحص هيكون أعمى"

echo "== بيانات الإعدادات (خطة الوِرد) قبل الترقية"
rm -rf ds-before; mkdir -p ds-before
for f in $(adb shell "ls $PKGDIR/files/datastore 2>/dev/null" | tr -d '\r'); do
  adb pull "$PKGDIR/files/datastore/$f" "ds-before/$f" >/dev/null 2>&1 || true
done
ls -l ds-before > datastore-before.txt 2>&1 || true
cat datastore-before.txt
grep -al 'الفاتحة' ds-before/* > datastore-wird-before.txt 2>/dev/null || true
cat datastore-wird-before.txt
[ -s datastore-wird-before.txt ] || fail "مفيش خطة وِرد في DataStore قبل الترقية — الاختبار هيكون أعمى"

echo "== الترقية"
adb install -r app.apk > upgrade-install-new.txt 2>&1 || { cat upgrade-install-new.txt; fail "الترقية فشلت"; }
cat upgrade-install-new.txt
VC_AFTER=$(adb shell dumpsys package $PKG | grep -m1 -o 'versionCode=[0-9]*' | tr -d '\r')
echo "== النسخة بعد: $VC_AFTER"
[ -n "$VC_AFTER" ] || fail "مقدرتش أقرا versionCode بعد الترقية"
[ "$VC_AFTER" != "$VC_BEFORE" ] || fail "النسخة ما اتغيّرتش ($VC_BEFORE) — الترقية ما حصلتش"

echo "== البيانات بعد الترقية"
rm -rf db-after; mkdir -p db-after
for db in $DBS; do
  adb pull "$PKGDIR/databases/$db" "db-after/$db" >/dev/null 2>&1 || fail "سحب $db بعد الترقية فشل — ملف القاعدة مش موجود"
done
: > db-counts-after.txt
for f in db-after/*.db; do
  for t in $(sqlite3 "$f" ".tables" | tr -s ' \t' '\n' | grep -v '^$'); do
    printf '%s\t%s\t%s\n' "$(basename "$f")" "$t" "$(sqlite3 "$f" "select count(*) from \"$t\"")" >> db-counts-after.txt
  done
done
echo "-- عدد الصفوف بعد:"; cat db-counts-after.txt
TOTAL_AFTER=$(awk -F'\t' '{s+=$3} END {print s+0}' db-counts-after.txt)
echo "== إجمالي الصفوف بعد الترقية: $TOTAL_AFTER"

rm -rf ds-after; mkdir -p ds-after
for f in $(adb shell "ls $PKGDIR/files/datastore 2>/dev/null" | tr -d '\r'); do
  adb pull "$PKGDIR/files/datastore/$f" "ds-after/$f" >/dev/null 2>&1 || true
done
grep -al 'الفاتحة' ds-after/* > datastore-wird-after.txt 2>/dev/null || true
cat datastore-wird-after.txt

BAD=0
while IFS=$'\t' read -r dbtable t before; do
  after=$(awk -F'\t' -v d="$dbtable" -v t="$t" '$1==d && $2==t {print $3}' db-counts-after.txt)
  after=${after:-0}
  if [ "$after" -lt "$before" ]; then
    echo "::error::$dbtable.$t كان $before صف وبقى $after بعد الترقية"
    BAD=1
  fi
done < db-counts-before.txt
[ "$BAD" = "0" ] || fail "الترقية ضيّعت صفوف من قاعدة البيانات"
[ -s datastore-wird-after.txt ] || fail "خطة الوِرد اختفت من DataStore بعد الترقية"

echo "UPGRADE-DATA OK: $VC_BEFORE -> $VC_AFTER, rows $TOTAL_BEFORE -> $TOTAL_AFTER, wird plan still present"
