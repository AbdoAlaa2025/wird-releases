#!/usr/bin/env python3
"""يعدّ ودجتات وِرد في المنتقي بعد تصغير الكثافة **قبل** فتح المنتقي.

المحاولة السابقة غيّرت الكثافة والمنتقي مفتوح فخرجنا من القايمة (صفر اسم).
هنا: نغيّر الكثافة، نعيد تشغيل اللانشر، نفتح المنتقي، نعدّ. لو الخمسة موجودين
هيبانوا كلهم في شاشة واحدة من غير أي سكرول.
"""
import hashlib, os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=300):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def dump(tag):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    open(os.path.join(OUT, f"w2-{tag}.xml"), "w").write(xml)
    names = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        rid = re.search(r'resource-id="([^"]*)"', t)
        if not re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t): continue
        lab = (tx.group(1) if tx else "").strip()
        if rid and rid.group(1).endswith(":id/widget_name") and lab:
            names.append(lab)
    return names, hashlib.md5(xml.encode()).hexdigest()[:10]

def find(words):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        lab = (tx.group(1) if tx else "").strip()
        if any(w.lower() in lab.lower() for w in words):
            x1, y1, x2, y2 = map(int, b.groups())
            return {"label": lab, "cx": (x1+x2)//2, "cy": (y1+y2)//2}
    return None

def open_picker():
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(4)
    for (x, y) in [(540, 1500), (540, 900), (900, 1400), (540, 700), (200, 1900), (900, 1900)]:
        sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
        w = find(["widgets", "الودجات", "الودجت", "أدوات"])
        if w:
            sh(f"adb shell input tap {w['cx']} {w['cy']}"); time.sleep(4)
            for _ in range(8):
                t = find(["وِرد", "wird"])
                if t:
                    sh(f"adb shell input tap {t['cx']} {t['cy']}"); time.sleep(4)
                    return True
                sh("adb shell input swipe 540 2200 540 600 800"); time.sleep(2)
        sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)
    return False

allnames = []
def add(ns):
    for n in ns:
        if n not in allnames: allnames.append(n)

print(f"الكثافة الأصلية: {sh('adb shell wm density').strip()}")
for d in ("280", "240"):
    sh(f"adb shell wm density {d}"); time.sleep(3)
    sh("adb shell am force-stop com.google.android.apps.nexuslauncher"); time.sleep(3)
    ok = open_picker()
    if not ok:
        print(f"[density-{d}] FAIL: المنتقي مفتحش")
        continue
    ns, h = dump(f"density-{d}")
    print(f"[density-{d}] بصمة={h} عدد={len(ns)} :: {' | '.join(ns)}")
    add(ns)
    # بحث لاتيني في خانة البحث كطريق تالت
    s = find(["search", "بحث"])
    if s:
        sh(f"adb shell input tap {s['cx']} {s['cy']}"); time.sleep(2)
        sh('adb shell input text "wird"'); time.sleep(4)
        ns2, h2 = dump(f"density-{d}-search")
        print(f"[density-{d}-search] بصمة={h2} عدد={len(ns2)} :: {' | '.join(ns2)}")
        add(ns2)
    sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)

sh("adb shell wm density reset"); time.sleep(2)
sh("adb shell am force-stop com.google.android.apps.nexuslauncher"); time.sleep(2)
sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
print("== اتحاد كل الطرق:")
for s in allnames: print("   ", s)
print(f"WIDGET-PICKER-COUNT-UNION: {len(allnames)}")
