#!/usr/bin/env python3
"""Build the corrected Reeltinee icon set and the kit-fix review boards.

Outputs:
  assets/icons/*.svg      iOS 1024 masters (opaque, square; the OS masks the corners)
  assets/tvos/<theme>/    back/middle/front layers, 1280x768 master
  mockups/fixes/*.svg     before/after boards for the owner's review
Run tools/render.sh afterwards for PNGs.
"""
import sys, os
sys.path.insert(0, os.path.dirname(__file__))
from brand import *

from build_marquee_board import marquee_board
from check_marquee import check

# ---------- iOS icons ----------
def mcm_icon(small=False):
    t = MCM
    b = f'<rect width="1024" height="1024" fill="{t["deep"]}"/><path d="M0 0 H1024 V245.76 L0 798.72Z" fill="{t["primary"]}"/>'
    if small:
        # bigger R, thicker rim, larger bulbs, no sparkle
        b += marquee_r(88, 70, 3.7, small=True)
    else:
        b += marquee_r(166, 130, 3) + star(850, 170, 64, t["gold"])
    return svg(1024, 1024, b)

def sunset_icon(small=False):
    t = SUN
    defs = ('<linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">'
            '<stop offset="0" stop-color="#2A1530"/><stop offset=".42" stop-color="#5A2A6C"/>'
            '<stop offset=".68" stop-color="#C54E30"/><stop offset=".82" stop-color="#F6B347"/></linearGradient>')
    b = '<rect width="1024" height="1024" fill="url(#sky)"/>'
    b += f'<circle cx="512" cy="790" r="250" fill="#FBD27A"/>'
    b += '<path d="M0 737.28 L286.72 600 563.2 716.8 798.72 630 1024 727.04 V1024 H0Z" fill="#36243D"/>'
    b += '<path d="M0 860 C260 820 420 900 640 870 C820 845 920 840 1024 860 V1024 H0Z" fill="#201521"/>'
    if small:
        b += marquee_r(88, 70, 3.7, rim="#F6E8D6", small=True)
    else:
        b += marquee_r(166, 130, 3, rim="#F6E8D6") + star(850, 170, 64, "#F6E8D6")
    return svg(1024, 1024, b, defs)

# ---------- tvOS layers (1280x768) ----------
def tv_layers(t, sunset=False):
    W, H = 1280, 768
    if sunset:
        stops = ('<stop offset="0" stop-color="#2A1530"/><stop offset=".45" stop-color="#5A2A6C"/>'
                 '<stop offset=".72" stop-color="#C54E30"/><stop offset=".86" stop-color="#F6B347"/>')
    else:
        stops = (f'<stop offset="0" stop-color="{t["bg"]}"/><stop offset=".5" stop-color="{t["primary"]}"/>'
                 '<stop offset=".8" stop-color="#E9774A"/><stop offset=".9" stop-color="#F6B347"/>')
    defs = f'<linearGradient id="tvsky" x1="0" y1="0" x2="0" y2="1">{stops}</linearGradient>'
    back = f'<rect width="{W}" height="{H}" fill="url(#tvsky)"/>'
    back += f'<circle cx="960" cy="640" r="170" fill="{t["gold"]}"/>'
    back += f'<rect x="90" y="340" width="250" height="150" rx="6" fill="{t["cream"]}" opacity=".85"/>'
    back += f'<rect x="205" y="490" width="20" height="120" fill="{t["deep"]}"/>'
    tl = "M0 620"
    for i in range(17):
        xx = (i + .5) * W / 16
        tl += f" Q{xx - 20} {590 if i % 2 else 575} {xx} {612}"
    back += f'<path d="{tl} L{W} {H} L0 {H} Z" fill="{t["deep"]}"/>'
    back += f'<rect y="690" width="{W}" height="78" fill="{t["bg"]}"/>'
    star_c = t["gold"] if not sunset else t["cream"]
    mid = star(1010, 165, 95, star_c) + star(1120, 290, 38, star_c) + star(220, 150, 30, star_c)
    mid += swoosh(300, 660, 1000, 640, 30, 22, t["brand"] if not sunset else t["gold"])
    front = marquee_r(352, 96, 2.5, rim=t["cream"])
    return defs, back, mid, front

def write_tv(theme, t, sunset=False):
    defs, back, mid, front = tv_layers(t, sunset)
    write(f"assets/tvos/{theme}/back.svg", svg(1280, 768, back, defs))
    write(f"assets/tvos/{theme}/middle.svg", svg(1280, 768, mid))
    write(f"assets/tvos/{theme}/front.svg", svg(1280, 768, front))
    write(f"assets/tvos/{theme}/composite.svg", svg(1280, 768, back + mid + front, defs))
    return defs, back, mid, front

# ---------- review boards ----------
BOARD_BG = "#1A1A1A"

def squircle_clip(i, x, y, s):
    return f'<clipPath id="sq{i}"><rect x="{x}" y="{y}" width="{s}" height="{s}" rx="{s * .2237}"/></clipPath>'

