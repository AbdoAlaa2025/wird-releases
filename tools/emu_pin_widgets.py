#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Drive WIRD's widget gallery on the emulator: open one widget's card and tap «إضافة للشاشة الرئيسية».

The gallery is a list of cards; each card carries the widget's name and one add button. A flat UI dump has
several identical button labels, so the button is chosen by geometry: the nearest «إضافة للشاشة الرئيسية»
below the widget's name.

Usage:
  emu_pin_widgets.py find "<text>"            -> prints "x y" for a node (clickable ancestor preferred)
  emu_pin_widgets.py add-under "<name>"       -> prints "x y" of the add button belonging to that card
  emu_pin_widgets.py texts                    -> prints the visible texts, one per line
"""
import re
import sys
import xml.etree.ElementTree as ET

UI = "/tmp/ui.xml"


def load(path=UI):
    try:
        root = ET.parse(path).getroot()
    except Exception:
        return []
    parent = {c: p for p in root.iter() for c in p}
    nodes = []
    for n in root.iter("node"):
        m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", n.get("bounds") or "")
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        nodes.append({
            "el": n,
            "text": (n.get("text") or ""),
            "desc": (n.get("content-desc") or ""),
            "clickable": n.get("clickable") == "true",
            "cx": (x1 + x2) // 2, "cy": (y1 + y2) // 2,
            "y1": y1, "y2": y2,
            "parent": parent,
        })
    return nodes


def clickable_center(n):
    cur = n["el"]
    parent = n["parent"]
    while cur in parent:
        cur = parent[cur]
        if cur.get("clickable") == "true":
            m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", cur.get("bounds") or "")
            if m:
                x1, y1, x2, y2 = map(int, m.groups())
                return (x1 + x2) // 2, (y1 + y2) // 2
            break
    return n["cx"], n["cy"]


def find(nodes, needle):
    hits = [n for n in nodes if needle in n["text"] or needle in n["desc"]]
    if not hits:
        return None
    hits.sort(key=lambda n: (n["y1"], n["cx"]))
    return hits[0]


def main():
    if len(sys.argv) < 2:
        return 2
    cmd = sys.argv[1]
    nodes = load()
    if cmd == "texts":
        for n in nodes:
            if n["text"]:
                print(n["text"])
        return 0
    if cmd == "find":
        n = find(nodes, sys.argv[2])
        if not n:
            return 1
        x, y = clickable_center(n)
        print(x, y)
        return 0
    if cmd == "add-under":
        name = find(nodes, sys.argv[2])
        if not name:
            return 1
        buttons = [n for n in nodes if ("إضافة للشاشة الرئيسية" in n["text"] or "Add to home screen" in n["text"])
                   and n["y1"] >= name["y2"] - 20]
        if not buttons:
            return 1
        buttons.sort(key=lambda n: n["y1"] - name["y2"])
        b = buttons[0]
        x, y = clickable_center(b)
        print(x, y)
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main())
