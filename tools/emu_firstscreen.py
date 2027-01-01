#!/usr/bin/env python3
"""إيه أول شاشة بتظهر في التطبيق من حالة نضيفة (pm clear)؟

بيصور ويسجّل نصوص الشاشة في ثلاث لحظات: بعد الفتح، بعد قفل قائمة الأذونات، وبعد
إعادة فتح التطبيق تاني — عشان نفرّق بين «شاشة بداية» و«قائمة تظهر مرة واحدة».
"""
import os, re, subprocess, time

OUT = os.environ.get("OUTDIR", ".")

def sh(cmd, t=240):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t).stdout

def snap(tag):
    sh("adb shell uiautomator dump /sdcard/p.xml")
    xml = sh("adb shell cat /sdcard/p.xml")
    open(os.path.join(OUT, f"fs-{tag}.xml"), "w").write(xml)
    sh(f"adb exec-out screencap -p > fs-{tag}.png")
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b: continue
        x1, y1, x2, y2 = map(int, b.groups())
        out.append({"label": (tx.group(1) if tx else "").strip(), "cx": (x1+x2)//2, "cy": (y1+y2)//2})
    labels = [n["label"] for n in out if n["label"]]
    print(f"[{tag}] {len(labels)} نص: " + " | ".join(labels[:18]))
    return out, labels

def find(ns, words):
    """مطابقة كاملة الأول، وبعدين للعناصر القصيرة بس.

    المطابقة الجزئية على أي طول كانت بتلقط فقرة كاملة («يتم» فيها «تم»).
    """
    for n in ns:
        if n["label"] in words: return n
    for n in ns:
        if n["label"] and len(n["label"]) <= 10 and any(n["label"].startswith(w) for w in words): return n
    return None


PKG = "com.aladdinadv.wird"

def app_fg():
    out = sh("adb shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity")
    return PKG in out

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

pkg = PKG
print("== pm clear")
print(sh(f"adb shell pm clear {pkg}").strip())
time.sleep(2)
print("== فتح التطبيق:", launch())
time.sleep(3)
ns0, l0 = snap("clean-first")
time.sleep(6)
ns1, l1 = snap("clean-first-2")

# سلسلة الإغلاق: التطبيق بيعرض دايلوج إذن الإشعارات الأول («بعدين»)، وبعدين قائمة الأذونات («تم»)
for step in range(1, 5):
    ns, labels = snap(f"step{step}")
    d = find(ns, ["بعدين", "اسمح", "تم", "حسنًا", "لاحقًا", "تخطي"])
    if not d:
        print(f"== مفيش زرار للإغلاق في الخطوة {step}")
        break
    print(f"== خطوة {step}: بضغط «{d['label']}»")
    sh(f"adb shell input tap {d['cx']} {d['cy']}"); time.sleep(5)
snap("after-dismiss")

print("== إعادة فتح التطبيق (من غير مسح بيانات)")
sh(f"adb shell am force-stop {pkg}"); time.sleep(2)
print("== فتح:", launch())
time.sleep(3)
snap("second-launch")