def icon_tile(i, path_or_svg, x, y, s, inline=False):
    """Render an icon file masked like iOS at (x,y) size s."""
    content = embed(path_or_svg, x, y, s, s)
    return f'<g clip-path="url(#sq{i})">{content}</g>', squircle_clip(i, x, y, s)

def label(s, x, y, size=26, fill="#EEE", anchor="middle", style="label", tracking=2):
    return text(style, s, x, y, size, fill, anchor=anchor, tracking=tracking)

def board_sunset():
    W, H = 1100, 620
    b = f'<rect width="{W}" height="{H}" fill="{BOARD_BG}"/>'
    b += label("FIX 1 · SUNSET ICON SKY", 60, 70, 34, "#FFF", "start", "display", 3)
    defs = ""
    for i, (p, cap, x) in enumerate([("kit/icons/app-sunset.svg", "BEFORE: kit (R top half on same coral)", 100),
                                     ("assets/icons/ios-sunset.svg", "AFTER: plum-to-amber sky, sun behind the R", 600)]):
        g, d = icon_tile(i, p, x, 120, 400); b += g; defs += d
        b += label(cap, x + 200, 570, 22, "#CCC", tracking=1)
    return svg(W, H, b, defs)

def board_small():
    W, H = 1500, 760
    defs = '<linearGradient id="wall" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#3B4A6B"/><stop offset="1" stop-color="#6B4A5A"/></linearGradient>'
    b = f'<rect width="{W}" height="{H}" fill="{BOARD_BG}"/>'
    b += label("FIX 4 · SMALL-SIZE ICON", 60, 70, 34, "#FFF", "start", "display", 3)
    rows = [("BEFORE: kit icons scaled down",
             "kit/icons/app-mid-century.svg", "kit/icons/app-mid-century.svg", "kit/icons/app-sunset.svg"),
            ("AFTER: full icon above 87 px; small variant (bigger R, larger bulbs, no sparkle) at 87 px and below",
             "assets/icons/ios-mid-century.svg", "assets/icons/ios-mid-century-small.svg", "assets/icons/ios-sunset-small.svg")]
    i = 0
    for row, (title, big, small, sun) in enumerate(rows):
        y0 = 110 + row * 320
        b += f'<rect x="40" y="{y0}" width="{W - 80}" height="290" rx="18" fill="url(#wall)"/>'
        b += label(title, 70, y0 + 40, 24, "#FFF", "start", tracking=1)
        x = 80
        for s, src in [(180, big), (120, big), (87, small), (60, small), (40, small), (29, small),
                       (87, sun), (60, sun), (40, sun), (29, sun)]:
            g, d = icon_tile(i, src, x, y0 + 70, s); b += g; defs += d; i += 1
            b += label(f"{s}", x + s / 2, y0 + 275, 20, "#FFF")
            x += s + (90 if (s == 29 and src != sun) else 40)
    return svg(W, H, b, defs)

def board_buttons():
    W, H = 1300, 640
    t = MCM
    b = f'<rect width="{W}" height="{H}" fill="{BOARD_BG}"/>'
    b += label("FIX 3 · BUTTON CONTRAST (WCAG AA NEEDS 4.5:1 FOR BUTTON TEXT)", 60, 70, 34, "#FFF", "start", "display", 3)
    opts = [("BEFORE: kit", t["brand"], t["bg"], "3.6 : 1  fails AA"),
            ("A: marquee red + cream", "#B23A2C", t["cream"], "5.0 : 1  passes"),
            ("B: light coral + dark", "#E9705C", t["bg"], "4.9 : 1  passes")]
    for i, (name, bg, fg, ratio) in enumerate(opts):
        x = 60 + i * 410
        b += f'<rect x="{x}" y="110" width="380" height="480" rx="24" fill="{t["bg"]}"/>'
        b += label(name.upper(), x + 30, 160, 24, t["cream"], "start", tracking=2)
        b += f'<rect x="{x + 30}" y="200" width="200" height="56" rx="14" fill="{bg}"/>'
        b += f'<polygon points="{x + 62},{214} {x + 62},{242} {x + 86},{228}" fill="{fg}"/>'
        b += text("ui-bold", "Play", x + 100, 238, 24, fg)
        b += f'<rect x="{x + 245}" y="200" width="105" height="56" rx="14" fill="none" stroke="{t["cream"]}" stroke-width="2"/>'
        b += text("ui-medium", "Details", x + 297, 236, 20, t["cream"], "middle")
        # chips
        b += f'<rect x="{x + 30}" y="290" width="120" height="44" rx="22" fill="{bg}"/>'
        b += text("ui-medium", "Home", x + 90, 319, 19, fg, "middle")
        b += text("ui-medium", "Movies", x + 200, 319, 19, t["muted"], "middle")
        b += text("ui-medium", "TV", x + 285, 319, 19, t["muted"], "middle")
        # progress + text
        b += f'<rect x="{x + 30}" y="380" width="320" height="6" rx="3" fill="{t["surface2"]}"/>'
        b += f'<rect x="{x + 30}" y="380" width="190" height="6" rx="3" fill="{bg}"/>'
        b += text("display", ratio, x + 30, 470, 40, t["cream"])
        b += text("ui", "button label on fill", x + 30, 505, 18, t["muted"])
    b += text("ui", "The logo keeps brand coral #D94A3A. Only filled controls change.", 60, 625, 20, "#BBB")
    return svg(W, H, b)

