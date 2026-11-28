#!/usr/bin/env python3
"""Print a WCAG contrast table for the token pairs the UI uses (markdown)."""
import json, os, sys
T = json.load(open(os.path.join(os.path.dirname(__file__), "..", "tokens", "reeltinee.json")))
def lum(h):
    h = h.lstrip("#"); c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    c = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
def ratio(a, b):
    la, lb = sorted([lum(a), lum(b)], reverse=True); return (la + .05) / (lb + .05)
PAIRS = [("text", "background", 4.5), ("text", "surface", 4.5), ("text", "surfaceRaised", 4.5),
         ("textMuted", "background", 4.5), ("textMuted", "surface", 4.5), ("accentText", "background", 4.5),
         ("accentText", "surface", 4.5), ("actionText", "action", 4.5), ("liveText", "live", 4.5),
         ("focus", "background", 3), ("progress", "surfaceRaised", 3), ("action", "background", 3)]
fail = 0
print("| Theme | Foreground | Background | Ratio | Needs | Result |\n|---|---|---|---|---|---|")
for name, th in list(T["themes"].items()) + [("light (web)", T["light"])]:
    for fg, bg, need in PAIRS:
        if fg in th and bg in th:
            r = ratio(th[fg], th[bg]); ok = r >= need; fail += not ok
            print(f"| {name} | {fg} {th[fg]} | {bg} {th[bg]} | {r:.2f} | {need} | {'pass' if ok else 'FAIL'} |")
sys.exit(1 if fail else 0)
