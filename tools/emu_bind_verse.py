#!/usr/bin/env python3
"""يحط ودجت «آية اليوم» على الهوم ويثبت إن زر «تم» بيغيّر الوش.

`cmd appwidget` مش موجود على صورة AOSP Launcher3 (اتأكدنا: `cmd appwidget help` بيرجع
"No shell command implementation")، فالمسار الوحيد هو شيت الودجز. الشيت بيوري ٣ من ٥ ودجتات،
والسكربت ده بيجرّب كل طرق التمرير المعروفة وبيطبع اللي بيشوفه بعد كل محاولة، عشان نعرف
السكربت مش عارف يوصله ولا اللانشر مش بيرسمه أصلًا.
"""
import os, re, subprocess, sys, time

OUT = os.environ.get("OUTDIR", ".")
# Default is the ayah widget; any widget can go through the same path by setting WIDGET_NEEDLE and
# WIDGET_CLASS (the label word the picker shows, and the receiver class).
NEEDLES = [os.environ.get("WIDGET_NEEDLE", "آية")]

def sh(cmd, t=240):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def save(name, text):
    open(os.path.join(OUT, name), "w").write(text)

def dump(tag):
    sh("adb shell uiautomator dump /sdcard/b.xml")
    xml = sh("adb shell cat /sdcard/b.xml")
    save(f"ui-{tag}.xml", xml)
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        cd = re.search(r'content-desc="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        sc = 'scrollable="true"' in t
        rid = re.search(r'resource-id="([^"]*)"', t)
        if not b:
            continue
        x1, y1, x2, y2 = map(int, b.groups())
        label = ((tx.group(1) if tx else "") + " " + (cd.group(1) if cd else "")).strip()
        out.append({"label": label, "cx": (x1 + x2) // 2, "cy": (y1 + y2) // 2,
                    "x1": x1, "y1": y1, "x2": x2, "y2": y2, "scrollable": sc,
                    "id": rid.group(1) if rid else ""})
    return out

def shot(name):
    sh(f"adb exec-out screencap -p > {os.path.join(OUT, name)}")

CLASSES = ["PrayerWidgetReceiver", "WirdDoneWidgetReceiver", "TasbeehWidgetReceiver",
           "PhClockWorldWidgetReceiver", "VerseDoneHalqaReceiver"]

def aw_report(tag):
    """dumpsys appwidget: are the five providers registered, and what is bound?

    This separates a registration problem from a drawing problem without going through the sheet.
    """
    txt = sh("adb shell dumpsys appwidget")
    save(f"aw-{tag}.txt", txt)
    lines = txt.splitlines()
    print(f"== dumpsys appwidget [{tag}]: {len(lines)} lines ==")
    for c in CLASSES:
        print(f"   provider {c}: {txt.count(c)} mention(s)")
    shown = 0
    for l in lines:
        if "com.aladdinadv.wird" in l and shown < 30:
            print("   |", l.strip()[:170])
            shown += 1
    return txt

def aw_bound(txt):
    return [l.strip() for l in txt.splitlines() if "com.aladdinadv.wird" in l and "appWidgetId" in l]

def find(nodes, words):
    for n in nodes:
        low = n["label"].lower()
        if any(w.lower() in low for w in words):
            return n
    return None

def labels(nodes):
    return [n["label"] for n in nodes if n["label"]]

def open_picker():
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
    for (x, y) in [(540, 1500), (540, 900)]:
        sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
        nodes = dump("longpress")
        w = find(nodes, ["widgets", "الودجات", "أدوات"])
        if w:
            sh(f"adb shell input tap {w['cx']} {w['cy']}"); time.sleep(4)
            return True
        sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)
    return False

def open_app():
    for i in range(10):
        nodes = dump(f"picker-{i}")
        t = find(nodes, ["وِرد", "wird"])
        if t:
            sh(f"adb shell input tap {t['cx']} {t['cy']}"); time.sleep(4)
            return True
        sh("adb shell input swipe 540 1800 540 600 400"); time.sleep(2)
    return False

