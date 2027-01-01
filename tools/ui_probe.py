#!/usr/bin/env python3
"""يقرا ملف uiautomator ويقول مكان نص على الشاشة.

    ui_probe.py FILE has NEEDLE        -> exit 0 لو موجود، 1 لو مش موجود
    ui_probe.py FILE tap NEEDLE        -> "x y" (سنتر أقرب أب قابل للدوس، وإلا السنتر بتاع العقدة)
    ui_probe.py FILE bounds NEEDLE     -> "x1 y1 x2 y2" بتاع أول عقدة فيها النص
    ui_probe.py FILE texts             -> كل النصوص غير الفاضية، سطر لكل واحد
"""
import re, sys, xml.etree.ElementTree as ET

path, cmd = sys.argv[1], sys.argv[2]
needle = sys.argv[3] if len(sys.argv) > 3 else ""
try:
    root = ET.parse(path).getroot()
except Exception:
    sys.exit(2)

parent = {c: p for p in root.iter() for c in p}


def box(n):
    m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", n.get("bounds") or "")
    return tuple(map(int, m.groups())) if m else None


def label(n):
    return (n.get("text") or "") + " " + (n.get("content-desc") or "")


if cmd == "texts":
    for n in root.iter("node"):
        for v in (n.get("text"), n.get("content-desc")):
            if v and v.strip():
                print(v)
    sys.exit(0)

hits = [n for n in root.iter("node") if needle and needle in label(n)]
if cmd == "has":
    sys.exit(0 if hits else 1)

if not hits:
    sys.exit(1)

if cmd == "bounds":
    b = box(hits[0])
    if not b:
        sys.exit(1)
    print(*b)
    sys.exit(0)

if cmd == "tap":
    best = None
    for n in hits:
        target = n
        up = n
        while up in parent:
            up = parent[up]
            if up.get("clickable") == "true":
                target = up
                break
        b = box(target) or box(n)
        if not b:
            continue
        area = (b[2] - b[0]) * (b[3] - b[1])
        if best is None or area > best[0]:
            best = (area, (b[0] + b[2]) // 2, (b[1] + b[3]) // 2)
    if not best:
        sys.exit(1)
    print(best[1], best[2])
    sys.exit(0)

sys.exit(2)
