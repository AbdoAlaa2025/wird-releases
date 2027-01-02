#!/usr/bin/env python3
"""536: كارت الدعوة على المحاكي — الشيبس، والرابط المتعبّى، والـintent اللي بيطلع من «شارك»."""
import os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")
FIRST = "جرّب وِرد، هتلاقي الأذان في وقته والمصحف في جيبك."

def sh(cmd, t=180):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def nodes(tag=None):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    if tag:
        open(os.path.join(OUT, f"sh-{tag}.xml"), "w").write(xml)
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        out.append({"label": (tx.group(1) if tx else "").strip(), "cx": (x1 + x2) // 2, "cy": (y1 + y2) // 2})
    return out

def find(ns, words):
    # المطابقة الحرفية الأول: «تم» كلمة قصيرة كانت بتطابق جوه «يتم» في جملة طويلة.
    for w in words:
        for n in ns:
            if n["label"].strip() == w: return n
    for w in words:
        if len(w) < 6: continue
        for n in ns:
            if w.lower() in n["label"].lower(): return n
    return None

def labels(ns):
    return [n["label"] for n in ns if n["label"]]

def tap(n, wait=3):
    sh(f"adb shell input tap {n['cx']} {n['cy']}"); time.sleep(wait)

# 0) شاشة أول تشغيل: قائمة صلاحيات + «اختيار المدينة يدويًا». لازم نخلصها الأول وإلا هنفضل واقفين عليها.
ns = nodes("start")
print("شاشة البداية:", " | ".join(labels(ns)[:14]))
if find(ns, ["اختيار المدينة يدويًا"]):
    city = find(ns, ["اختيار المدينة يدويًا"])
    tap(city, 5)
    nsC = nodes("cities")
    print("قايمة المدن:", " | ".join(labels(nsC)[:10]))
    c = find(nsC, ["القاهرة", "Cairo"])
    if c: tap(c, 5); print("CITY: القاهرة")
    else: print("CITY: مش لاقي القاهرة")
else:
    print("CITY: الشاشة مش فيها زرار المدينة")
# «تم» في آخر الشاشة: نلف لتحت الأول وبعدين نطابق الكلمة لوحدها بالظبط
for k in range(4):
    ns = nodes(f"check{k}")
    done = find(ns, ["تم", "Done", "ابدأ"])
    if done:
        tap(done, 6); print("DONE:", done["label"]); break
    sh("adb shell input swipe 540 1700 540 800 400"); time.sleep(2)
else:
    print("DONE: مفيش زرار «تم»")
ns = nodes("aftercheck")
print("بعد الشيك ليست:", " | ".join(labels(ns)[:14]))
# جولة الإرشادات بتغطي الشاشة الرئيسية (نجمة/التالي/تخطي). بنقفلها كلها الأول.
for k in range(3):
    sk = find(ns, ["اقفل كل الإرشادات", "تخطي", "Skip"])
    if not sk: break
    tap(sk, 5); print("TOUR:", sk["label"]); ns = nodes(f"tour{k}")
print("HOME0-ALL:", " | ".join(labels(ns)[:40]))

# 1) نوصل لشاشة الكروت من جوه التطبيق (مش بـam start)
reached = False
for attempt in range(10):
    ns = nodes(f"step{attempt}")
    hit = find(ns, ["جهّز كارت", "كارت تهنئة", "الكروت", "دعوة بكود"])
    if hit:
        print("OPEN:", hit["label"]); tap(hit, 5); reached = True; break
    # لو مفيش، ندور جوه قايمة «المزيد» أو ننزل لتحت
    more = find(ns, ["المزيد", "More"])
    if more: tap(more, 4); continue
    sh("adb shell input swipe 540 1800 540 700 500"); time.sleep(2)
    if attempt == 1: print("HOME-ALL:", " | ".join(labels(nodes("home"))[:30]))
print("REACHED:", reached)
ns = nodes("cards")
print("شاشة الكروت:", " | ".join(labels(ns)[:20]))

# 2) تاب «دعوة بكود»
inv = find(ns, ["دعوة بكود", "QR invite"])
if inv:
    tap(inv, 4); ns = nodes("invite")
print("تاب الدعوة:", " | ".join(labels(ns)[:26]))

# 3) الـ١٥ جملة والرابط
longar = [l for l in labels(ns) if len(l) > 25 and re.search(r"[\u0600-\u06FF]", l)]
print("CHIPS-LONG:", len(longar))
print("FIRST-CHIP:", FIRST in " | ".join(labels(ns)))
print("LINK-SHOWN:", [l for l in labels(ns) if "http" in l or "github" in l][:2])
sh("adb exec-out screencap -p > share-screen.png")

# 4) «شارك»
btn = find(ns, ["شارك", "Share"])
if not btn:
    print("::error::مفيش زرار «شارك» على الشاشة"); raise SystemExit(1)
tap(btn, 6)
sh("adb exec-out screencap -p > share-chooser.png")
ns2 = nodes("chooser")
print("اللي اتفتح بعد «شارك»:", " | ".join(labels(ns2)[:16]))

# 5) نبعت للرسائل عشان النص يبان بعينه في خانة الكتابة
tgt = find(ns2, ["Messages", "الرسائل", "Gmail", "Keep", "Notes", "Bluetooth", "Nearby"])
if tgt:
    print("TARGET:", tgt["label"]); tap(tgt, 8)
    sh("adb exec-out screencap -p > share-target.png")
    ns3 = nodes("target")
    txt = " | ".join(labels(ns3))
    print("النص وصل؟", FIRST in txt)
    print("اللي في الشاشة اللي بعدها:", txt[:400])
else:
    print("::warning::مفيش تطبيق هدف ظاهر في قايمة الشير")
print("SHARE-DONE")
