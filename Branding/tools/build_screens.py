#!/usr/bin/env python3
"""Screen mockups for the Reeltinee UI motif spec (aesthetic reference, not pixel specs).

All poster art is abstract placeholder art with invented titles; no real film imagery.
"""
import sys, os
sys.path.insert(0, os.path.dirname(__file__))
from brand import *

POSTERS = [  # (title, top color, bottom color, motif)
    ("THE ORCHARD LINE", "#2F6B4F", "#F2C57C", "sun"),
    ("NEON FERRY", "#1B1F4A", "#E0457B", "moon"),
    ("GLASS CANYON", "#7A3B2E", "#F0A65A", "hills"),
    ("QUIET ENGINE", "#20333F", "#7FA7B5", "moon"),
    ("MOON OVER ROUTE 9", "#14213D", "#FCA311", "moon"),
    ("SALTWATER STATIC", "#0F4C5C", "#9AD1D4", "hills"),
    ("COPPER SKY", "#5B2333", "#F7B267", "sun"),
    ("THE LAST REEL", "#2B2D42", "#D90429", "hills"),
]
_pid = [0]

def poster(x, y, w, h, idx, rx=10, title=True):
    t, top, bot, motif = POSTERS[idx % len(POSTERS)]
    _pid[0] += 1; gid = f"pg{_pid[0]}"; cid = f"pc{_pid[0]}"
    d = (f'<linearGradient id="{gid}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{top}"/>'
         f'<stop offset="1" stop-color="{bot}"/></linearGradient>'
         f'<clipPath id="{cid}"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}"/></clipPath>')
    g = f'<g clip-path="url(#{cid})"><rect x="{x}" y="{y}" width="{w}" height="{h}" fill="url(#{gid})"/>'
    if motif == "sun":
        g += f'<circle cx="{x + w * .5}" cy="{y + h * .62}" r="{w * .28}" fill="#FFE1A8" opacity=".85"/>'
    elif motif == "moon":
        g += f'<circle cx="{x + w * .68}" cy="{y + h * .3}" r="{w * .2}" fill="#F4F1E8" opacity=".9"/>'
    g += (f'<path d="M{x} {y + h * .72} Q{x + w * .3} {y + h * .6} {x + w * .55} {y + h * .7} '
          f'T{x + w} {y + h * .66} V{y + h} H{x} Z" fill="#000" opacity=".35"/>')
    if title and h > 60:
        fs = max(9, min(w, h) * .11)
        words = t.split(); lines = [" ".join(words[:2]), " ".join(words[2:])] if len(words) > 2 else [t]
        for i, ln in enumerate(lines):
            g += text("display", ln, x + w / 2, y + h * .86 + i * fs * 1.05 - (len(lines) - 1) * fs * .5, fs,
                      "#FFFFFF", "middle", tracking=fs * .06, opacity=.92)
    return g + "</g>", d

def status_bar(t, w):
    return (text("ui-bold", "9:41", 34, 34, 16, t["text"]) +
            f'<rect x="{w - 72}" y="22" width="26" height="12" rx="3" fill="none" stroke="{t["text"]}" stroke-width="1.5"/>'
            f'<rect x="{w - 70}" y="24" width="18" height="8" rx="1.5" fill="{t["text"]}"/>')

