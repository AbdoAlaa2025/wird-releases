#!/usr/bin/env bash
# يسجّل الـAPK ويطبع كل اللي النظام عارفه عن مزوّدي ودجت وِرد: العدد، وكل مزوّد بحقوله
# (minWidth/minHeight/targetCell/resizeMode/preview) — عشان نعرف إذا النظام شايفهم كلهم صح
# ولا واحد منهم مسجّل بحقول غلط فاللانشر بيسقطه من المنتقي.
set -u
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
[ -f app.apk ] || { echo "::error::مفيش app.apk"; exit 1; }
adb install -r app.apk || { echo "::error::التركيب فشل"; exit 1; }
adb shell pm grant com.aladdinadv.wird android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
# لازم التطبيق يتشغّل مرة عشان يتسجّل عند النظام
adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 12
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 3
echo "== كل مزوّدي وِرد عند النظام:"
adb shell dumpsys appwidget 2>/dev/null | grep -o 'com.aladdinadv.wird/[A-Za-z0-9_.]*' | sort -u | tee aw-providers.txt | sed 's/^/   /'
echo "   COUNT: $(wc -l < aw-providers.txt)"
echo "== تفاصيل كل مزوّد:"
adb shell dumpsys appwidget 2>/dev/null > aw-full.txt
python3 - <<'PY'
import re
s=open('aw-full.txt',encoding='utf-8',errors='replace').read()
blocks=re.split(r'\n(?=\s*(?:AppWidgetProviderInfo|Provider\{|provider))', s)
n=0
for b in blocks:
    if 'com.aladdinadv.wird' in b:
        n+=1
        lines=[l.strip() for l in b.strip().splitlines()[:14]]
        print("---- مزوّد", n)
        for l in lines: print("   ", l)
print("BLOCKS-WITH-PKG:", n)
PY
echo "== المزوّدين اللي اللانشر بيسأل عنهم (لو مذكورين):"
grep -c 'com.aladdinadv.wird' aw-full.txt || true
