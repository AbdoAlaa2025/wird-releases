#!/usr/bin/env python3
"""يعدّ ودجتات وِرد في منتقي اللانشر بثلاث طرق مستقلة عن بعض، عشان نخرج من شكّ التمرير.

(١) عدّ عادي في الوضع الحالي. (٢) تصغير الكثافة (density) عشان كل الودجتات تبان في شاشة واحدة.
(٣) تمرير بطيء (٢ ثانية) من نص الشاشة. كل طريقة بتطبع بصمة الشاشة وأسماء الودجت.
"""
import hashlib, os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=300):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def dump(tag):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    open(os.path.join(OUT, f"wf-{tag}.xml"), "w").write(xml)
    names = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        rid = re.search(r'resource-id="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        lab = (tx.group(1) if tx else "").strip()
        if rid and rid.group(1).endswith(":id/widget_name") and lab:
            names.append(lab)
    return names, hashlib.md5(xml.encode()).hexdigest()[:10]

def find(xml_words):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        out.append({"label": (tx.group(1) if tx else "").strip(), "cx": (x1+x2)//2, "cy": (y1+y2)//2})
    for n in out:
        if any(w.lower() in n["label"].lower() for w in xml_words): return n
    return None

sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
opened = False
for (x, y) in [(540, 1500), (540, 900), (900, 1400), (540, 700), (200, 1900), (900, 1900)]:
    sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
    w = find(["widgets", "الودجات", "الودجت", "أدوات"])
    if w:
        sh(f"adb shell input tap {w['cx']} {w['cy']}"); time.sleep(4)
        for _ in range(8):
            t = find(["وِرد", "wird"])
            if t:
                sh(f"adb shell input tap {t['cx']} {t['cy']}"); time.sleep(4)
                opened = True
                break
            sh("adb shell input swipe 540 2200 540 600 800"); time.sleep(2)
        if opened: break
    sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)

if not opened:
    print("WIDGET-PICKER: FAIL (مش قادر أفتح منتقي الودجت)")
    raise SystemExit(1)

def report(tag):
    names, h = dump(tag)
    print(f"[{tag}] بصمة={h} عدد={len(names)} :: {' | '.join(names)}")
    return names

allnames = []
def add(ns):
    for n in ns:
        if n not in allnames: allnames.append(n)

print(f"الكثافة الأصلية: {sh('adb shell wm density').strip()}")
add(report("original"))

for d in ("280", "240"):
    sh(f"adb shell wm density {d}"); time.sleep(4)
    add(report(f"density-{d}"))
sh("adb shell wm density reset"); time.sleep(4)

add(report("after-reset"))
sh("adb shell input swipe 540 1900 540 400 2000"); time.sleep(3)
add(report("slow-swipe-1"))
sh("adb shell input swipe 540 1900 540 400 2000"); time.sleep(3)
add(report("slow-swipe-2"))

print("== اتحاد كل الطرق:")
for s in allnames: print("   ", s)
print(f"WIDGET-PICKER-COUNT-UNION: {len(allnames)}")