def icon_glyph(kind, cx, cy, s, color):
    """Tiny line icons (placeholders for SF Symbols)."""
    sw = s * .11
    if kind == "search":
        return (f'<circle cx="{cx - s * .08}" cy="{cy - s * .08}" r="{s * .3}" fill="none" stroke="{color}" stroke-width="{sw}"/>'
                f'<line x1="{cx + s * .14}" y1="{cy + s * .14}" x2="{cx + s * .38}" y2="{cy + s * .38}" stroke="{color}" stroke-width="{sw}" stroke-linecap="round"/>')
    if kind == "house":
        return f'<path d="M{cx - s * .38} {cy} L{cx} {cy - s * .38} L{cx + s * .38} {cy} V{cy + s * .38} H{cx - s * .38} Z" fill="none" stroke="{color}" stroke-width="{sw}" stroke-linejoin="round"/>'
    if kind == "tv":
        return (f'<rect x="{cx - s * .4}" y="{cy - s * .3}" width="{s * .8}" height="{s * .52}" rx="{s * .08}" fill="none" stroke="{color}" stroke-width="{sw}"/>'
                f'<line x1="{cx - s * .2}" y1="{cy + s * .38}" x2="{cx + s * .2}" y2="{cy + s * .38}" stroke="{color}" stroke-width="{sw}" stroke-linecap="round"/>')
    if kind == "film":
        return (f'<rect x="{cx - s * .32}" y="{cy - s * .4}" width="{s * .64}" height="{s * .8}" rx="{s * .08}" fill="none" stroke="{color}" stroke-width="{sw}"/>'
                f'<line x1="{cx - s * .32}" y1="{cy}" x2="{cx + s * .32}" y2="{cy}" stroke="{color}" stroke-width="{sw}"/>')
    if kind == "gear":
        return (f'<circle cx="{cx}" cy="{cy}" r="{s * .3}" fill="none" stroke="{color}" stroke-width="{sw * 1.6}" stroke-dasharray="{s * .12} {s * .08}"/>'
                f'<circle cx="{cx}" cy="{cy}" r="{s * .12}" fill="none" stroke="{color}" stroke-width="{sw}"/>')
    if kind == "play":
        return f'<polygon points="{cx - s * .28},{cy - s * .36} {cx - s * .28},{cy + s * .36} {cx + s * .36},{cy}" fill="{color}"/>'
    if kind == "pause":
        return (f'<rect x="{cx - s * .3}" y="{cy - s * .36}" width="{s * .2}" height="{s * .72}" rx="2" fill="{color}"/>'
                f'<rect x="{cx + s * .1}" y="{cy - s * .36}" width="{s * .2}" height="{s * .72}" rx="2" fill="{color}"/>')
    if kind == "back10" or kind == "fwd10":
        sign = -1 if kind == "back10" else 1
        return (f'<path d="M{cx + sign * s * .3} {cy - s * .1} A{s * .34} {s * .34} 0 1 {0 if sign > 0 else 1} {cx - sign * s * .3} {cy - s * .1}" '
                f'fill="none" stroke="{color}" stroke-width="{sw}" stroke-linecap="round"/>' +
                text("ui-bold", "10", cx, cy + s * .2, s * .32, color, "middle"))
    if kind == "chevron":
        return f'<path d="M{cx - s * .12} {cy - s * .25} L{cx + s * .13} {cy} L{cx - s * .12} {cy + s * .25}" fill="none" stroke="{color}" stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round"/>'
    if kind == "check":
        return f'<path d="M{cx - s * .3} {cy} L{cx - s * .08} {cy + s * .22} L{cx + s * .32} {cy - s * .22}" fill="none" stroke="{color}" stroke-width="{sw * 1.3}" stroke-linecap="round" stroke-linejoin="round"/>'
    return ""

def tab_bar(t, w, h, active):
    y = h - 84
    b = f'<rect x="0" y="{y}" width="{w}" height="84" fill="{t["bg"]}" opacity=".96"/>'
    b += f'<line x1="0" y1="{y}" x2="{w}" y2="{y}" stroke="{t["surface2"]}" stroke-width="1"/>'
    for i, (k, lab) in enumerate([("house", "Home"), ("tv", "Live TV"), ("film", "Library"), ("gear", "Settings")]):
        cx = w * (i + .5) / 4
        col = t["accentText"] if lab == active else t["muted"]
        b += icon_glyph(k, cx, y + 24, 24, col) + text("ui-medium", lab, cx, y + 52, 11, col, "middle")
    b += f'<rect x="{w / 2 - 67}" y="{h - 9}" width="134" height="5" rx="2.5" fill="{t["text"]}"/>'
    return b

def section_title(t, s, x, y, see_all=True, w=393):
    b = text("display-semi", s, x, y, 22, t["text"], tracking=.3)
    if see_all:
        b += text("ui-medium", "See all", w - 20, y, 14, t["accentText"], "end")
    return b