def board_tv(after_layers):
    W, H = 1500, 1080
    defs_a, back, mid, front = after_layers
    b = f'<rect width="{W}" height="{H}" fill="{BOARD_BG}"/>'
    b += label("FIX 2 · APPLE TV LAYERS", 60, 70, 34, "#FFF", "start", "display", 3)
    # before composite
    kb = embed("kit/tvos/mid-century-back.svg", 60, 140, 640, 384)
    km = embed("kit/tvos/mid-century-middle.svg", 60, 140, 640, 384)
    kf = embed("kit/tvos/mid-century-front.svg", 60, 140, 640, 384)
    clip = ('<clipPath id="tv1"><rect x="60" y="140" width="640" height="384" rx="20"/></clipPath>'
            '<clipPath id="tv2"><rect x="800" y="140" width="640" height="384" rx="20"/></clipPath>')
    b += f'<g clip-path="url(#tv1)">{kb}{km}{kf}</g>'
    b += label("BEFORE: back = diagonal, middle = R, front = sparkle", 380, 560, 22, "#CCC", tracking=1)
    after = f'<svg x="800" y="140" width="640" height="384" viewBox="0 0 1280 768">{back}{mid}{front}</svg>'
    b += f'<g clip-path="url(#tv2)">{after}</g>'
    b += label("AFTER: back = drive-in dusk, middle = sparkles + swoosh, front = R", 1120, 560, 22, "#CCC", tracking=1)
    # exploded view
    b += label("AFTER, EXPLODED (parallax order)", 60, 640, 26, "#FFF", "start", tracking=2)
    for i, (layer, name) in enumerate([(back, "BACK"), (mid, "MIDDLE"), (front, "FRONT")]):
        x, y = 120 + i * 300, 680 + i * 30
        b += f'<rect x="{x - 2}" y="{y - 2}" width="404" height="244" rx="14" fill="#2A2A2A" fill-opacity=".85" stroke="#666" stroke-width="2"/>'
        b += f'<clipPath id="ex{i}"><rect x="{x}" y="{y}" width="400" height="240"/></clipPath>'
        b += f'<g clip-path="url(#ex{i})"><svg x="{x}" y="{y}" width="400" height="240" viewBox="0 0 1280 768">{layer}</svg></g>'
        b += label(name, x + 200, y + 280 - i * 0, 20, "#CCC")
    b += text("ui", "Exports: 400×240 and 800×480 (App Icon), 1280×768 (App Store); all three layers for each.", 60, 1050, 18, "#BBB")
    return svg(W, H, b, defs_a)

def write_logos():
    for name in ("marquee-r", "marquee-r-mono", "wordmark-dark", "wordmark-light", "wordmark-sunset"):
        with open(os.path.join(ROOT, "kit", "logos", f"{name}.svg")) as file:
            source = file.read()
        # The first path and consecutive circles are exactly the R. Keep the
        # enclosing placement, script, swoosh and starburst byte for byte.
        mark = re.search(r'(<path [^>]+/>)(?:<circle [^>]+/>)*', source)
        ink = dict(re.findall(r'([\w-]+)="([^"]+)"', mark[1]))
        bulb = re.search(r'<circle [^>]*fill="([^"]+)"', mark.group())
        mono = name.endswith("-mono")
        for small in ((False,) if mono else (False, True)):
            drawn = marquee_r(0, 0, 1, face=ink["fill"], rim=ink["stroke"],
                              bulb=bulb[1] if bulb else None, small=small, bulbs=not mono)
            body = drawn[drawn.index(">") + 1:-len("</g>")]
            suffix = "-small" if small else ""
            write(f"assets/logos/{name}{suffix}.svg", source[:mark.start()] + body + source[mark.end():])


if __name__ == "__main__":
    if not all([check(False), check(True)]):
        sys.exit(1)
    write_logos()
    write("assets/icons/ios-mid-century.svg", mcm_icon())
    write("assets/icons/ios-mid-century-small.svg", mcm_icon(small=True))
    write("assets/icons/ios-sunset.svg", sunset_icon())
    write("assets/icons/ios-sunset-small.svg", sunset_icon(small=True))
    mcm = write_tv("mid-century", MCM)
    write_tv("sunset", SUN, sunset=True)
    write("mockups/fixes/1-sunset-icon.svg", board_sunset())
    write("mockups/fixes/2-tvos-layers.svg", board_tv(mcm))
    write("mockups/fixes/3-button-contrast.svg", board_buttons())
    write("mockups/fixes/4-small-icon.svg", board_small())
    write("mockups/fixes/5-marquee-bulbs.svg", marquee_board())
    print("ok")
