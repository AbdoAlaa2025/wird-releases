#!/usr/bin/env python3
"""يعيد عدّ ودجتات وِرد في منتقي اللانشر، بتمرير مُتحقَّق منه (بيانات مختلفة كل مرة).

الفرق عن النسخة القديمة: التمرير من نص الشاشة (x=540) مش من الحرف (x=1060 كان على
شريط جانبي بياخد اللمسة)، وبنطبع بصمة كل لقطة عشان يبان إن القايمة اتحركت فعلًا.
"""
import hashlib, os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=300):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def dump(tag):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    open(os.path.join(OUT, f"w3-{tag}.xml"), "w").write(xml)
    nodes = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        rid = re.search(r'resource-id="([^"]*)"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        nodes.append({"label": (tx.group(1) if tx else "").strip(),
                      "rid": (rid.group(1) if rid else ""),
                      "cx": (x1+x2)//2, "cy": (y1+y2)//2})
    return nodes, hashlib.md5(xml.encode()).hexdigest()[:10]

def find(nodes, words):
    for n in nodes:
        if any(w.lower() in n["label"].lower() for w in words): return n
    return None

def widget_names(nodes):
    """أسماء الودجت = نصوص عناصر widget_name بس (مش وصف الودجت ولا الأبعاد)."""
    return [n["label"] for n in nodes if n["rid"].endswith(":id/widget_name") and n["label"]]

sh("adb root >/dev/null 2>&1"); time.sleep(2)
sh("adb shell setprop log.tag.Launcher VERBOSE")
sh("adb shell setprop log.tag.WidgetsModel VERBOSE")
sh("adb shell am force-stop com.google.android.apps.nexuslauncher"); time.sleep(3)
sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(6)

opened = False
for (x, y) in [(540, 1500), (540, 900), (900, 1400), (540, 700), (200, 1900), (900, 1900)]:
    sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
    nodes, _ = dump("longpress")
    w = find(nodes, ["widgets", "الودجات", "الودجت", "أدوات"])
    if w:
        sh(f"adb shell input tap {w['cx']} {w['cy']}"); time.sleep(4)
        for _ in range(8):
            nodes, _ = dump("sheet")
            t = find(nodes, ["وِرد", "wird"])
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

allnames, hashes = [], []
for i in range(10):
    nodes, h = dump(f"grid-{i}")
    names = widget_names(nodes)
    hashes.append(h)
    for n in names:
        if n not in allnames: allnames.append(n)
    print(f"لقطة {i}: بصمة={h}  أسماء={len(names)}  {' | '.join(names)}")
    sh("adb shell input swipe 540 1900 540 700 500"); time.sleep(2)

print(f"بصمات مختلفة: {len(set(hashes))} من {len(hashes)}")
print("== أسماء ودجتات وِرد في المنتقي (اتحاد كل اللقطات):")
for s in allnames: print("   ", s)
print(f"WIDGET-PICKER-COUNT: {len(allnames)}")