def grid(nodes):
    return next((n for n in nodes if n["scrollable"]), None)

def try_scroll(tag, kind, g):
    x = (g["x1"] + g["x2"]) // 2 if g else 540
    top = (g["y1"] + 80) if g else 400
    bottom = (g["y2"] - 80) if g else 2200
    if kind == "slow":
        sh(f"adb shell input swipe {x} {bottom} {x} {top} 1500")
    elif kind == "fast":
        sh(f"adb shell input swipe {x} {bottom} {x} {top} 250")
    elif kind == "dpad":
        for _ in range(4):
            sh("adb shell input keyevent KEYCODE_DPAD_DOWN")
            time.sleep(0.3)
    elif kind == "edge":
        # along the sheet's right padding, where no preview sits to swallow the gesture as a drag
        sh(f"adb shell input swipe 1060 {bottom} 1060 {top} 800")
    elif kind == "page":
        for _ in range(3):
            sh("adb shell input keyevent KEYCODE_PAGE_DOWN")
            time.sleep(0.4)
    elif kind == "end":
        sh("adb shell input keyevent KEYCODE_MOVE_END")
    time.sleep(2)
    nodes = dump(tag)
    print(f"   [{kind}] labels={labels(nodes)[:8]}")
    return nodes

def main():
    if not open_picker():
        print("::error::شيت الودجز ما فتحش"); return 1
    if not open_app():
        print("::error::وِرد مش موجود في شيت الودجز"); return 1
    aw_report("providers")
    nodes = dump("list-start")
    g = grid(nodes)
    print(f"== grid: {g['id'] if g else 'none'} bounds={[g['x1'],g['y1'],g['x2'],g['y2']] if g else None}")
    print(f"== start labels: {labels(nodes)}")
    for n in nodes:
        if n["label"]:
            print(f"   item y={n['y1']}..{n['y2']} x={n['x1']}..{n['x2']} :: {n['label'][:60]}")

    target = None
    for kind in ("edge", "page", "end", "slow", "fast", "dpad", "edge", "edge"):
        nodes = try_scroll(f"list-{kind}", kind, g)
        target = find(nodes, NEEDLES)
        if target:
            print(f"== found: {target['label']} at {target['cx']},{target['cy']}")
            break

    if not target:
        print("::error::ودجت الآية مش ظاهر بعد كل محاولات التمرير — اللانشر مش بيرسمه في الشيت")
        shot("shot-bind-0-notfound.png")
        return 1

    # drag the preview onto the home screen
    for ty in (1100, 1700, 700):
        sh(f"adb shell input draganddrop {target['cx']} {target['cy']} 540 {ty} 2000")
        time.sleep(4)
        sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
        home = dump("bind-home")
        if any("آية" in l or "اية" in l for l in labels(home)):
            print(f"== landed at y={ty}")
            break
    with_widget = aw_report("with-widget")
    print(f"== bound wird widgets: {len(aw_bound(with_widget))}")
    shot("shot-bind-1-before.png")
    before = labels(dump("bind-before"))
    print(f"== home before: {before[:12]}")

    btn = next((n for n in dump("bind-before-n") if n["label"].strip() == "تم"), None)
    if not btn:
        print("::error::مفيش زر «تم» على الهوم — الودجت يمكن ما اتحطش")
        return 1
    sh(f"adb shell input tap {btn['cx']} {btn['cy']}"); time.sleep(4)
    shot("shot-bind-2-after.png")
    after = labels(dump("bind-after"))
    after_txt = aw_report("after-tap")
    print(f"== bound wird widgets after the tap: {len(aw_bound(after_txt))}")
    print(f"== home after: {after[:12]}")
    print(f"BIND: placed=True face_changed={before != after}")
    return 0 if before != after else 1

if __name__ == "__main__":
    sys.exit(main())
