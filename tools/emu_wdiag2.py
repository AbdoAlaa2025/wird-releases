#!/usr/bin/env python3
"""539: تشخيص تحطيط الودجت: منتقي → نضّف اللوج → سحب بطيء → اللوج."""
import os, re, subprocess, time
OUT = os.environ.get("OUTDIR", ".")
NAME = os.environ.get("WIDGET_NAME", "مواقيت الصلاة")

def sh(c, t=180):
    return subprocess.run(c, shell=True, capture_output=True, text=True, timeout=t).stdout

def nodes(tag=None):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    if tag: open(os.path.join(OUT, f"dg-{tag}.xml"), "w").write(xml)
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t); cd = re.search(r'content-desc="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        lab = ((tx.group(1) if tx else "") + " " + (cd.group(1) if cd else "")).strip()
        out.append({"label": lab, "cx": (x1+x2)//2, "cy": (y1+y2)//2, "x1": x1, "y1": y1, "x2": x2, "y2": y2})
    return out

def find(ns, words):
    for w in words:
        for n in ns:
            if w in n["label"]: return n
    return None

def open_picker():
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(4)
    for (x, y) in [(540, 1300), (540, 800), (800, 1200), (540, 600)]:
        sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
        w = find(nodes(), ["widgets", "الودجات", "الودجت", "أدوات"])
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

if not open_picker():
    print("::error::المنتقي مفتحش"); raise SystemExit(1)

ns = nodes("picker")
labs = [n["label"] for n in ns if n["label"]]
print("PICKER-LABELS:", " | ".join(labs[:18]))
tgt = None
for n in ns:
    if NAME in n["label"]:
        tgt = n; break
if not tgt:
    print("::error::«" + NAME + "» مش في المنتقي")
    sh("adb exec-out screencap -p > dg-picker.png"); raise SystemExit(1)
print("TARGET:", tgt["label"], tgt["cx"], tgt["cy"])

sh("adb logcat -c")
time.sleep(1)
# سحب بطيء: ضغطة ٢ ثانية، بعدها حركة على ١٢ خطوة في ~٢٫٤ ثانية، وبعدها رفع.
x, y = tgt["cx"], tgt["cy"]
sh(f"adb shell input motionevent DOWN {x} {y}"); time.sleep(2.0)
tx, ty = 540, 900
for k in range(1, 13):
    sh(f"adb shell input motionevent MOVE {x + (tx-x)*k//12} {y + (ty-y)*k//12}"); time.sleep(0.2)
time.sleep(0.8)
sh(f"adb shell input motionevent UP {tx} {ty}")
time.sleep(6)
sh("adb exec-out screencap -p > dg-after-drag.png")
sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
sh("adb exec-out screencap -p > dg-home.png")
ns2 = nodes("home")
hits = [n["label"] for n in ns2 if "وِرد" in n["label"] or "مواقيت" in n["label"]]
print("HOME-HITS:", hits[:6])
print("PLACED:", bool(hits))
dump = sh("adb shell dumpsys appwidget")
print("APPWIDGET-COUNT:", re.findall(r"widgets\.size=(\d+)", dump)[:2])
seg = dump.split("PhPrayerLooksWidgetReceiver")
print("PROVIDER-SEG:", (seg[1][:200] if len(seg) > 1 else "مش موجود"))
