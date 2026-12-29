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


# أول فتح بيقف على شاشة «لضبط التنبيهات» اللي ملهاش شريط تنقل ولا زرار تخطي. التطبيق بياخد راوت من
# الـintent (ShortcutGrid.EXTRA = wird_route و«wird» مسموح)، فبندخل على شاشة وِردي مباشرةً.
sh(f"adb shell am start -n {PKG}/.MainActivity --es wird_route wird >/dev/null 2>&1")
time.sleep(8)

# أول فتح بيقف على شاشة «لضبط التنبيهات» (قايمة صلاحيات) أو جولة إرشاد أو بوب-أب إذن الإشعارات.
# بنلفّ لحد ما نوصل لشاشة فيها الشريط السفلي: دوس «تخطي/بعدين/التالي» لو موجود، وإلا ارجع بـBACK،
# ولو التطبيق خرج من الـBACK نرجّعه بالـmonkey.
TABS = ["وِردي", "My Wird"]
SKIPS = ["اقفل كل الإرشادات", "Turn off all guidance", "تخطي", "Skip", "بعدين", "لاحقًا", "Later",
         "Not now", "مش دلوقتي", "إغلاق", "Close", "تمام", "Done", "متابعة", "Continue", "فهمت", "Got it"]
reached = False
for i in range(10):
    nodes = dump(f"popup-{i}")
    if find(nodes, TABS):
        reached = True
        break
    p = find(nodes, SKIPS)
    if p:
        tap(p, "dismiss")
        continue
    sh("adb shell input keyevent KEYCODE_BACK")
    time.sleep(2)
    after = dump(f"popup-{i}-back")
    if find(after, TABS):
        reached = True
        break
    if not any("وِرد" in n[0] or "Wird" in n[0] for n in after):
        # التطبيق خرج — نرجّعه
        sh(f"adb shell monkey -p {PKG} -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1")
        time.sleep(6)
print("REACHED-HOME:", reached)

# تبويب «وِردي» في الشريط السفلي
nodes = dump("tabs")
tab = find(nodes, ["وِردي", "My Wird"])
if tab:
    tap(tab, "wird tab")
else:
    print("   (مفيش تبويب ظاهر — إحنا بالفعل جوه شاشة وِردي بالراوت)")

# بوب-أب «تسمع القرآن بدون نت؟» بيطلع بعد ثانية من الدخول. الدوس على «لاحقًا» لوحده مش كفاية —
# جرّبناه أربع مرات في تشغيلين والبوب فضل. فبعد الدوس بنضغط BACK، واللي بيقفل الـDialog في Compose
# عن طريق onDismissRequest.
for k in range(5):
    nodes = dump(f"plan-dlg-{k}")
    d = find(nodes, ["لاحقًا", "Later", "بعدين", "Not now", "تخطي", "Skip"])
    if not d:
        break
    tap(d, "tap later")
    time.sleep(1)
    still = find(dump(f"plan-dlg-{k}b"), ["تسمع القرآن بدون نت", "Listen to the Quran offline"])
    if still:
        print("   dialog still up after the tap - pressing back")
        sh("adb shell input keyevent KEYCODE_BACK")
        time.sleep(2)

PLANS = ["ختمة في ٣٠", "30-day khatma", "ختمة في 15", "15-day khatma", "جزء عمّ في ١٠"]
plan = None
for k in range(6):
    nodes = dump(f"plan{k}")
    plan = find(nodes, PLANS)
    if plan:
        break
    # الخطة ممكن تكون تحت — نمرّر الشاشة
    sh("adb shell input swipe 540 1800 540 900 400"); time.sleep(2)
    nodes = dump(f"plan{k}b")
    d = find(nodes, ["لاحقًا", "Later", "بعدين", "Not now"])
    if d:
        tap(d, "close dialog")
        plan = find(dump(f"plan{k}c"), PLANS)
        if plan:
            break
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
