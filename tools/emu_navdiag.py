#!/usr/bin/env python3
"""تشخيص تنقّل: بيطبع كل نص على الشاشة مع مكانه بعد كل خطوة، عشان نعرف شكل الشاشات بالأرقام.

مش بيفترض أسماء أزرار — بيطبع اللي موجود فعلًا، ونحن نصلّح التنقّل على اللي بنشوفه.
"""
import os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")
PKG = "com.aladdinadv.wird"

def sh(cmd, t=240):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def dump(tag):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    open(os.path.join(OUT, f"nd-{tag}.xml"), "w").write(xml)
    rows = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        cd = re.search(r'content-desc="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        cl = re.search(r'clickable="([^"]*)"', t)
        rid = re.search(r'resource-id="([^"]*)"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        lab = ((tx.group(1) if tx else "") + (" | " + cd.group(1) if cd and cd.group(1) else "")).strip()
        if not lab: continue
        rows.append((lab, x1, y1, x2, y2, cl.group(1) if cl else "?", (rid.group(1).split('/')[-1] if rid else "")))
    print(f"---- [{tag}] {len(rows)} عنصر بنص")
    for r in rows[:30]:
        print(f"     «{r[0][:44]}»  ({r[1]},{r[2]})-({r[3]},{r[4]}) click={r[5]} id={r[6]}")
    return rows

def tap_label(rows, exact):
    for r in rows:
        if r[0] == exact:
            sh(f"adb shell input tap {(r[1]+r[3])//2} {(r[2]+r[4])//2}")
            print(f"   >> دُست «{exact}»")
            time.sleep(3)
            return True
    print(f"   >> مفيش عنصر نصه بالظبط «{exact}»")
    return False

print("== فتح التطبيق")
sh(f"adb shell am start -W -n {PKG}/.MainActivity >/dev/null 2>&1")
for _ in range(15):
    if PKG in sh("adb shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity"): break
    time.sleep(2)
time.sleep(4)
r = dump("1-launch")
for step, lbl in enumerate(["بعدين", "تم"], start=2):
    if not tap_label(r, lbl):
        # لو «تم» تحت الحافة: نسكرول وندوّر
        for k in range(3):
            sh("adb shell input swipe 540 1700 540 700 400"); time.sleep(2)
            r = dump(f"{step}-scroll{k}")
            if tap_label(r, lbl): break
    r = dump(f"{step}-after-{lbl}")
print("== رجوع للرئيسية")
sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(3)
r = dump("3-after-back")
sh("adb shell input swipe 540 1700 540 700 400"); time.sleep(2)
r = dump("4-scrolled")
sh("adb shell input swipe 540 1700 540 700 400"); time.sleep(2)
r = dump("5-scrolled2")
sh("adb exec-out screencap -p > nd-final.png")