def button(t, x, y, w, h, label, primary=True, icon=None, size=17):
    if primary:
        b = f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{h * .28}" fill="{t["action"]}"/>'
        col = t["actionText"]
    else:
        b = f'<rect x="{x + 1}" y="{y + 1}" width="{w - 2}" height="{h - 2}" rx="{h * .28}" fill="none" stroke="{t["text"]}" stroke-width="1.5"/>'
        col = t["text"]
    tx = x + w / 2
    if icon:
        b += icon_glyph(icon, x + w * .3, y + h / 2, h * .42, col)
        tx += w * .08
    b += text("ui-bold", label, tx, y + h / 2 + size * .36, size, col, "middle")
    return b

# ---------- iPhone Home ----------
def iphone_home(t):
    W, H = 393, 852
    defs = (f'<linearGradient id="heroFade" x1="0" y1="0" x2="0" y2="1"><stop offset=".35" stop-color="{t["bg"]}" stop-opacity="0"/>'
            f'<stop offset="1" stop-color="{t["bg"]}"/></linearGradient>')
    b = f'<rect width="{W}" height="{H}" fill="{t["bg"]}"/>'
    # hero art
    g, d = poster(0, 0, W, 470, 4, rx=0, title=False); b += g; defs += d
    b += f'<rect width="{W}" height="470" fill="url(#heroFade)"/>'
    b += status_bar(t, W)
    name = "wordmark-sunset" if t is SUN else "wordmark-dark"
    wm = logo_path(name, 38 * 754 / 245)
    b += embed(wm, 18, 52, h=38)
    b += f'<circle cx="{W - 36}" cy="72" r="18" fill="{t["bg"]}" opacity=".55"/>' + icon_glyph("search", W - 36, 72, 18, t["text"])
    b += text("label", "NOW SHOWING", 20, 318, 13, t["gold"], tracking=3.2)
    b += text("display", "Moon Over Route 9", 20, 360, 40, t["text"])
    b += text("ui", "2025 · 1h 52m · Drama", 20, 386, 14, t["muted"])
    b += button(t, 20, 404, 150, 48, "Play", True, "play")
    b += button(t, 182, 404, 110, 48, "Details", False)
    # on now (live)
    y = 500
    b += section_title(t, "On Now", 20, y)
    for i in range(3):
        x = 20 + i * 150
        g, d = poster(x, y + 14, 140, 79, i + 1, rx=12, title=False); b += g; defs += d
        b += f'<rect x="{x + 8}" y="{y + 22}" width="38" height="18" rx="4" fill="{t["action"]}"/>'
        b += text("ui-bold", "LIVE", x + 27, y + 35, 10, t["actionText"], "middle", tracking=.8)
        b += text("ui-medium", ["Channel 4", "Film Four", "Cinema 1"][i], x, y + 112, 13, t["text"])
    # continue watching
    y = 650
    b += section_title(t, "Continue Watching", 20, y)
    for i in range(3):
        x = 20 + i * 150
        g, d = poster(x, y + 14, 140, 79, i + 5, rx=12, title=False); b += g; defs += d
        b += f'<rect x="{x + 10}" y="{y + 83}" width="120" height="4" rx="2" fill="#000" opacity=".45"/>'
        b += f'<rect x="{x + 10}" y="{y + 83}" width="{[80, 40, 100][i]}" height="4" rx="2" fill="{t["progress"]}"/>'
        b += text("ui-medium", POSTERS[(i + 5) % 8][0].title(), x, y + 112, 13, t["text"])
    b += tab_bar(t, W, H, "Home")
    return svg(W, H, b, defs)

