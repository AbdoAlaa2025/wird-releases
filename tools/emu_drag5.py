#!/usr/bin/env python3
"""يركّب كل ودجت من الخمسة على الشاشة الرئيسية بسحب حقيقي، بلقطة ونصوص لكل واحد.

الضغط على خلية في المنتقي مبيضيفش (اختبرناه: عدد المربوط فضل صفر)، فالسحب هو الطريق.
بنعمل لكل ودجت: نفضّي بيانات اللانشر (عشان الشاشة تبقى فاضية والمكان يكفي)، نفتح
المنتقي، نسحب الخلية للشاشة، نلقط، ونسجّل نصوص الودجت وعدد المربوط.
وبعدين نضغط زرار «تم» لو ظهر ونسجّل اللي اتغيّر.
"""
import os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=300):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def nodes(tag=None):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    if tag:
        open(os.path.join(OUT, f"dg-{tag}.xml"), "w").write(xml)
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        rid = re.search(r'resource-id="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        out.append({"label": (tx.group(1) if tx else "").strip(),
                    "rid": (rid.group(1) if rid else ""),
                    "cx": (x1+x2)//2, "cy": (y1+y2)//2, "h": y2-y1})
    return out

def find(ns, words):
    for n in ns:
        if any(w.lower() in n["label"].lower() for w in words): return n
    return None

def bound_count():
    out = sh("adb shell dumpsys appwidget 2>/dev/null | grep -o 'widgets.size=[0-9]*'")
    return sum(int(m) for m in re.findall(r'widgets\.size=(\d+)', out))

def open_picker():
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(4)
    for (x, y) in [(540, 1300), (540, 800), (800, 1200), (540, 600), (200, 1600), (800, 1600)]:
        sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
        ns = nodes()
        w = find(ns, ["widgets", "الودجات", "الودجت", "أدوات"])
        if w:
            sh(f"adb shell input tap {w['cx']} {w['cy']}"); time.sleep(4)
            for _ in range(8):
                ns = nodes()
                t = find(ns, ["وِرد", "wird"])
                if t:
                    sh(f"adb shell input tap {t['cx']} {t['cy']}"); time.sleep(4)
                    return True
                sh("adb shell input swipe 540 1800 540 500 800"); time.sleep(2)
        sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)
    return False

def drag(x1, y1, x2, y2):
    """سحب طويل: ضغط، استنى، تحريك على خطوات، وبعدين رفع."""
    sh(f"adb shell input motionevent DOWN {x1} {y1}"); time.sleep(1.2)
    for k in range(1, 7):
        x = x1 + (x2 - x1) * k // 6
        y = y1 + (y2 - y1) * k // 6
        sh(f"adb shell input motionevent MOVE {x} {y}"); time.sleep(0.15)
    time.sleep(0.6)
    sh(f"adb shell input motionevent UP {x2} {y2}")

sh("adb shell wm density 200"); time.sleep(2)
summary = []
for i in range(5):
    sh("adb shell am force-stop com.google.android.apps.nexuslauncher")
    sh("adb shell pm clear com.google.android.apps.nexuslauncher"); time.sleep(4)
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(5)
    if not open_picker():
        print(f"[{i}] FAIL: المنتقي مفتحش"); summary.append((i, None, False)); continue
    ns = nodes(f"picker-{i}")
    cells = [n for n in ns if n["rid"].endswith(":id/widget_preview_container")]
    names = [n["label"] for n in ns if n["rid"].endswith(":id/widget_name")]
    if i >= len(cells):
        print(f"[{i}] FAIL: مفيش خلية رقم {i} (الخلايا={len(cells)})"); summary.append((i, None, False)); continue
    c = cells[i]
    name = names[i] if i < len(names) else "?"
    before = bound_count()
    drag(c["cx"], c["cy"], 540, 900)
    time.sleep(5)
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
    ns2 = nodes(f"home-{i}")
    sh(f"adb exec-out screencap -p > dg-home-{i}.png")
    after = bound_count()
    texts = [n["label"] for n in ns2 if n["label"] and not n["label"].startswith(("Gmail", "Photos", "YouTube", "Phone", "Messages", "Chrome", "Fri,", "Sat,", "Sun,", "Mon,", "Tue,", "Wed,", "Thu,"))]
    print(f"[{i}] «{name}» مربوط قبل={before} بعد={after} · نصوص الودجت: {' | '.join(texts[:10])}")
    ok = after > before
    done_ok = None
    done = find(ns2, ["تم", "Done"])
    if done:
        sh(f"adb shell input tap {done['cx']} {done['cy']}"); time.sleep(4)
        ns3 = nodes(f"home-{i}-done")
        sh(f"adb exec-out screencap -p > dg-home-{i}-done.png")
        t3 = [n["label"] for n in ns3 if n["label"]]
        print(f"[{i}] بعد «تم»: {' | '.join(t3[:10])}")
        done_ok = t3 != [n["label"] for n in ns2 if n["label"]]
        print(f"[{i}] «تم» غيّر الشاشة: {done_ok}")
    summary.append((i, name, ok, done_ok))

print("== الملخص ==")
for s in summary:
    print("   ", s)
print(f"DRAG-SUMMARY: ركّبت={sum(1 for s in summary if len(s) > 2 and s[2])} من 5")
sh("adb shell wm density reset")
