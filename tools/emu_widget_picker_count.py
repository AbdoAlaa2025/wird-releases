#!/usr/bin/env python3
"""يعدّ ودجتات وِرد اللي بتظهر فعلاً في منتقي اللانشر، مع السكرول لآخر القايمة.

الفرق عن emu_place_four: ده بيسكرول لحد الآخر ويجمع كل الأسماء، مش بيقف أول ما يلاقي حاجة.
"""
import os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=240):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def dump(tag):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    open(os.path.join(OUT, f"ui-pick-{tag}.xml"), "w").write(xml)
    nodes = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        nodes.append({"label": (tx.group(1) if tx else "").strip(), "cx": (x1+x2)//2, "cy": (y1+y2)//2})
    return nodes

def find(nodes, words):
    for n in nodes:
        if any(w.lower() in n["label"].lower() for w in words): return n
    return None

sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
opened = False
for (x, y) in [(540, 1500), (540, 900), (900, 1400), (540, 700), (200, 1900), (900, 1900)]:
    sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
    nodes = dump("longpress")
    w = find(nodes, ["widgets", "الودجات", "الودجت", "أدوات"])
    if w:
        sh(f"adb shell input tap {w['cx']} {w['cy']}"); time.sleep(4)
        for _ in range(8):
            nodes = dump("sheet")
            t = find(nodes, ["وِرد", "wird"])
            if t:
                sh(f"adb shell input tap {t['cx']} {t['cy']}"); time.sleep(4)
                opened = True
                break
            sh("adb shell input swipe 1060 2200 1060 600 800"); time.sleep(2)
        if opened: break
    sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)

if not opened:
    print("WIDGET-PICKER: FAIL (مش قادر أفتح منتقي الودجت)")
    raise SystemExit(1)

seen = []
for i in range(12):
    nodes = dump(f"grid-{i}")
    for n in nodes:
        lab = n["label"]
        if "وِرد" in lab and lab not in seen:
            seen.append(lab)
    sh("adb shell input swipe 1060 2200 1060 600 800"); time.sleep(2)

print("== أسماء ودجتات وِرد في المنتقي:")
for s in seen: print("   ", s)
print(f"WIDGET-PICKER-COUNT: {len(seen)}")