# ---------- Player overlay (iPhone landscape) ----------
def player(t):
    W, H = 852, 393
    defs = ('<linearGradient id="scrimT" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#000" stop-opacity=".65"/>'
            '<stop offset=".3" stop-color="#000" stop-opacity="0"/><stop offset=".6" stop-color="#000" stop-opacity="0"/>'
            '<stop offset="1" stop-color="#000" stop-opacity=".75"/></linearGradient>')
    g, d = poster(0, 0, W, H, 2, rx=0, title=False); defs += d
    b = g + f'<rect width="{W}" height="{H}" fill="url(#scrimT)"/>'
    b += text("ui-bold", "Glass Canyon", 60, 46, 18, "#FFF") + text("ui", "Episode 3 · The Dry Season", 60, 68, 13, "#FFFFFF", opacity=.8)
    b += f'<path d="M30 36 L40 46 M30 46 L40 36" stroke="#FFF" stroke-width="2.5" stroke-linecap="round"/>'
    for i, lab in enumerate(["CC", "AUDIO", "SPEED"]):
        b += text("label", lab, W - 220 + i * 70, 50, 14, "#FFF", "middle", tracking=1.5)
    cx, cy = W / 2, H / 2
    b += f'<circle cx="{cx}" cy="{cy}" r="38" fill="#000" opacity=".35"/>' + icon_glyph("pause", cx, cy, 40, "#FFF")
    b += icon_glyph("back10", cx - 120, cy, 44, "#FFF") + icon_glyph("fwd10", cx + 120, cy, 44, "#FFF")
    # scrubber: brand progress color, cream thumb
    y = H - 54
    b += f'<rect x="60" y="{y}" width="{W - 120}" height="5" rx="2.5" fill="#FFF" opacity=".3"/>'
    b += f'<rect x="60" y="{y}" width="{(W - 120) * .62}" height="5" rx="2.5" fill="{t["progress"]}"/>'
    b += f'<circle cx="{60 + (W - 120) * .62}" cy="{y + 2.5}" r="9" fill="{t["cream"]}"/>'
    b += text("ui-medium", "31:04", 60, y + 30, 13, "#FFF") + text("ui-medium", "-18:56", W - 60, y + 30, 13, "#FFF", "end")
    b += f'<rect x="{W - 190}" y="{y - 46}" width="130" height="32" rx="16" fill="{t["bg"]}" opacity=".85"/>'
    b += text("ui-bold", "Skip Intro", W - 125, y - 25, 13, t["text"], "middle")
    return svg(W, H, b, defs)

# ---------- Settings ----------
def settings(t, other):
    W, H = 393, 852
    defs = ""
    b = f'<rect width="{W}" height="{H}" fill="{t["bg"]}"/>' + status_bar(t, W)
    b += text("display", "Settings", 20, 104, 34, t["text"])
    def group(y, title, rows):
        out = text("label", title, 36, y, 12, t["muted"], tracking=2)
        hh = len(rows) * 52
        out += f'<rect x="20" y="{y + 10}" width="{W - 40}" height="{hh}" rx="14" fill="{t["surface"]}"/>'
        for i, (l, r) in enumerate(rows):
            yy = y + 10 + i * 52
            if i:
                out += f'<line x1="36" y1="{yy}" x2="{W - 20}" y2="{yy}" stroke="{t["bg"]}" stroke-width="1"/>'
            out += text("ui", l, 36, yy + 32, 16, t["text"])
            if r:
                out += text("ui", r, W - 54, yy + 32, 15, t["muted"], "end")
            out += icon_glyph("chevron", W - 38, yy + 26, 18, t["muted"])
        return out, y + 10 + hh + 40
    b_, y = group(140, "SERVER", [("Server", "home.example"), ("Manage your account", "")]); b += b_
    # appearance: theme cards
    b += text("label", "APPEARANCE", 36, y, 12, t["muted"], tracking=2)
    y += 12
    for i, th in enumerate([MCM, SUN]):
        x = 20 + i * 180
        sel = th["name"] == t["name"]
        b += f'<rect x="{x}" y="{y}" width="172" height="120" rx="14" fill="{th["bg"]}" stroke="{t["focus"] if sel else t["surface2"]}" stroke-width="{3 if sel else 1.5}"/>'
        # mini swatch scene
        b += f'<rect x="{x + 12}" y="{y + 12}" width="148" height="56" rx="8" fill="{th["surface"]}"/>'
        b += f'<rect x="{x + 22}" y="{y + 40}" width="52" height="18" rx="6" fill="{th["action"]}"/>'
        b += f'<circle cx="{x + 118}" cy="{y + 50}" r="7" fill="{th["gold"]}"/>'
        b += marquee_r(x + 80, y + 18, .17, rim=th["cream"], small=True)
        b += text("ui-medium", th["name"], x + 14, y + 96, 14, th["text"])
        if sel:
            b += f'<circle cx="{x + 152}" cy="{y + 20}" r="12" fill="{t["focus"]}"/>' + icon_glyph("check", x + 152, y + 20, 14, t["bg"])
    y += 160
    b += text("label", "APP ICON", 36, y, 12, t["muted"], tracking=2)
    y += 12
    for i, (p, lab) in enumerate([("assets/icons/ios-mid-century-small.svg", "Mid-Century"), ("assets/icons/ios-sunset-small.svg", "Sunset")]):
        x = 20 + i * 100
        defs += f'<clipPath id="ai{i}"><rect x="{x}" y="{y}" width="72" height="72" rx="16"/></clipPath>'
        b += f'<g clip-path="url(#ai{i})">{embed(p, x, y, 72, 72)}</g>'
        if (i == 0) == (t is MCM):
            b += f'<rect x="{x - 4}" y="{y - 4}" width="80" height="80" rx="19" fill="none" stroke="{t["focus"]}" stroke-width="2.5"/>'
        b += text("ui", lab, x + 36, y + 94, 12, t["muted"], "middle")
    b += text("ui", "The app icon is separate from the theme.", 20, y + 128, 13, t["muted"])
    b_, _ = group(y + 170, "PLAYBACK", [("Subtitles", "Off"), ("Streaming quality", "Auto")]); b += b_
    b += tab_bar(t, W, H, "Settings")
    return svg(W, H, b, defs)

