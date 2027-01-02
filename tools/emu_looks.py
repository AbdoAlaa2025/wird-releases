#!/usr/bin/env python3
"""535: يصوّر ودجت «مواقيت الصلاة — ١٢ شكل» على الشاشة الرئيسية، وبعده شاشة الشكل وفيها الـ١٢ كلهم.

الطريق: منتقي ودجات اللانشر → سحب الخلية اللي اسمها فيه «١٢ شكل» → الشاشة الرئيسية → لقطة،
وبعدين نقرا appWidgetId من dumpsys appwidget ونفتح PhotoWidgetConfigActivity بيه مباشرة (مصدّرة)
عشان نلقط شاشة الشكل من غير أي تنقّل بالضغط.
"""
import os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=300):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def nodes(tag=None):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    if tag:
        open(os.path.join(OUT, f"lk-{tag}.xml"), "w").write(xml)
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        rid = re.search(r'resource-id="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        out.append({"label": (tx.group(1) if tx else "").strip(), "rid": (rid.group(1) if rid else ""),
                    "cx": (x1 + x2) // 2, "cy": (y1 + y2) // 2})
    return out

def find(ns, words):
    for n in ns:
        if any(w.lower() in n["label"].lower() for w in words): return n
    return None

def open_picker():
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(4)
    for (x, y) in [(540, 1300), (540, 800), (800, 1200), (540, 600)]:
        sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
        ns = nodes()
        w = find(ns, ["widgets", "الودجات", "الودجت"])
        if w:
            sh(f"adb shell input tap {w['cx']} {w['cy']}"); time.sleep(4)
            for _ in range(8):
                ns = nodes()
                t = find(ns, ["وِرد", "wird"])
                if t:
                    sh(f"adb shell input tap {t['cx']} {t['cy']}"); time.sleep(4)
                    return True
                sh("adb shell input swipe 540 1800 540 500 800"); time.sleep(2)
    return False

def drag(x1, y1, x2, y2):
    sh(f"adb shell input motionevent DOWN {x1} {y1}"); time.sleep(1.2)
    for k in range(1, 7):
        sh(f"adb shell input motionevent MOVE {x1 + (x2 - x1) * k // 6} {y1 + (y2 - y1) * k // 6}"); time.sleep(0.15)
    time.sleep(0.6)
    sh(f"adb shell input motionevent UP {x2} {y2}")

# المدينة: الودجت مش بيرسم مواقيت من غير مدينة مختارة. بنختار القاهرة من شاشة التطبيق نفسها.
# 536: المدينة: بنحط إحداثيات القاهرة في المحاكي الأول، فالبرنامج يقدر يحدّدها بنفسه لو الشاشة بتسأل.
sh("adb emu geo fix 31.2357 30.0444")
sh("adb shell pm grant com.aladdinadv.wird android.permission.ACCESS_FINE_LOCATION")
sh("adb shell pm grant com.aladdinadv.wird android.permission.ACCESS_COARSE_LOCATION")
sh("adb shell am force-stop com.aladdinadv.wird"); time.sleep(2)
sh("adb shell monkey -p com.aladdinadv.wird -c android.intent.category.LAUNCHER 1"); time.sleep(10)
ns0 = nodes("start")
pick = find(ns0, ["اختيار المدينة", "choose your city", "المدينة يدويًا"])
if pick:
    sh(f"adb shell input tap {pick['cx']} {pick['cy']}"); time.sleep(4)
    ns1 = nodes("cities")
    c = find(ns1, ["القاهرة", "Cairo"])
    if c:
        sh(f"adb shell input tap {c['cx']} {c['cy']}"); time.sleep(4)
        print("CITY: القاهرة اتاختارت")
    else:
        print("CITY: مش لاقي القاهرة ·", [n["label"] for n in ns1 if n["label"]][:12])
else:
    print("CITY: مش لاقي زرار اختيار المدينة ·", [n["label"] for n in ns0 if n["label"]][:12])
sh("adb shell am force-stop com.aladdinadv.wird"); time.sleep(2)

sh("adb shell wm density 200"); time.sleep(2)
sh("adb shell am force-stop com.google.android.apps.nexuslauncher")
sh("adb shell pm clear com.google.android.apps.nexuslauncher"); time.sleep(4)
sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(5)

if not open_picker():
    print("::error::المنتقي مفتحش"); raise SystemExit(1)

ns = nodes("picker")
cells = [n for n in ns if n["rid"].endswith(":id/widget_preview_container")]
names = [n["label"] for n in ns if n["rid"].endswith(":id/widget_name")]
print("خلايا المنتقي:", len(cells), "· أسماء:", names)
target = None
for i, nm in enumerate(names):
    if "١٢ شكل" in nm or "12 look" in nm.lower():
        target = i
        break
if target is None or target >= len(cells):
    print("::error::مش لاقي ودجت «١٢ شكل» في المنتقي — الأسماء:", names)
    sh(f"adb exec-out screencap -p > lk-picker-nofind.png")
    raise SystemExit(1)

print("بنسحب الخلية", target, "«", names[target], "»")
before = sh("adb shell dumpsys appwidget | grep -o 'widgets.size=[0-9]*'")
drag(cells[target]["cx"], cells[target]["cy"], 540, 900)
time.sleep(6)
sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
sh("adb exec-out screencap -p > looks-home.png")
ns2 = nodes("home")
print("نصوص الشاشة الرئيسية:", " | ".join([n["label"] for n in ns2 if n["label"]][:14]))

# 536: الودجت بقى فيه android:configure، فاللانشر بيفتح شاشة الشكل بنفسه بعد الإضافة — من غير am start.
time.sleep(6)
sh("adb exec-out screencap -p > looks-config.png")
nsC = nodes("config")
labels = [n["label"] for n in nsC if n["label"]]
print("شاشة الشكل:", " | ".join(labels[:24]))
opened = any(("شكل" in l) or ("الشكل" in l) or ("مواقيت" in l) for l in labels)
print("CONFIG-OPENED:", opened)
if opened:
    # نحفظ ونرجع للشاشة الرئيسية عشان اللقطة التانية تبان فيها الودجت بالشكل المختار
    save = find(nsC, ["حفظ", "تم", "موافق", "Save", "OK", "Done"])
    if save:
        sh(f"adb shell input tap {save['cx']} {save['cy']}"); time.sleep(5)
        print("SAVE: ", save["label"])
    else:
        print("SAVE: مفيش زرار حفظ ظاهر")
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(4)
    sh("adb exec-out screencap -p > looks-home.png")
    ns3 = nodes("home2")
    print("الشاشة الرئيسية بعد الحفظ:", " | ".join([n["label"] for n in ns3 if n["label"]][:14]))
sh("adb shell wm density reset")
print("LOOKS-DONE")
