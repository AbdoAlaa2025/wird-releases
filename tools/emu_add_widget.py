#!/usr/bin/env python3
"""يحاول يحط ودجت وِرد على الشاشة الرئيسية على المحاكي ويلقط لقطة.
كل خطوة بتطبع اللي شافته، ولو فشلت بيطلع بكود 2 مع الدامب محفوظ للتشخيص."""
import subprocess, re, sys, time, os

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=180):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def dump(tag):
    sh("adb shell uiautomator dump /sdcard/w.xml")
    xml = sh("adb shell cat /sdcard/w.xml")
    open(os.path.join(OUT, f"ui-{tag}.xml"), "w").write(xml)
    nodes = []
    for m in re.finditer(r"<node[^>]*>", xml):
        tag_s = m.group(0)
        t = re.search(r'text="([^"]*)"', tag_s)
        d = re.search(r'content-desc="([^"]*)"', tag_s)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag_s)
        if not b:
            continue
        x1, y1, x2, y2 = map(int, b.groups())
        label = ((t.group(1) if t else "") + " " + (d.group(1) if d else "")).strip()
        nodes.append((label, (x1 + x2) // 2, (y1 + y2) // 2))
    print(f"[{tag}] nodes={len(nodes)} labels={[n[0] for n in nodes if n[0]][:18]}")
    return nodes

def find(nodes, words):
    for n in nodes:
        low = n[0].lower()
        if any(w.lower() in low for w in words):
            return n
    return None

def tap(n):
    sh(f"adb shell input tap {n[1]} {n[2]}")
    print("tap", n[0], n[1], n[2])

def shot(name):
    sh(f"adb exec-out screencap -p > {os.path.join(OUT, name)}")

sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(4)
nodes = dump("home")
if not nodes:
    print("::error::uiautomator مش شغال")
    sys.exit(2)

# ١) اضغط مطوّل على مكان فاضي في الشاشة الرئيسية
opened = False
for (x, y) in [(540, 1500), (540, 900), (900, 1400)]:
    sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
    nodes = dump("after-longpress")
    w = find(nodes, ["widgets", "widget", "الودجات", "أدوات", "عناصر واجهة"])
    if w:
        tap(w); time.sleep(4); opened = True
        break
    sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)
if not opened:
    shot("shot-4-widget-fail-menu.png")
    print("::warning::قائمة الضغط المطوّل مظهرتش")
    sys.exit(2)

# ٢) دوّر على وِرد في قايمة الودجتات (القايمة أبجديّة، وِرد بالعربي فبينزل تحت)
target = None
for i in range(14):
    nodes = dump(f"picker-{i}")
    target = find(nodes, ["wird", "وِرد", "ورد"])
    if target:
        break
    sh("adb shell input swipe 540 1700 540 800 300")
    time.sleep(2)
if target is None:
    shot("shot-4-widget-fail-list.png")
    print("::warning::وِرد مش في قايمة الودجتات")
    sys.exit(2)
print("FOUND-IN-PICKER:", target[0])
shot("shot-4a-widget-picker.png")
tap(target); time.sleep(4)

# ٣) اختار أول معاينة واضغط «إضافة» لو موجودة
nodes = dump("previews")
prev = None
for n in nodes:
    if "وِرد" in n[0] or "wird" in n[0].lower():
        if "widget" in n[0].lower() or ":" in n[0]:
            prev = n
            break
if prev is None:
    print("::warning::مفيش معاينات للودجت")
    shot("shot-4-widget-fail-preview.png"); sys.exit(2)
print("preview node:", prev[0])
tap(prev); time.sleep(4)
nodes = dump("preview-open")
add = find(nodes, ["إضافة", "أضف", "add to home", "add"])
if add:
    tap(add); time.sleep(4)
else:
    print("no Add button; trying long-press + drag")
    sh(f"adb shell input swipe {prev[1]} {prev[2]} {prev[1]} {prev[2]} 1200"); time.sleep(2)
    sh(f"adb shell input swipe {prev[1]} {prev[2]} 540 1400 1200"); time.sleep(4)

sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
shot("shot-4-widget-home.png")
nodes = dump("home-after-add")
aw = sh("adb shell dumpsys appwidget")
open(os.path.join(OUT, "aw-with-widget.txt"), "w").write(aw)
inst = [l.strip() for l in aw.splitlines() if "appWidgetId" in l or "mBoundAppWidgets" in l]
print("appwidget instance lines:", len(inst))
for l in inst[:6]:
    print("  ", l)
hit = [n[0] for n in nodes if "وِرد" in n[0] or "آية" in n[0] or "wird" in n[0].lower()]
print("home nodes mentioning wird:", hit[:5])
sys.exit(0)