# ---------- tvOS home with focus ----------
def tvos_home(t):
    W, H = 1920, 1080
    defs = (f'<linearGradient id="tvFade" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="{t["bg"]}"/>'
            f'<stop offset=".55" stop-color="{t["bg"]}" stop-opacity="0"/></linearGradient>'
            f'<linearGradient id="tvFadeV" x1="0" y1="0" x2="0" y2="1"><stop offset=".5" stop-color="{t["bg"]}" stop-opacity="0"/>'
            f'<stop offset="1" stop-color="{t["bg"]}"/></linearGradient>'
            '<filter id="lift" x="-20%" y="-20%" width="140%" height="160%"><feDropShadow dx="0" dy="24" stdDeviation="22" flood-color="#000" flood-opacity=".55"/></filter>')
    b = f'<rect width="{W}" height="{H}" fill="{t["bg"]}"/>'
    g, d = poster(0, 0, W, 720, 0, rx=0, title=False); b += g; defs += d
    defs += f'<linearGradient id="tvTop" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{t["bg"]}" stop-opacity=".85"/><stop offset="1" stop-color="{t["bg"]}" stop-opacity="0"/></linearGradient>'
    b += f'<rect width="{W}" height="720" fill="url(#tvFade)"/><rect width="{W}" height="720" fill="url(#tvFadeV)"/><rect width="{W}" height="200" fill="url(#tvTop)"/>'
    name = "wordmark-sunset" if t is SUN else "wordmark-dark"
    b += embed(logo_path(name, 64 * 754 / 245), 90, 60, h=64)
    # top tabs
    for i, lab in enumerate(["Home", "Live TV", "Library", "Search", "Settings"]):
        x = 760 + i * 170
        if i == 0:
            b += f'<rect x="{x - 70}" y="62" width="140" height="56" rx="28" fill="{t["cream"]}"/>'
            b += text("ui-bold", lab, x, 99, 26, t["bg"], "middle")
        else:
            b += text("ui-medium", lab, x, 99, 26, t["muted"], "middle")
    b += text("label", "NOW SHOWING", 90, 270, 24, t["gold"], tracking=5)
    b += text("display", "The Orchard Line", 90, 350, 80, t["text"])
    b += text("ui", "2024 · 2h 04m · Drama · 4K HDR", 90, 400, 26, t["muted"])
    b += button(t, 90, 440, 240, 76, "Play", True, "play", 28)
    b += button(t, 350, 440, 220, 76, "Details", False, None, 28)
    # shelf with focused card
    y = 650
    b += text("display-semi", "Continue Watching", 90, y, 36, t["text"])
    cw, ch, gap = 400, 225, 48
    for i in range(5):
        x = 90 + i * (cw + gap)
        if i == 1:
            continue
        g, d = poster(x, y + 30, cw, ch, i + 2, rx=16, title=False); b += g; defs += d
        b += text("ui-medium", POSTERS[(i + 2) % 8][0].title(), x, y + 30 + ch + 40, 24, t["muted"])
    # focused: scale 1.1, lift shadow, cream 5px outline, title brightens
    i = 1; x = 90 + i * (cw + gap); s = 1.1
    fx, fy, fw, fh = x - cw * (s - 1) / 2, y + 30 - ch * (s - 1) / 2, cw * s, ch * s
    b += f'<rect x="{fx}" y="{fy}" width="{fw}" height="{fh}" rx="18" fill="{t["bg"]}" filter="url(#lift)"/>'
    g, d = poster(fx, fy, fw, fh, 3, rx=18, title=False); b += g; defs += d
    b += f'<rect x="{fx - 7}" y="{fy - 7}" width="{fw + 14}" height="{fh + 14}" rx="24" fill="none" stroke="{t["focus"]}" stroke-width="5"/>'
    b += f'<rect x="{fx + 20}" y="{fy + fh - 26}" width="{fw - 40}" height="6" rx="3" fill="#000" opacity=".45"/>'
    b += f'<rect x="{fx + 20}" y="{fy + fh - 26}" width="{(fw - 40) * .4}" height="6" rx="3" fill="{t["progress"]}"/>'
    b += text("ui-bold", "Quiet Engine", fx, fy + fh + 44, 26, t["text"])
    # annotation
    b += text("ui", "Focused: 1.1× lift + parallax (system), cream 5 px outline, deeper shadow, title turns full-strength text.",
              90, 1040, 22, t["muted"])
    return svg(W, H, b, defs)

