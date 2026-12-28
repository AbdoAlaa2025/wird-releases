#!/usr/bin/env python3
"""٥٢٥: يفتح التطبيق ويضيف ودجت من جوه التطبيق (requestPinAppWidget) ويلقط شاشة تأكيد اللانشر.

الهدف: نتأكد إن اللانشر بيعرض تأكيد فعلًا (مش بيفشل بهدوء)، وإن اللوج فيه سطر pin request.
"""
import os, re, subprocess, sys, time

OUT = os.environ.get("OUTDIR", ".")
PKG = "com.aladdinadv.wird"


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
    print(f"[pin-{tag}] {[n[0] for n in nodes if n[0]][:12]}")
    return nodes


def tap_text(nodes, words, why):
    for n in nodes:
        low = n[0].lower()
        if any(w.lower() in low for w in words):
            sh(f"adb shell input tap {n[1]} {n[2]}")
            print(f"   tap {why}: {n[0][:40]}")
            time.sleep(3)
            return True
    return False


def shot(name):
    sh(f"adb exec-out screencap -p > {os.path.join(OUT, name)}")


sh(f"adb shell monkey -p {PKG} -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1")
time.sleep(6)
nodes = dump("home")
ok = tap_text(nodes, ["الإعدادات", "Settings"], "settings")
if not ok:
    print("::warning::مش لاقي زرار الإعدادات")
    shot("shot-8-pin-fail-settings.png"); sys.exit(2)
nodes = dump("settings")
ok = tap_text(nodes, ["الودجت وإزاي تضيفها", "Widgets and how to add"], "widgets card")
if not ok:
    print("::warning::مش لاقي كارت الودجت في الإعدادات")
    shot("shot-8-pin-fail-card.png"); sys.exit(2)
nodes = dump("gallery")
ok = tap_text(nodes, ["إضافة للشاشة الرئيسية", "Add to home screen"], "pin")
if not ok:
    print("::warning::مش لاقي زرار الإضافة")
    shot("shot-8-pin-fail-button.png"); sys.exit(2)
time.sleep(3)
nodes = dump("confirm")
shot("shot-8-pin-confirm.png")
confirm = [n[0] for n in nodes if any(w in n[0] for w in ("Add to Home", "إضافة إلى", "إضافة للشاشة", "Add automatically", "إضافة تلقائية", "Cancel", "إلغاء"))]
print("CONFIRM-DIALOG:", confirm[:6] if confirm else "none")
log = sh("adb logcat -d -s WIRD_WIDGET")
print("LOG-PIN:", "\n".join([l for l in log.splitlines() if "pin " in l][-6:]) or "none")
sys.exit(0 if confirm else 3)
