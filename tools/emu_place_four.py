#!/usr/bin/env python3
"""يحط الأربع ودجتات على نفس الشاشة الرئيسية، واحد ورا التاني، ويفشل لو واحد ما نزلش.

الفرق عن emu_place_widgets.py: بعد كل ودجت الشاشة بتبقى مليانة، فالضغط المطوّل القديم (540,1500)
بقى بينزل على ودجت بدل ما يفتح قائمة اللانشر. هنا بنجرّب أكتر من نقطة فاضية، وبنعيد المحاولة،
وبعد كل محاولة بنتأكد إن الودجت الجديد بقى على الشاشة بالاسم.
"""
import os, re, subprocess, sys, time

OUT = os.environ.get("OUTDIR", ".")
DEFAULT = "مواقيت الصلاة|وِردي الحالي (زر تم)|تسبيح سريع|آية اليوم (زر تم)"
# An empty WIDGETS is not a request for zero widgets: the workflow passes the input through even when
# it is blank, and an empty list made this script print "placed=0/0" and exit 0 having placed nothing.
_raw = os.environ.get("WIDGETS", "").strip() or DEFAULT
LABELS = [w.strip() for w in _raw.split("|") if w.strip()]

def sh(cmd, t=240):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def dump(tag):
    sh("adb shell uiautomator dump /sdcard/f.xml")
    xml = sh("adb shell cat /sdcard/f.xml")
    open(os.path.join(OUT, f"ui-four-{tag}.xml"), "w").write(xml)
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        cd = re.search(r'content-desc="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        sc = 'scrollable="true"' in t
        if not b:
            continue
        x1, y1, x2, y2 = map(int, b.groups())
        label = ((tx.group(1) if tx else "") + " " + (cd.group(1) if cd else "")).strip()
        out.append({"label": label, "cx": (x1 + x2) // 2, "cy": (y1 + y2) // 2, "scrollable": sc})
    return out

def find(nodes, words):
    for n in nodes:
        low = n["label"].lower()
        if any(w.lower() in low for w in words):
            return n
    return None

def shot(name):
    sh(f"adb exec-out screencap -p > {os.path.join(OUT, name)}")

def home():
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(2)

def open_picker():
    home()
    # (540,1500) and (540,900) are the points that opened the launcher menu on this image before;
    # the rest are fallbacks for when a widget already covers them.
    for (x, y) in [(540, 1500), (540, 900), (900, 1400), (540, 700), (200, 1900), (900, 1900)]:
        sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
        nodes = dump("longpress")
        w = find(nodes, ["widgets", "الودجات", "أدوات"])
        if w:
            sh(f"adb shell input tap {w['cx']} {w['cy']}"); time.sleep(4)
            # The app's own row can be below the fold in the widget sheet, so scroll for it instead of
            # giving up on the first screenful (that is why the earlier runs said "menu did not open"
            # while the menu was in fact open with "Widgets" on it).
            for _ in range(8):
                nodes = dump("picker")
                t = find(nodes, ["وِرد", "wird"])
                if t:
                    sh(f"adb shell input tap {t['cx']} {t['cy']}"); time.sleep(4)
                    return True
                sh("adb shell input swipe 1060 2200 1060 600 800"); time.sleep(2)
            print("   الشيت فتح بس صف «وِرد» مش موجود فيه")
        sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)
    return False

def find_in_grid(needle):
    for attempt in range(6):
        nodes = dump(f"grid-{attempt}")
        n = find(nodes, [needle])
        if n:
            return n
        sh("adb shell input swipe 1060 2200 1060 600 800"); time.sleep(2)
    return None

def place(label):
    for attempt in (1, 2, 3):
        if not open_picker():
            print(f"   [{label}] محاولة {attempt}: قائمة الودجتات ما فتحتش")
            continue
        n = find_in_grid(label)
        if not n:
            print(f"   [{label}] محاولة {attempt}: الودجت مش موجود في اللستة")
            sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(1)
            continue
        # 1100 and 1700 sit on the launcher's default icons on a fresh emulator and a drop there can
        # be refused; 800 and 2100 are clear on that image.
        for ty in (800, 2100, 1100, 1700, 700, 1400):
            sh(f"adb shell input draganddrop {n['cx']} {n['cy']} 540 {ty} 2000"); time.sleep(4)
            home(); time.sleep(2)
            if find(dump("home"), [label]):
                print(f"   [{label}] نزل على y={ty}")
                return True
            print(f"   [{label}] محاولة {attempt}: ما نزلش عند y={ty}")
        sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(1)
    return False

def main():
    if not LABELS:
        print("::error::مفيش ودجتات محددة — الفحص هيكون أعمى")
        return 1
    done = []
    for label in LABELS:
        print(f"== {label}")
        if place(label):
            done.append(label)
        shot(f"shot-four-{len(done)}.png")
    home(); time.sleep(2)
    shot("shot-four-final.png")
    nodes = dump("final")
    missing = [l for l in LABELS if not find(nodes, [l])]
    print(f"FOUR: placed={len(done)}/{len(LABELS)} missing={missing}")
    if missing:
        print("::error::مش كل الودجتات نزلت على الشاشة الرئيسية: " + ", ".join(missing))
        return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