# ---------- motif sheet + empty/onboarding ----------
def motif_sheet():
    t = MCM
    W, H = 1600, 1000
    defs = (f'<linearGradient id="dusk" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{t["bg"]}"/>'
            f'<stop offset=".6" stop-color="{t["primary"]}"/><stop offset="1" stop-color="#E9774A"/></linearGradient>')
    b = f'<rect width="{W}" height="{H}" fill="{t["bg"]}"/>'
    b += text("display", "REELTINEE · UI MOTIFS", 60, 80, 44, t["text"], tracking=3)
    b += text("ui", "Decoration lives on onboarding, empty states, loading and promo surfaces. Never over film art or inside the player.",
              60, 116, 20, t["muted"])
    def card(x, y, w, h, title, note):
        return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="20" fill="{t["surface"]}"/>' +
                text("label", title, x + 28, y + 44, 20, t["gold"], tracking=3) +
                text("ui", note, x + 28, y + h - 26, 16, t["muted"]))
    # 1 marquee bulbs
    x, y = 60, 160
    b += card(x, y, 480, 360, "MARQUEE BULBS", "Bulb frame for \"Now showing\"; chase for loading.")
    b += f'<rect x="{x + 60}" y="{y + 90}" width="360" height="130" rx="10" fill="{t["cream"]}"/>'
    b += bulb_frame(x + 60, y + 90, 360, 130, 7, 30, t["gold"])
    b += text("display", "NOW SHOWING", x + 240, y + 172, 40, t["deep"], "middle", tracking=4)
    b += bulb_row(x + 120, x + 360, y + 275, 8, 30, t["gold"], lit={0, 3, 6})
    b += text("ui", "loading: every third bulb lit, steps 300 ms", x + 240, y + 305, 14, t["muted"], "middle")
    # 2 starburst + swoosh
    x = 560
    b += card(x, y, 480, 360, "STARBURST + SWOOSH", "One starburst per screen; swoosh underlines one title.")
    b += star(x + 130, y + 170, 70, t["gold"]) + star(x + 220, y + 120, 26, t["gold"]) + star(x + 210, y + 230, 16, t["cream"])
    b += text("display", "Tonight", x + 280, y + 200, 56, t["text"])
    b += swoosh(x + 270, y + 230, x + 450, y + 222, 12, 10, t["brand"])
    # 3 ticket
    x = 1060
    b += card(x, y, 480, 360, "TICKET STUB", "Pairing codes, invites, \"Admit one\" moments.")
    b += ticket(x + 50, y + 90, 380, 170, t["cream"], perf=t["deep"])
    b += text("label", "ADMIT ONE · PAIR THIS DEVICE", x + 80, y + 132, 16, t["deep"], tracking=2)
    b += text("display", "K7Q-4ZP", x + 80, y + 205, 60, t["deep"], tracking=4)
    b += marquee_r(x + 340, y + 135, .32, small=True)
    b += text("ui", "Code set in Barlow Condensed Bold", x + 80, y + 240, 13, t["deep"])
    # 4 drive-in empty state
    x, y = 60, 550
    b += card(x, y, 980, 400, "DRIVE-IN SCENERY · EMPTY STATE", "Empty library, no server yet, offline. One line of copy, one action.")
    b += f'<clipPath id="di"><rect x="{x + 28}" y="{y + 70}" width="924" height="250" rx="14"/></clipPath>'
    b += f'<g clip-path="url(#di)"><rect x="{x + 28}" y="{y + 70}" width="924" height="250" fill="url(#dusk)"/>{drive_in(x + 28, y + 70, 924, 250, t)}</g>'
    b += text("display", "Nothing playing yet", x + 28 + 924 * .36, y + 70 + 250 * .38, 30, t["deep"], "middle")
    b += text("ui", "Add a server to fill the lot.", x + 28 + 924 * .36, y + 70 + 250 * .38 + 26, 15, t["deep"], "middle")
    # 5 type + tokens
    x = 1060
    b += card(x, y, 480, 400, "TYPE + COLOR", "Barlow Condensed (OFL) · DM Sans (OFL) · Lobster Two in logo only")
    b += text("display", "Barlow Condensed", x + 28, y + 110, 44, t["text"])
    b += text("ui", "DM Sans for everything you read", x + 28, y + 150, 22, t["text"])
    for i, (th, ys) in enumerate([(MCM, y + 190), (SUN, y + 280)]):
        b += text("ui-medium", th["name"], x + 28, ys, 15, t["muted"])
        for j, k in enumerate(["bg", "surface", "action", "accentText", "gold", "cream"]):
            b += f'<rect x="{x + 28 + j * 70}" y="{ys + 12}" width="60" height="44" rx="8" fill="{th[k]}" stroke="#000" stroke-opacity=".2"/>'
    return svg(W, H, b, defs)

