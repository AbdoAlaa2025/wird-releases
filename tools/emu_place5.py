#!/usr/bin/env python3
"""يركّب ودجتات وِرد على الشاشة الرئيسية واحد واحد، بلقطة لكل واحد، ويتأكد إن المحتوى حقيقي.

الطريقة: نفتح المنتقي بكثافة مصغّرة (فكل الودجتات تبان في شاشة واحدة)، نضغط خلية
الودجت (المنتقي في أندرويد ١٤+ بيضيفها للشاشة بالضغط)، نرجع للشاشة الرئيسية، نلقط،
ونسجّل نصوص الودجت اللي ظهرت + عدد الودجتات المربوطة عند النظام.
"""
import hashlib, os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=300):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def nodes(tag=None):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    if tag:
        open(os.path.join(OUT, f"pl-{tag}.xml"), "w").write(xml)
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
                    "cx": (x1+x2)//2, "cy": (y1+y2)//2,
                    "w": x2-x1, "h": y2-y1})
    return out, xml

def find(ns, words):
    for n in ns:
        if any(w.lower() in n["label"].lower() for w in words): return n
    return None

def bound_count():
    out = sh("adb shell dumpsys appwidget 2>/dev/null | grep -o 'widgets.size=[0-9]*'")
    tot = sum(int(m) for m in re.findall(r'widgets\.size=(\d+)', out))
    return tot

def open_picker():
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(4)
    for (x, y) in [(540, 1500), (540, 900), (900, 1400), (540, 700), (200, 1900), (900, 1900)]:
        sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
        ns, _ = nodes()
        w = find(ns, ["widgets", "الودجات", "الودجت", "أدوات"])
        if w:
            sh(f"adb shell input tap {w['cx']} {w['cy']}"); time.sleep(4)
            for _ in range(8):
                ns, _ = nodes()
                t = find(ns, ["وِرد", "wird"])
                if t:
                    sh(f"adb shell input tap {t['cx']} {t['cy']}"); time.sleep(4)
                    return True
                sh("adb shell input swipe 540 2200 540 600 800"); time.sleep(2)
        sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)
    return False

def cells(ns):
    out = []
    for n in ns:
        if n["rid"].endswith(":id/widget_preview_container"):
            out.append(n)
    return out

sh("adb shell wm density 200"); time.sleep(3)
sh("adb shell am force-stop com.google.android.apps.nexuslauncher"); time.sleep(3)

if not open_picker():
    print("PLACE: FAIL (المنتقي مفتحش)")
    raise SystemExit(1)

ns, _ = nodes("picker")
cs = cells(ns)
names = [n["label"] for n in ns if n["rid"].endswith(":id/widget_name")]
print(f"عدد الخلايا في المنتقي: {len(cs)} · أسماء: {' | '.join(names)}")
# هندسة القايمة: آخر خلية وآخر الجدول — لو الجدول بيمتد تحت آخر خلية فيه عناصر مستخبية
tbl = [n for n in ns if n["rid"].endswith(":id/widgets_table")]
for n in tbl:
    print(f"هندسة: جدول الودجتات ارتفاعه={n['h']} ومركزه y={n['cy']}")
for i, c in enumerate(cs):
    print(f"هندسة: خلية {i} أعلى={c['cy']-c['h']//2} أسفل={c['cy']+c['h']//2}")
print(f"ودجتات مربوطة قبل: {bound_count()}")

placed = []
for i, c in enumerate(cs):
    before = bound_count()
    sh(f"adb shell input tap {c['cx']} {c['cy']}"); time.sleep(6)
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(4)
    ns2, _ = nodes(f"home-{i}")
    sh(f"adb exec-out screencap -p > home-{i}.png")
    after = bound_count()
    texts = [n["label"] for n in ns2 if n["label"]][:12]
    print(f"[خلية {i}] مربوط قبل={before} بعد={after} · نصوص الشاشة: {' | '.join(texts)}")
    placed.append({"i": i, "before": before, "after": after, "texts": texts})
    # زرار «تم» لو موجود
    done = find(ns2, ["تم", "done"])
    if done:
        sh(f"adb shell input tap {done['cx']} {done['cy']}"); time.sleep(4)
        ns3, _ = nodes(f"home-{i}-after-done")
        sh(f"adb exec-out screencap -p > home-{i}-after-done.png")
        print(f"[خلية {i}] بعد ضغط «تم»: {' | '.join([n['label'] for n in ns3 if n['label']][:12])}")
    if i < len(cs) - 1:
        if not open_picker():
            print("PLACE: توقف — المنتقي مفتحش تاني")
            break

print(f"ودجتات مربوطة بعد كل حاجة: {bound_count()}")
print(f"PLACE-SUMMARY: خلايا={len(cs)} ركّبت={sum(1 for p in placed if p['after'] > p['before'])}")
