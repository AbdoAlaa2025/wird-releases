#!/usr/bin/env python3
"""اختبار صوت readingschool و kidsaudio من جوه التطبيق، بدليل على اسم الملف اللي اتفتح.

الدليل: التطبيق بينسخ المقطع اللي بيشغّله في cache/school_v2/<اسم الملف>، فبنقرا
المجلد ده بعد كل ضغطة — الاسم اللي بيظهر هو الملف اللي اتفتح فعلًا، مش مجرد «الصوت شغال».
وبنسجّل كمان حالة المشغّل عند النظام ولوج الأخطاء.
"""
import os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=240):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def nodes(tag=None):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    if tag:
        open(os.path.join(OUT, f"au-{tag}.xml"), "w").write(xml)
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        cl = re.search(r'clickable="([^"]*)"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        out.append({"label": (tx.group(1) if tx else "").strip(), "clickable": (cl.group(1) if cl else "false"),
                    "cx": (x1+x2)//2, "cy": (y1+y2)//2})
    return out

def find(ns, words):
    for n in ns:
        if any(w in n["label"] for w in words): return n
    return None

def find_exact(ns, words):
    """مطابقة كاملة للنص، وللأزرار القصيرة بس.

    المطابقة الجزئية كانت بتلقط فقرة كاملة لأن كلمة «تم» موجودة جوه «يتم» — فالضغط
    كان بيروح على نص مش زرار.
    """
    for n in ns:
        if n["label"] in words: return n
    for n in ns:
        if n["label"] and len(n["label"]) <= 10 and any(n["label"].startswith(w) for w in words): return n
    return None

def cache_files():
    d = sh("adb shell ls -1 /data/data/com.aladdinadv.wird/cache/school_v2 2>/dev/null").split()
    return d

def player_state():
    a = sh("adb shell dumpsys audio 2>/dev/null | grep -iE 'state:started|state:paused|players:' | head -6")
    return " / ".join(l.strip() for l in a.splitlines() if l.strip())

def errors():
    a = sh("adb shell logcat -d -t 300 2>/dev/null | grep -iE 'MediaPlayer|ogg|SchoolAudio|readingschool' | grep -iE 'error|fail|exception' | tail -3")
    return " | ".join(a.splitlines())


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

def dismiss_guide():
    for _ in range(6):
        ns = nodes()
        g = find(ns, ["تخطي", "تم", "إغلاق", "×", "Skip", "Got it", "التالي"])
        if g and g["clickable"] == "true":
            sh(f"adb shell input tap {g['cx']} {g['cy']}"); time.sleep(2)
        else:
            return

def scroll_find(words, tries=10):
    """بيدوّر بالسكرول، وبيطبع اللي شايفه كل خطوة — عشان لو الاسم مختلف نعرف بدل ما نخمّن."""
    for i in range(tries):
        ns = nodes(f"scroll-{i}")
        n = find(ns, words)
        if n: return n
        seen = [x["label"] for x in ns if x["label"]][:14]
        print(f"   [سكرول {i}] شفت: {' | '.join(seen)}")
        sh("adb shell input swipe 540 1600 540 700 500"); time.sleep(2)
    return None

# --- قراءة

PKG = "com.aladdinadv.wird"

def app_fg():
    """التطبيق في المقدمة؟ بنقبل كمان نافذة إذن النظام لأن التطبيق بيبقى تحتها شغّال.

    الفحص القديم كان بيعتمد على topResumedActivity بس، ولما نافذة إذن نظام تبقى فوق،
    كان بيقول «التطبيق خرج» ويحاول يفتحه من جديد فيلف في حلقة.
    """
    win = sh("adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus")
    if PKG in win: return True
    if "permissioncontroller" in win or "GrantPermissions" in win: return True
    return PKG in sh("adb shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity")

def launch(wait=40):
    """يفتح التطبيق ويستنى لحد ما يبقى في المقدمة فعلًا.

    بعد pm clear الإقلاع البارد بياخد ١٥–٢٠ ثانية، وخلالها الشاشة بتفضل شاشة
    اللانشر — والحكم على أول فريم بيدي «مفيش تطبيق» وهو لسه بيحمّل.
    """
    sh(f"adb shell am start -W -n {PKG}/.MainActivity >/dev/null 2>&1")
    for _ in range(wait // 2):
        if app_fg(): return True
        time.sleep(2)
    return False

sh("adb root >/dev/null 2>&1"); time.sleep(2)
print("== فتح التطبيق:", launch())
dismiss_guide(); time.sleep(1)
# التطبيق بيفتح على شاشة الإعدادات (أذونات وتنبيهات)، والرئيسية وراها. بنرجع بالـBACK
# لحد ما نلاقي علامة من الرئيسية — من غير كده كل البحث بعد كده بيدوّر في الشاشة الغلط.
# علامات موجودة على شبكة الرئيسية بس — «مواقيت الصلاة» بتظهر كمان جوه نص دايلوج الأذونات،
# فاستخدامها كعلامة خلّى الفحص يفتكر إنه وصل الرئيسية وهو لسه على الدايلوج.
reached = reach_home()
print("وصلت الرئيسية:", reached, "· نصوص:", " | ".join([n["label"] for n in nodes() if n["label"]][:8]))
before = set(cache_files())
print("ملفات الكاش قبل:", len(before))
# «مدرسة القراءة» جوه مجموعة «القراءة والحفظ» على الشاشة الرئيسية، مش كارت مباشر
grp = scroll_find(["القراءة والحفظ", "Reading and memorising"])
if grp:
    sh(f"adb shell input tap {grp['cx']} {grp['cy']}"); time.sleep(5)
    dismiss_guide(); time.sleep(1)
    print("فتحت مجموعة القراءة والحفظ")
else:
    print("مفيش مجموعة «القراءة والحفظ» — هدوّر على الكارت مباشرة")
card = scroll_find(["مدرسة القراءة", "Reading school"])
if not card:
    ns = nodes("homefail")
    print("نصوص الشاشة اللي وقفت عندها:", " | ".join([n["label"] for n in ns if n["label"]][:25]))
    print("AUDIO: FAIL (مش لاقي كارت مدرسة القراءة)"); raise SystemExit(1)
sh(f"adb shell input tap {card['cx']} {card['cy']}"); time.sleep(5)
dismiss_guide(); time.sleep(1)
ns = nodes("school")
print("نصوص شاشة المدرسة:", " | ".join([n["label"] for n in ns if n["label"]][:20]))
tapped = 0
for n in ns:
    if tapped >= 5: break
    lab = n["label"]
    if lab and 1 <= len(lab) <= 3 and re.match(r'^[\u0621-\u064A]$', lab) and n["clickable"] == "true":
        sh(f"adb shell input tap {n['cx']} {n['cy']}"); time.sleep(3)
        new = [f for f in cache_files() if f not in before]
        before.update(new)
        print(f"[حرف {lab}] ملف اتفتح: {' | '.join(new) if new else 'مفيش'} · المشغّل: {player_state()} · أخطاء: {errors()}")
        tapped += 1
if tapped == 0:
    # مفيش حروف قابلة للضغط بالشكل ده — نجرّب أول عنصر قابل للضغط في الشاشة
    cl = [n for n in ns if n["clickable"] == "true" and n["label"]]
    print("محاولة بديلة: عناصر قابلة للضغط:", [n["label"] for n in cl][:10])
    for n in cl[:5]:
        sh(f"adb shell input tap {n['cx']} {n['cy']}"); time.sleep(3)
        new = [f for f in cache_files() if f not in before]; before.update(new)
        print(f"[ضغط «{n['label']}»] ملف اتفتح: {' | '.join(new) if new else 'مفيش'} · المشغّل: {player_state()}")
print("AUDIO-READING-DONE:", len(before))
sh("adb exec-out screencap -p > au-school.png")
