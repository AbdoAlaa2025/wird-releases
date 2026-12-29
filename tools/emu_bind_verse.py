#!/usr/bin/env python3
"""يحط ودجت «آية اليوم» على الهوم بأمر النظام بدل السحب من لستة الودجز، ويصوّره قبل وبعد دوسة «تم».

الطريقة: `adb shell cmd appwidget bind <hostId> <appWidgetId> <package> <provider>`.
الـhostId والـappWidgetId بيتقروا من الجهاز نفسه — مفيش رقم مفترض هنا. لو الأمر مش مدعوم على
النسخة دي، السكربت بيطبع `cmd appwidget help` والـdumpsys وبيخرج بفشل واضح، مش بيكمل بالتخمين.
"""
import os, re, subprocess, sys, time

OUT = os.environ.get("OUTDIR", ".")
PKG = "com.aladdinadv.wird"
CLS = "com.aladdinadv.wird.widget.halqa.VerseDoneHalqaReceiver"

def sh(cmd, t=240):
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=t)
    return r.stdout + (("\n" + r.stderr) if r.stderr.strip() else "")

def save(name, text):
    open(os.path.join(OUT, name), "w").write(text)

def nodes():
    sh("adb shell uiautomator dump /sdcard/b.xml")
    xml = sh("adb shell cat /sdcard/b.xml")
    save("ui-bind.xml", xml)
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        t = m.group(0)
        tx = re.search(r'text="([^"]*)"', t)
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', t)
        if not b:
            continue
        x1, y1, x2, y2 = map(int, b.groups())
        out.append(((tx.group(1) if tx else ""), (x1 + x2) // 2, (y1 + y2) // 2))
    return out

def shot(name):
    sh(f"adb exec-out screencap -p > {os.path.join(OUT, name)}")

def main():
    help_txt = sh("adb shell cmd appwidget help")
    save("cmd-appwidget-help.txt", help_txt)
    print("== cmd appwidget help ==")
    print(help_txt.strip()[:1200])

    dump = sh("adb shell dumpsys appwidget")
    save("dumpsys-appwidget.txt", dump)
    hosts = []
    for pat in (r"hostId=(\d+)", r"AppWidgetHost\{[^}]*?id=(\d+)", r"host id[ :=]+(\d+)"):
        hosts += [int(x) for x in re.findall(pat, dump)]
    hosts = sorted(set(hosts)) or [1, 2, 3]
    print("== candidate host ids:", hosts)

    bound = False
    for host in hosts:
        alloc = sh(f"adb shell cmd appwidget allocate_ids {host} 1")
        ids = [int(x) for x in re.findall(r"\b(\d{1,4})\b", alloc) if int(x) != host]
        print(f"   host {host}: allocate_ids -> {alloc.strip()[:160]} ids={ids}")
        for wid in ids[:3]:
            r = sh(f"adb shell cmd appwidget bind {host} {wid} {PKG} {CLS}")
            print(f"   bind host={host} id={wid}: {r.strip()[:200]}")
            time.sleep(2)
            if "VerseDone" in sh("adb shell dumpsys appwidget"):
                bound = True
                break
        if bound:
            break

    sh("adb shell input keyevent KEYCODE_HOME"); time.sleep(4)
    shot("shot-bind-1-before.png")
    before = [n for n in nodes() if n[0].strip()]
    ayah_before = [t for t, _, _ in before]
    save("ui-bind-before.txt", "\n".join(ayah_before))
    print("== texts on screen before:", ayah_before[:12])

    if not bound:
        print("::error::مقدرتش أعمل bind للودجت بأمر النظام — شوف cmd-appwidget-help.txt وdumpsys-appwidget.txt")
        return 1

    btn = next((n for n in nodes() if n[0].strip() == "تم"), None)
    if not btn:
        print("::error::الودجت اتحط لكن مفيش زر «تم» على الشاشة — شوف shot-bind-1-before.png")
        return 1
    sh(f"adb shell input tap {btn[1]} {btn[2]}"); time.sleep(4)
    shot("shot-bind-2-after.png")
    after = [t for t, _, _ in nodes() if t.strip()]
    save("ui-bind-after.txt", "\n".join(after))
    print("== texts on screen after:", after[:12])
    changed = ayah_before != after
    print(f"BIND: bound=True face_changed={changed}")
    if not changed:
        print("::error::الدوس على «تم» ما غيّرش حاجة على الشاشة")
        return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
