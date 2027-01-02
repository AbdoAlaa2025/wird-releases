#!/usr/bin/env bash
# 539: تشخيص ليه ودجت «وِرد: مواقيت الصلاة (أشكال)» مش بيتحط على الشاشة.
# بيفتح المنتقي، بينضّف اللوج، بيحاول بسحب بطيء (ضغطة ٢ ثانية)، وبعدين بيسحب اللوج كله ويدوّر على استثناءات.
set -u
adb wait-for-device
adb shell settings put global hide_error_dialogs 1 >/dev/null 2>&1
adb shell svc power stayon true >/dev/null 2>&1 || true
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
[ -f app.apk ] || { echo "::error::مفيش app.apk"; exit 1; }
adb install -r app.apk || { echo "::error::التركيب فشل"; exit 1; }
adb shell pm grant com.aladdinadv.wird android.permission.POST_NOTIFICATIONS >/dev/null 2>&1 || true
adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 12
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 4
OUTDIR=. python3 tools/emu_wdiag2.py || echo "::warning::سكربت التشخيص مكملش"
adb logcat -d -v brief > logcat-diag.txt 2>/dev/null || true
echo "=== استثناءات/كلمات مفتاحية ==="
grep -aiE 'RemoteViews|BadXml|InflateException|ClassNotFoundException|SecurityException|android\.appwidget|AppWidgetHost|updateAppWidget|wird' logcat-diag.txt | head -40 | cut -c1-240
