#!/usr/bin/env python3
"""٥٢٥: يضيف ودجتات من جوه التطبيق (requestPinAppWidget) ويثبت إنها نزلت فعلًا.

قايمة ودجتات لانشر بيكسل على المحاكي بتعرض ٢ ودجت بس من الـ٥٢، فمسار التطبيق هو الطريق الوحيد
لإضافة الباقي — وهو كمان المسار اللي بيشتغل على لانشرات بترفض السحب من القايمة.

WIDGETS="اسم|اسم" — الأسماء زي ما هي في معرض الودجتات.
"""
import os, re, subprocess, sys, time

OUT = os.environ.get("OUTDIR", ".")
PKG = "com.aladdinadv.wird"
WIDGETS = [w.strip() for w in os.environ.get("PIN_WIDGETS", "آية اليوم").split("|") if w.strip()]
ADD = "إضافة للشاشة الرئيسية"


def sh(cmd, t=180):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout


def dump(tag):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    open(os.path.join(OUT, f"ui-pin-{tag}.xml"), "w").write(xml)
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


def tap(n, why=""):
    sh(f"adb shell input tap {n[1]} {n[2]}")
    print(f"   tap {why}: {n[0][:40]}")
    time.sleep(3)


def find(nodes, words):
    for n in nodes:
        low = n[0].lower()
        if any(w.lower() in low for w in words):
            return n
    return None


def shot(name):
    sh(f"adb exec-out screencap -p > {os.path.join(OUT, name)}")


def dismiss_popups():
    """أول فتح بيقف على شاشة «لضبط التنبيهات» (صلاحيات) أو جولة إرشاد أو بوب-أب إذن — بنعدّيهم كلهم.

    لو مفيش زرار تخطي ظاهر، الـBACK بيخرج من الشاشة؛ ولو التطبيق خرج كله بنرجّعه.
    """
    for i in range(10):
        nodes = dump(f"popup-{i}")
        if find(nodes, ["الإعدادات", "Settings"]):
            return
        p = find(nodes, ["اقفل كل الإرشادات", "Turn off all guidance", "تخطي", "Skip", "بعدين", "لاحقًا", "Later",
                         "مش دلوقتي", "Not now", "إغلاق", "Close", "تمام", "Done", "متابعة", "Continue"])
        if p:
            tap(p, "dismiss popup")
            continue
        sh("adb shell input keyevent KEYCODE_BACK")
        time.sleep(2)
        after = dump(f"popup-{i}-back")
        if find(after, ["الإعدادات", "Settings"]):
            return
        if not any("وِرد" in n[0] or "Wird" in n[0] for n in after):
            sh(f"adb shell monkey -p {PKG} -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1")
            time.sleep(6)


def open_gallery():
    # شاشة الصلاحيات أول فتح ملهاش تخطي، فبندخل بالراوت وبعدها الـBACK بيرجّعنا للشاشة الرئيسية
    sh(f"adb shell am start -n {PKG}/.MainActivity --es wird_route wird >/dev/null 2>&1")
    time.sleep(8)
    sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(3)
    dismiss_popups()
    nodes = dump("home")
    s = find(nodes, ["الإعدادات", "Settings"])
    if not s:
        print("::warning::مش لاقي زرار الإعدادات")
        shot("shot-8-pin-fail-settings.png"); return False
    tap(s, "settings")
    nodes = dump("settings")
    c = find(nodes, ["الودجت وإزاي تضيفها", "Widgets and how to add"])
    if not c:
        print("::warning::مش لاقي كارت الودجت في الإعدادات")
        shot("shot-8-pin-fail-card.png"); return False
    tap(c, "widgets card")
    dump("gallery")
    return True


def pin_one(name, idx):
    """يدوّر على كارت الودجت في المعرض، يضغط «إضافة للشاشة الرئيسية» بتاعه، ويوافق على التأكيد."""
    for page in range(12):
        nodes = dump(f"gallery-{idx}-{page}")
        # The picker label carries the app prefix («وِرد: آية اليوم (زر تم)») and the gallery card does not
        # («آية اليوم (تم)»), so match on the name without that prefix.
        target = find(nodes, [name, name.replace("وِرد: ", ""), name.split("(")[0].strip()])
        if target:
            adds = [n for n in nodes if n[0].strip() == ADD or ADD in n[0]]
            below = [a for a in adds if a[2] >= target[2]]
            if below:
                btn = min(below, key=lambda a: a[2])
                tap(btn, f"add {name}")
                time.sleep(3)
                conf = dump(f"confirm-{idx}")
                shot(f"shot-8-pin-confirm-{idx}.png")
                ok = find(conf, ["Add automatically", "إضافة تلقائية", "Add to Home screen", "إضافة إلى الشاشة الرئيسية", "إضافة"])
                if ok:
                    tap(ok, "approve")
                time.sleep(5)
                sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(3)
                shot(f"shot-8-pin-home-{idx}.png")
                home = dump(f"home-{idx}")
                hit = [n[0] for n in home if "وِرد" in n[0] or "آية" in n[0] or "wird" in n[0].lower()]
                print(f"HOME-AFTER-PIN-{idx}: {hit[:4] if hit else 'none'}")
                return bool(hit)
            print(f"   card for {name} found but no add button under it")
        sh("adb shell input swipe 540 1800 540 700 400"); time.sleep(2)
    print(f"::warning::كارت «{name}» مش موجود في المعرض")
    shot(f"shot-8-pin-fail-{idx}.png")
    return False


ok = 0
if not open_gallery():
    sys.exit(2)
for i, w in enumerate(WIDGETS, start=1):
    print(f"[pin {i}/{len(WIDGETS)}] {w}")
    if pin_one(w, i):
        ok += 1
    if not open_gallery():
        break
log = sh("adb logcat -d -s WIRD_WIDGET")
lines = [l for l in log.splitlines() if "pin " in l or "widget added" in l]
print("LOG:", "\n".join(lines[-12:]) or "none")
print("PIN-RESULT-ADDED:", any("pin result=added" in l for l in lines))
print(f"pinned {ok}/{len(WIDGETS)}")
sys.exit(0 if ok else 3)