def onboarding(t):
    W, H = 393, 852
    defs = (f'<linearGradient id="obsky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{t["bg"]}"/>'
            f'<stop offset=".6" stop-color="{t["primary"]}"/><stop offset="1" stop-color="#E9774A"/></linearGradient>')
    b = f'<rect width="{W}" height="{H}" fill="{t["bg"]}"/>'
    defs += '<clipPath id="obc"><rect width="393" height="430"/></clipPath>'
    b += f'<g clip-path="url(#obc)"><rect width="{W}" height="430" fill="url(#obsky)"/>' + drive_in(0, 180, W, 250, t) + '</g>'
    b += star(320, 110, 34, t["gold"]) + star(270, 70, 12, t["gold"])
    b += status_bar(t, W)
    b += embed(logo_path("wordmark-dark", 313), 40, 470, w=313)
    b += text("label", "EVERY DAY'S A MATINEE.", W / 2, 600, 16, t["cream"], "middle", tracking=4)
    b += text("ui", "Connect to your Reeltinee server to start.", W / 2, 650, 15, t["muted"], "middle")
    b += button(t, 24, 690, W - 48, 54, "Find my server", True)
    b += button(t, 24, 756, W - 48, 54, "Enter an address", False)
    return svg(W, H, b, defs)

if __name__ == "__main__":
    write("mockups/screens/iphone-home-mid-century.svg", iphone_home(MCM))
    write("mockups/screens/iphone-home-sunset.svg", iphone_home(SUN))
    write("mockups/screens/iphone-player.svg", player(MCM))
    write("mockups/screens/iphone-settings.svg", settings(MCM, SUN))
    write("mockups/screens/iphone-onboarding.svg", onboarding(MCM))
    write("mockups/screens/tvos-home-focus-mid-century.svg", tvos_home(MCM))
    write("mockups/screens/tvos-home-focus-sunset.svg", tvos_home(SUN))
    write("mockups/motifs.svg", motif_sheet())
    print("ok")
