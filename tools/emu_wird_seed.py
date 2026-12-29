#!/usr/bin/env python3
"""٥٢٦: يبني وِرد في التطبيق على المحاكي قبل لقطة ودجت «وِردي الحالي».

الودجت بيقول «لا توجد بنود في وِردك بعد» لما الخطة فاضية، وده بيخفي زرار «تم» اللي اللقطة محتاجاه.
فبندخل شاشة «وِردي» وندوس أول خطة جاهزة (ختمة ٣٠ يوم) — الخطة الجاهزة بتضيف بند تلقائي من المصحف،
والودجت بيقرأ من نفس الخطة. مفيش كتابة في بيانات التطبيق من بره.
"""
import os, re, subprocess, sys, time

OUT = os.environ.get("OUTDIR", ".")
PKG = "com.aladdinadv.wird"


def sh(cmd, t=180):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout


def dump(tag):
    sh("adb shell uiautomator dump /sdcard/s.xml")
    xml = sh("adb shell cat /sdcard/s.xml")
    open(os.path.join(OUT, f"ui-seed-{tag}.xml"), "w").write(xml)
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
    print(f"   tap {why}: {n[0][:40]}")
    time.sleep(3)


def shot(name):
    sh(f"adb exec-out screencap -p > {os.path.join(OUT, name)}")


sh(f"adb shell monkey -p {PKG} -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1")
time.sleep(7)

# جولة الإرشاد وبوب-أب أول فتح بيقفوا قدام أي تنقّل
for i in range(8):
    nodes = dump(f"popup-{i}")
    # «الأذان محتاج إذن الإشعارات» بيقف أول فتح بزرّين «بعدين» و«اسمح» — بنقفل بـ«بعدين» ومندوسش «اسمح»
    # عشان مانفتحش نافذة صلاحيات النظام في نص السكربت.
    p = find(nodes, ["اقفل كل الإرشادات", "Turn off all guidance", "تخطي", "Skip", "بعدين", "لاحقًا", "Later",
                     "Not now", "مش دلوقتي", "إغلاق", "Close", "تمام", "Done"])
    if not p:
        break
    tap(p, "dismiss")

# تبويب «وِردي» في الشريط السفلي
nodes = dump("tabs")
tab = find(nodes, ["وِردي", "My Wird"])
if not tab:
    print("::warning::مش لاقي تبويب وِردي")
    shot("shot-seed-fail-tab.png")
    sys.exit(2)
tap(tab, "wird tab")

nodes = dump("plan")
plan = find(nodes, ["ختمة في ٣٠", "30-day khatma", "ختمة في 15", "15-day khatma"])
if not plan:
    # الخطة ممكن تكون تحت — نمرّر الشاشة مرة
    sh("adb shell input swipe 540 1800 540 900 400"); time.sleep(2)
    nodes = dump("plan2")
    plan = find(nodes, ["ختمة في ٣٠", "30-day khatma", "ختمة في 15", "15-day khatma"])
if not plan:
    print("::warning::مش لاقي زرار خطة جاهزة")
    shot("shot-seed-fail-plan.png")
    sys.exit(3)
tap(plan, "ready plan")
time.sleep(3)
shot("shot-seed-plan.png")

nodes = dump("after")
has_items = find(nodes, ["المنجز اليوم", "Done today"])
print("SEED-ITEMS:", bool(has_items))
print("SEED-DONE" if has_items else "SEED-EMPTY")
sys.exit(0 if has_items else 4)
