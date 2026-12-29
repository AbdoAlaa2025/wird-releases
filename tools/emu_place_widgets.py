#!/usr/bin/env python3
"""يحط كل ودجت بالاسم على الشاشة الرئيسية ويلقط له لقطة.

الاستخدام: WIDGETS="وِرد: الصلاة القادمة|وِرد: تاريخ هجري كبير" python3 tools/emu_place_widgets.py
كل ودجت بيبدأ من شاشة رئيسية فاضية (بنمسح مساحة اللانشر) عشان كل واحد يتحط لوحده وميتزاحمش.
"""
import os, re, subprocess, sys, time

OUT = os.environ.get("OUTDIR", ".")
WIDGETS = [w.strip() for w in os.environ.get("WIDGETS", "").split("|") if w.strip()]

def sh(cmd, t=240):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def dump(tag):
    sh("adb shell uiautomator dump /sdcard/w.xml")
    xml = sh("adb shell cat /sdcard/w.xml")
    open(os.path.join(OUT, f"ui-{tag}.xml"), "w").write(xml)
    nodes = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        cd = re.search(r'content-desc="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b:
            continue
        x1, y1, x2, y2 = map(int, b.groups())
        label = ((tx.group(1) if tx else "") + " " + (cd.group(1) if cd else "")).strip()
        nodes.append((label, (x1 + x2) // 2, (y1 + y2) // 2))
    return nodes

def find(nodes, words):
    for n in nodes:
        low = n[0].lower()
        if any(w.lower() in low for w in words):
            return n
    return None

def tap(n, why=""):
    sh(f"adb shell input tap {n[1]} {n[2]}")
    print(f"   tap {why} {n[0][:40]}")

def drag_to_home(n):
    """يسحب معاينة الودجت للشاشة الرئيسية، ويجرّب أكتر من نقطة نزول.

    `input draganddrop` هو الأمر الوحيد اللي بيعمل ضغط مطوّل وجرّة في نفس الجلسة. لو نقطة النزول
    مشغولة بودجت تاني السحب بيفشل من غير رسالة، فبنجرّب تلات نقاط مختلفة قبل ما نحكم بالفشل.
    """
    x, y = n[1], n[2]
    for ty in (1100, 1700, 700):
        sh(f"adb shell input draganddrop {x} {y} 540 {ty} 2000")
        time.sleep(4)
        # The picker sheet can still be covering the home screen after the drop, so ask for the home screen first —
        # otherwise a widget that did land looks missing.
        sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
        nodes = dump("after-drag")
        save = find(nodes, ["حفظ", "Save"])
        if save:
            print("   config screen opened, tapping Save")
            tap(save, "save")
            time.sleep(4)
            nodes = dump("after-save")
        if any("وِرد" in a[0] or "wird" in a[0].lower() for a in nodes):
            print(f"   landed at y={ty}")
            return True
        print(f"   no widget after dropping at y={ty}, trying another spot")
    return False


def widget_node(nodes, words):
    """أكبر عقدة على الشاشة الرئيسية بتخص الودجت (بالبحث في نصها أو وصفها)."""
    best = None
    for n in nodes:
        low = n[0].lower()
        if any(w.lower() in low for w in words):
            if best is None or n[1] > best[1] or n[2] > best[2]:
                best = n
    return best


def long_press(x, y, hold=1.4):
    sh(f"adb shell input swipe {x} {y} {x} {y} {int(hold * 1000)}")
    time.sleep(2)


def drag_from(x, y, tx, ty):
    # مقبض التحجيم بيتحرك بسحب عادي؛ draganddrop بيبدأ بضغطة مطوّلة فمش بيشتغل عليه.
    sh(f"adb shell input swipe {x} {y} {tx} {ty} 600")
    time.sleep(2)


def xml_nodes(tag):
    """(label, x1, y1, x2, y2) لكل عقدة في دامب محفوظ — الإحداثيات الكاملة مش المركز بس."""
    import re as _re
    path = os.path.join(OUT, f"ui-{tag}.xml")
    if not os.path.exists(path):
        return []
    x = open(path).read()
    out = []
    for m in _re.finditer(r"<node[^>]*>", x):
        t = m.group(0)
        b = _re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b:
            continue
        x1, y1, x2, y2 = map(int, b.groups())
        tx = _re.search(r'text="([^"]*)"', t)
        cd = _re.search(r'content-desc="([^"]*)"', t)
        cls = _re.search(r'class="([^"]*)"', t)
        label = ((tx.group(1) if tx else "") + " " + (cd.group(1) if cd else "")).strip()
        out.append((label, x1, y1, x2, y2, cls.group(1) if cls else ""))
    return out


def widget_bounds(tag, words):
    """أكبر عقدة بتخص الودجت، بإحداثياتها الكاملة."""
    best = None
    for (label, x1, y1, x2, y2, cls) in xml_nodes(tag):
        low = label.lower()
        if any(w.lower() in low for w in words):
            area = (x2 - x1) * (y2 - y1)
            if best is None or area > best[0]:
                best = (area, x1, y1, x2, y2)
    return best[1:] if best else None


def frame_handles(tag):
    """مقابض التحجيم: مربعات صغيرة (~50×50) على حرف الودجت، لانشر بيكسل مش بيسميها."""
    out = []
    for (label, x1, y1, x2, y2, cls) in xml_nodes(tag):
        if cls.endswith("ImageView") and (x2 - x1) <= 90 and (y2 - y1) <= 90 and (x2 - x1) >= 20:
            out.append((x1, y1, x2, y2))
    return out


def resize_step(words, tag):
    """يصغّر الودجت من المقبض اليمين ثم يكبّره تاني، ويثبت إن الحجم اتغيّر بالقياس.

    الترتيب مقصود: الودجت الافتراضي واخد عرض الشاشة تقريبًا، فمفيش مكان يكبّر ناحية اليمين —
    التصغير الأول بيدي مساحة، وبعدين التكبير بيرجّعه.
    """
    nodes = dump(f"home-{tag}")
    w = widget_node(nodes, words)
    if not w:
        print(f"::warning::مش لاقي الودجت على الشاشة الرئيسية عشان أحجّمه ({tag})")
        return (False, False)
    before = widget_bounds(f"home-{tag}", words)

    def grab_handle(suffix):
        long_press(w[1], w[2])
        dump(f"frame{suffix}-{tag}")
        hs = frame_handles(f"frame{suffix}-{tag}")
        if not hs:
            return None
        right = max(hs, key=lambda h: h[2])
        return ((right[0] + right[2]) // 2, (right[1] + right[3]) // 2)

    h = grab_handle("")
    if h is None:
        print(f"::warning::مفيش مقابض تحجيم ظاهرة ({tag})")
        return (False, False)
    drag_from(h[0], h[1], max(h[0] - 170, 60), h[1])      # أصغر
    sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)
    shot(f"shot-7-{tag}-small.png")
    dump(f"small-{tag}")
    small = widget_bounds(f"small-{tag}", words)
    shrank = bool(before and small and (small[2] - small[0]) < (before[2] - before[0]) - 20)
    print(f"   before={before} small={small} shrank={shrank}")

    h = grab_handle("2")
    if h is None:
        return (False, shrank)
    drag_from(h[0], h[1], min(h[0] + 170, 1060), h[1])    # أكبر
    sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)
    shot(f"shot-7-{tag}-big.png")
    dump(f"big-{tag}")
    big = widget_bounds(f"big-{tag}", words)
    grew = bool(small and big and (big[2] - big[0]) > (small[2] - small[0]) + 20)
    print(f"   big={big} grew={grew}")
    return (grew, shrank)


def shot(name):
    sh(f"adb exec-out screencap -p > {os.path.join(OUT, name)}")

def home_pkg():
    out = sh("adb shell cmd package resolve-activity --brief -c android.intent.category.HOME")
    for line in out.splitlines():
        line = line.strip()
        if "/" in line:
            return line.split("/")[0]
    return ""

def sheet_scroll():
    """يمرّر لستة الودجز في البيكر — من حافة الشيت، مش من نصها.

    السحب من نص الشيت اللانشر بياخده سحب ودجت للكارت اللي تحت الإيد، فالليستة مابتتحركش.
    الحافة (x=1060) جوّه الهوامش ومفيش كارت تحتها، والسحب منها بيمرّر فعلًا.
    """
    # 29 Dec: a swipe from the middle of the sheet is taken as a widget drag by the card under the
    # finger, so the list never moves. Swiping along the sheet's edge (x=1060, in the margins, no
    # card underneath) does scroll it - that is how the two missing widgets finally showed up.
    for _ in range(2):
        sh("adb shell input swipe 1060 2200 1060 600 800")
        time.sleep(2)


def search_bar_bottom(tag):
    """آخر y لشريط البحث في البيكر — أي كارت فوقه مش ممكن ينسحب."""
    for (label, x1, y1, x2, y2, cls) in xml_nodes(tag):
        if "EditText" in cls or label.strip() in ("بحث", "Search", "ابحث في الودجات"):
            return y2
    return 0


def open_picker():
    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
    for (x, y) in [(540, 1500), (540, 900), (900, 1400)]:
        sh(f"adb shell input swipe {x} {y} {x} {y} 1400"); time.sleep(3)
        nodes = dump("longpress")
        w = find(nodes, ["widgets", "الودجات", "أدوات"])
        if w:
            tap(w, "widgets-menu"); time.sleep(4)
            return True
        sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(2)
    return False

def open_app_widgets():
    for i in range(16):
        nodes = dump(f"picker-{i}")
        t = find(nodes, ["وِرد", "wird"])
        if t:
            tap(t, "app"); time.sleep(4)
            return True
        sheet_scroll()
    return False

def place_one(name, idx):
    if not open_picker():
        print(f"::warning::قائمة الودجتات ما فتحتش لـ {name}")
        return False
    if not open_app_widgets():
        print(f"::warning::وِرد مش في القايمة لـ {name}")
        return False
    target = None
    for i in range(30):
        nodes = dump(f"list-{idx}-{i}")
        # نطبع كل أسماء الودجتات اللي على الصفحة: لو «آية اليوم» ظهرت في أي صفحة يبقى المشكلة سحب،
        # ولو ماظهرتش خالص يبقى اللانشر مش بيضمها أصلًا — والفرق ده هو اللي بيحدد الخطوة الجاية.
        labels = [n[0] for n in nodes if "وِرد" in n[0] and len(n[0]) < 60]
        print(f"   page {i}: {sum(1 for n in nodes if 'widget' in n[0].lower())} widget nodes | labels={labels[:6]}")
        # The widget_name label (it carries the size in parentheses, «وِرد: آية اليوم (زر تم)») sits below the
        # preview; grabbing there is what actually starts the drag. The preview itself is under the picker's
        # search bar, and a gesture that starts there never reaches the widget.
        for n in nodes:
            if name in n[0] and "(" in n[0]:
                target = n
                break
        if target is None:
            for n in nodes:
                if name in n[0]:
                    target = n
                    break
        if target:
            break
        sheet_scroll()
    if not target:
        print(f"::warning::الودجت «{name}» مش موجود في القايمة")
        shot(f"shot-6-{idx}-notfound.png")
        return False
    print(f"   found: {target[0][:60]}")
    bb = search_bar_bottom(f"list-{idx}-{i}")
    if bb and target[2] < bb + 90:
        print(f"   card sits under the search bar (y={target[2]} bar={bb}) - pulling the list down")
        sh("adb shell input swipe 540 800 540 1250 400"); time.sleep(2)
        moved = dump(f"list-{idx}-moved")
        again = None
        for n in moved:
            if name in n[0] and n[2] > bb + 90:
                again = n
                break
        if again:
            target = again
            print(f"   card moved clear of the bar: y={target[2]}")
        else:
            shot(f"shot-6-{idx}-under-bar.png")
    drag_to_home(target)
    time.sleep(3)
    slug = re.sub(r"[^0-9A-Za-z]+", "-", name)[:24].strip("-") or str(idx)
    shot(f"shot-6-{idx}-{slug}.png")
    nodes = dump(f"after-{idx}")
    hit = [n[0] for n in nodes if "وِرد" in n[0] or "wird" in n[0].lower()]
    print(f"   home nodes mentioning wird: {hit[:3]}")
    if not hit:
        print(f"::warning::الودجت «{name}» اتحط في القايمة بس مش باين على الشاشة الرئيسية")
    elif os.environ.get("RESIZE") == "1":
        slug2 = re.sub(r"[^0-9A-Za-z]+", "-", name)[:24].strip("-") or str(idx)
        ok_big, ok_small = resize_step([name], f"{idx}-{slug2}")
        print(f"   resize bigger={ok_big} smaller={ok_small}")
    return bool(hit)

if not WIDGETS:
    print("::error::WIDGETS فاضي")
    sys.exit(2)

launcher = home_pkg()
print("launcher:", launcher or "unknown")
ok = 0
for idx, name in enumerate(WIDGETS, start=1):
    print(f"[{idx}/{len(WIDGETS)}] {name}")
    if launcher and os.environ.get("KEEP_HOME") != "1":
        sh(f"adb shell pm clear {launcher}"); time.sleep(6)
    if place_one(name, idx):
        ok += 1
print(f"placed {ok}/{len(WIDGETS)}")
sys.exit(0 if ok else 3)
