#!/usr/bin/env python3
"""ينزّل الودجتات من جوه التطبيق (requestPinAppWidget) — المسار اللي بيتخطى منتقي اللانشر.

ده المسار اللي بيشتغل على لانشرات مقيّدة زي ColorOS. بنمشي: الرئيسية ← الإعدادات ←
«الودجت وإزاي تضيفها» ← «إضافة للشاشة الرئيسية» لكل ودجت ← نأكد التأكيد ← ونتحقق
من اللوج بتاع التطبيق (`pin result=added`) ومن عدد الودجتات المربوطة عند النظام.
"""
import os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")
PKG = "com.aladdinadv.wird"
NAMES = ["آية اليوم", "ساعة القاهرة", "تسبيح", "مواقيت الصلاة", "وِردي"]

def sh(cmd, t=240):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def nodes(tag=None):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    if tag:
        open(os.path.join(OUT, f"pn-{tag}.xml"), "w").write(xml)
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        out.append({"label": (tx.group(1) if tx else "").strip(), "cx": (x1+x2)//2, "cy": (y1+y2)//2})
    return out

def find(ns, words):
    for n in ns:
        if n["label"] in words: return n
    for n in ns:
        if n["label"] and len(n["label"]) <= 14 and any(w in n["label"] for w in words): return n
    return None

def tap(n, why=""):
    if not n: return False
    sh(f"adb shell input tap {n['cx']} {n['cy']}")
    print(f"   tap «{n['label'][:38]}» {why}")
    time.sleep(3)
    return True

def fg():
    return PKG in sh("adb shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity")

def launch():
    sh(f"adb shell am start -W -n {PKG}/.MainActivity >/dev/null 2>&1")
    for _ in range(20):
        if fg(): return True
        time.sleep(2)
    return False

def bound():
    out = sh("adb shell dumpsys appwidget 2>/dev/null | grep -o 'widgets.size=[0-9]*'")
    return sum(int(m) for m in re.findall(r'widgets\.size=(\d+)', out))


# --- تنقّل مبني على الشاشة الفعلية (navdiag 53147425183) ---
# الترتيب الحقيقي بعد أول فتح: دايلوج إذن الإشعارات («بعدين») ← قائمة الأذونات («تم»، آخر صفحة)
# ← الرئيسية وعليها **جولة إرشاد 33 خطوة** («1 / 33» + «اقفل كل الإرشادات»). لازم نقفل الجولة
# الأول، وإلا الجولة بتغطي شبكة الرئيسية وكل بحث بعد كده بيرجع فاضي.
# الدوال دي مستقلة عن أي مساعد تاني في الملف عشان تشتغل في أي سكربت من غير تعارض أسماء.
HOME = ["فتح المواقيت", "اختر مدينتك", "المسبحة", "القراءة والحفظ", "المكتبة", "متابعتي"]
CLOSERS = ["اقفل كل الإرشادات", "بعدين", "تخطي", "حسنًا", "لاحقًا", "قفل", "تم"]

def _exact(ns, words):
    for n in ns:
        if n["label"] in words: return n
    for n in ns:
        if n["label"] and len(n["label"]) <= 14 and any(n["label"].startswith(w) for w in words): return n
    return None

def _tap(n, why=""):
    if not n: return False
    sh(f"adb shell input tap {n['cx']} {n['cy']}")
    print(f"   tap «{n['label'][:38]}» {why}")
    time.sleep(3)
    return True

def _fg():
    win = sh("adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus")
    if "com.aladdinadv.wird" in win: return True
    if "permissioncontroller" in win or "GrantPermissions" in win: return True
    return "com.aladdinadv.wird" in sh("adb shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity")

def _launch():
    sh("adb shell am start -W -n com.aladdinadv.wird/.MainActivity >/dev/null 2>&1")
    for _ in range(20):
        if _fg(): return True
        time.sleep(2)
    return False

def reach_home(limit=12):
    for i in range(limit):
        ns = nodes()
        tour = _exact(ns, ["اقفل كل الإرشادات"])
        if tour:
            _tap(tour, "قفل جولة الإرشاد"); time.sleep(2); continue
        d = _exact(ns, CLOSERS)
        if d:
            _tap(d, "قفل نافذة"); time.sleep(2); continue
        if find(ns, HOME):
            return True
        found = False
        for _ in range(3):
            sh("adb shell input swipe 540 1700 540 700 400"); time.sleep(2)
            d2 = _exact(nodes(), CLOSERS)
            if d2:
                _tap(d2, "قفل بعد السكرول"); time.sleep(2); found = True; break
        if found: continue
        if not _fg():
            _launch(); continue
        sh("adb shell input swipe 540 1700 540 700 400"); time.sleep(2)
    return bool(find(nodes(), HOME))

def pin_log():
    out = sh(f"adb shell logcat -d -s WidgetPin 2>/dev/null | tail -20")
    return out

CLOSERS = ["بعدين", "تم", "حسنًا", "لاحقًا", "تخطي", "اقفل كل الإرشادات", "مش دلوقتي"]
CONFIRM = ["إضافة تلقائية", "Add automatically", "إضافة إلى الشاشة الرئيسية", "إضافة", "Add"]

def clear_popups(limit=8):
    for i in range(limit):
        ns = nodes()
        d = find(ns, CLOSERS)
        if d:
            tap(d, "قفل نافذة")
            continue
        return

def to_home():
    """يرجّعنا لشبكة الرئيسية: لو إحنا في شاشة تانية، BACK لحد ما تظهر علامة من الشبكة."""
    for _ in range(6):
        ns = nodes()
        if find(ns, ["القراءة والحفظ", "المسبحة", "المكتبة"]):
            return True
        clear_popups(2)
        ns = nodes()
        d = find(ns, ["رجوع", "×", "إغلاق"])
        if d and d["label"] in ("رجوع", "×"):
            tap(d, "رجوع"); continue
        sh("adb shell input keyevent KEYCODE_BACK"); time.sleep(3)
        if not fg():
            launch()
    return bool(find(nodes(), ["القراءة والحفظ", "المسبحة", "المكتبة"]))

print("== فتح التطبيق:", launch())
if not reach_home():
    print("PIN: FAIL (مش وصلت للرئيسية)")
    raise SystemExit(1)
print("== في الرئيسية")

# الإعدادات كارت في شبكة الرئيسية — بنسكرول لحد ما نلاقيه
settings = None
for i in range(8):
    ns = nodes()
    settings = find(ns, ["الإعدادات"])
    if settings: break
    sh("adb shell input swipe 540 1700 540 700 400"); time.sleep(2)
if not settings:
    print("PIN: FAIL (مش لاقي كارت الإعدادات)")
    raise SystemExit(1)
tap(settings, "الإعدادات")
time.sleep(2)
clear_popups()
# بعد جولة الإرشاد التطبيق بيروح على شاشة «الجديد» — بنرجع للرئيسية ونفتح الإعدادات تاني
if not find(nodes(), ["الودجت وإزاي تضيفها"]):
    print("   (مش في الإعدادات — برجع للرئيسية وأحاول تاني)")
    to_home()
    for i in range(8):
        ns = nodes()
        s2 = find(ns, ["الإعدادات"])
        if s2: tap(s2, "الإعدادات (تاني)"); break
        sh("adb shell input swipe 540 1700 540 700 400"); time.sleep(2)
    time.sleep(2); clear_popups()

# مطابقة كاملة للنص: «الودجت» وحدها كانت بتلقط كروت تانية (الخط، الوصول السهل)
card = None
for i in range(8):
    ns = nodes()
    card = _exact(ns, ["الودجت وإزاي تضيفها"])
    if card: break
    sh("adb shell input swipe 540 1700 540 700 400"); time.sleep(2)
if not card:
    print("PIN: FAIL (مش لاقي كارت الودجت في الإعدادات)"); raise SystemExit(1)
tap(card, "كارت الودجت")
time.sleep(3)

before = bound()
print(f"== ودجتات مربوطة قبل: {before}")
done = 0
for name in NAMES:
    added = False
    for page in range(10):
        ns = nodes(f"gallery-{name}-{page}")
        if page == 0:
            seen = [x["label"] for x in ns if x["label"]][:18]
            print(f"   [شاشة المعرض] {' | '.join(seen)}")
        target = find(ns, [name])
        add = find(ns, ["إضافة للشاشة الرئيسية"])
        if target and add:
            tap(add, f"إضافة «{name}»")
            # نافذة تأكيد اللانشر بتظهر بعد ثانية أو اتنين، وبنستناها بدل ما نحكم بعد ٣ ثواني مرة واحدة
            c = None
            for _ in range(8):
                time.sleep(2)
                ns2 = nodes(f"confirm-{name}")
                c = find(ns2, CONFIRM)
                if c: break
            if c:
                tap(c, "تأكيد النظام")
                time.sleep(4)
            else:
                print(f"   [{name}] مفيش نافذة تأكيد ظهرت")
            b = bound()
            print(f"   [{name}] مربوط بعد: {b} (كان {before})")
            added = b > before
            if added: done += 1; before = b
            sh(f"adb exec-out screencap -p > pn-home-{name}.png")
            break
        sh("adb shell input swipe 540 1700 540 700 400"); time.sleep(2)
    if not added:
        print(f"   [{name}] مش اتنزّل")

print("== لوج التطبيق (WidgetPin):")
print(pin_log())
print(f"PIN-SUMMARY: نزل {done} من {len(NAMES)} · مربوط نهائي {bound()}")
