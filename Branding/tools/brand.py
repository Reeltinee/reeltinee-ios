"""Shared drawing helpers for the Reeltinee brand build.

The marquee R geometry is the ChatGPT kit's (Branding/kit/logos/marquee-r.svg), reused as-is.
Text in mockups is converted to outlines, so the SVGs need no installed fonts.
Fonts (download with tools/fetch-fonts.sh, never committed):
  Barlow Condensed  OFL 1.1   display and labels
  DM Sans           OFL 1.1   interface and body
  Lobster Two       OFL 1.1   logo script only (already outlined in the kit's wordmark)
"""
import math, os, re
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONTS = os.environ.get("REELTINEE_FONTS", "/var/tmp/brandfonts")

# ---------- tokens (source of truth is tokens/reeltinee.json; mirrored here) ----------
MCM = dict(
    name="Mid-Century Modern",
    primary="#0E7C7B", brand="#D94A3A", cream="#F7E9DB", deep="#15484A",
    bg="#102B2D", surface="#15484A", surface2="#1D5A5C", text="#F7E9DB", muted="#B6D1CE",
    action="#E9705C", actionText="#102B2D", accentText="#F49A85", focus="#F7E9DB",
    gold="#F6B347", progress="#F49A85",
)
SUN = dict(
    name="Sunset Matinee",
    primary="#C54E30", brand="#D94A3A", cream="#F6E8D6", deep="#5A2A6C",
    bg="#201521", surface="#36243D", surface2="#4A3152", text="#F6E8D6", muted="#D5BCCF",
    action="#F6B347", actionText="#201521", accentText="#F6B347", focus="#F6E8D6",
    gold="#F6B347", progress="#F6B347",
)

R_PATH = ("M52 20 H142 C192 20 214 48 205 84 C200 108 183 125 159 135 L207 205 H150 L109 143 H91 "
          "L74 205 H22 L66 62 H39 Z M105 61 L93 105 H129 C146 105 157 96 160 82 C163 69 154 61 138 61 Z")
R_BULBS = [(65, 41), (94, 41), (123, 41), (151, 42), (177, 55), (183, 80), (169, 105), (144, 122),
           (111, 123), (76, 83), (68, 111), (59, 141), (50, 171), (42, 190), (139, 152), (155, 175),
           (170, 191)]
# Small-size set: fewer, larger bulbs on the same strokes
R_BULBS_SMALL = [(80, 41), (137, 41), (180, 68), (156, 116), (72, 98), (56, 155), (42, 190), (165, 185)]


def marquee_r(x, y, scale, face="#D94A3A", rim="#F7E9DB", bulb="#F7E9DB", rim_w=7,
              small=False, bulbs=True, shadow=None, shadow_off=(0, 0)):
    """Kit R in its 240 box placed at (x, y) with scale."""
    g = f'<g transform="translate({x} {y}) scale({scale})">'
    if shadow:
        g += (f'<path d="{R_PATH}" transform="translate({shadow_off[0]} {shadow_off[1]})" fill="{shadow}" '
              f'fill-rule="evenodd" stroke="{shadow}" stroke-width="{rim_w}" stroke-linejoin="round"/>')
    g += (f'<path d="{R_PATH}" fill="{face}" fill-rule="evenodd" stroke="{rim}" '
          f'stroke-width="{rim_w}" stroke-linejoin="round"/>')
    if bulbs:
        pts, r = (R_BULBS_SMALL, 10.5) if small else (R_BULBS, 6.5)
        g += "".join(f'<circle cx="{a}" cy="{b}" r="{r}" fill="{bulb}"/>' for a, b in pts)
    return g + "</g>"


def star(cx, cy, r, color="#F6B347"):
    """Kit's eight-ray sparkle: four long rays, four short diagonals."""
    pts = []
    for i in range(16):
        a = math.radians(i * 22.5)
        if i % 4 == 0:
            rr = r
        elif i % 2 == 0:
            rr = r * 0.47
        else:
            rr = r * 0.09
        pts.append(f"{cx + rr * math.sin(a):.2f},{cy - rr * math.cos(a):.2f}")
    return f'<polygon points="{" ".join(pts)}" fill="{color}"/>'


def swoosh(x1, y1, x2, y2, lift, thick, color="#D94A3A"):
    mx = (x1 + x2) / 2
    return (f'<path d="M{x1} {y1} Q{mx} {min(y1, y2) - lift} {x2} {y2} L{x2 - thick * 1.8} {y2 + thick * .8} '
            f'Q{mx} {min(y1, y2) - lift + thick * 1.2} {x1} {y1 + thick} Z" fill="{color}"/>')


def bulb_row(x1, x2, y, r, gap, color, lit=None):
    """Horizontal line of marquee bulbs. lit: optional set of indexes drawn brighter."""
    n = int((x2 - x1) // gap) + 1
    off = (x2 - x1 - (n - 1) * gap) / 2
    out = ""
    for i in range(n):
        op = 1 if (lit is None or i in lit) else .35
        out += f'<circle cx="{x1 + off + i * gap:.1f}" cy="{y:.1f}" r="{r}" fill="{color}" opacity="{op}"/>'
    return out


def bulb_frame(x, y, w, h, r, gap, color):
    out = bulb_row(x, x + w, y, r, gap, color) + bulb_row(x, x + w, y + h, r, gap, color)
    n = int(h // gap)
    for i in range(1, n):
        yy = y + i * h / n
        out += f'<circle cx="{x}" cy="{yy:.1f}" r="{r}" fill="{color}"/><circle cx="{x + w}" cy="{yy:.1f}" r="{r}" fill="{color}"/>'
    return out


def ticket(x, y, w, h, fill, notch=None, perf=None):
    """Ticket stub: rounded rect with semicircle notches on both short sides and a perforation line."""
    n = notch or h * 0.16
    rr = 6
    d = (f"M{x + rr} {y} H{x + w - rr} Q{x + w} {y} {x + w} {y + rr} V{y + h / 2 - n} "
         f"A{n} {n} 0 0 0 {x + w} {y + h / 2 + n} V{y + h - rr} Q{x + w} {y + h} {x + w - rr} {y + h} "
         f"H{x + rr} Q{x} {y + h} {x} {y + h - rr} V{y + h / 2 + n} A{n} {n} 0 0 0 {x} {y + h / 2 - n} "
         f"V{y + rr} Q{x} {y} {x + rr} {y} Z")
    out = f'<path d="{d}" fill="{fill}"/>'
    if perf:
        px = x + w * 0.72
        out += f'<line x1="{px}" y1="{y + 8}" x2="{px}" y2="{y + h - 8}" stroke="{perf}" stroke-width="2" stroke-dasharray="2 6" stroke-linecap="round"/>'
    return out


def drive_in(x, y, w, h, t, sun=True):
    """Drive-in scenery band: sky gradient id must exist; sun, screen, tree line, cars."""
    out = ""
    if sun:
        out += f'<circle cx="{x + w * .72}" cy="{y + h * .78}" r="{h * .28}" fill="{t["gold"]}" opacity=".95"/>'
    sx, sw, sh = x + w * .18, w * .36, h * .42
    out += f'<rect x="{sx}" y="{y + h * .22}" width="{sw}" height="{sh}" rx="4" fill="{t["cream"]}" opacity=".92"/>'
    out += f'<rect x="{sx + sw * .47}" y="{y + h * .22 + sh}" width="{sw * .06}" height="{h * .2}" fill="{t["deep"]}"/>'
    # tree line
    tl = f"M{x} {y + h * .82}"
    for i in range(13):
        xx = x + (i + .5) * w / 12
        tl += f" Q{xx - w / 48} {y + h * (.72 if i % 2 else .76)} {xx} {y + h * .8}"
    tl += f" L{x + w} {y + h} L{x} {y + h} Z"
    out += f'<path d="{tl}" fill="{t["deep"]}"/>'
    # car silhouettes
    for i, cx in enumerate([.1, .32, .55, .8]):
        cxp = x + w * cx
        cy = y + h * .93
        out += (f'<path d="M{cxp - 40} {cy} q4 -14 18 -16 l10 -10 h26 l12 10 q14 2 14 16 z" '
                f'fill="{t["bg"]}"/>')
    return out


# ---------- text to outlines ----------
_f, _k = {}, {}

def _font(name):
    if name not in _f:
        _f[name] = TTFont(os.path.join(FONTS, name))
    return _f[name]

def _kerns(name):
    if name in _k:
        return _k[name]
    f = _font(name); pairs = {}
    if "GPOS" in f:
        for lk in f["GPOS"].table.LookupList.Lookup:
            if lk.LookupType != 2:
                continue
            for st in lk.SubTable:
                if getattr(st, "Format", 0) == 1:
                    cov = st.Coverage.glyphs
                    for i, ps in enumerate(st.PairSet):
                        for pv in ps.PairValueRecord:
                            v = getattr(pv.Value1, "XAdvance", 0) or 0
                            pairs.setdefault((cov[i], pv.SecondGlyph), v)
                elif getattr(st, "Format", 0) == 2:
                    c1 = st.ClassDef1.classDefs; c2 = st.ClassDef2.classDefs
                    for g1 in st.Coverage.glyphs:
                        rec = st.Class1Record[c1.get(g1, 0)]
                        for g2, k2 in c2.items():
                            v = getattr(rec.Class2Record[k2].Value1, "XAdvance", 0) or 0
                            if v:
                                pairs.setdefault((g1, g2), v)
    _k[name] = pairs
    return pairs

FONT_FILES = {
    "display": "BarlowCondensed-Bold.ttf", "display-semi": "BarlowCondensed-SemiBold.ttf",
    "label": "BarlowCondensed-Medium.ttf",
    "ui": "DMSans-Regular.ttf", "ui-medium": "DMSans-Medium.ttf", "ui-bold": "DMSans-Bold.ttf",
    "script": "LobsterTwo-Bold.ttf",
}

def text_width(style, s, size, tracking=0):
    name = FONT_FILES[style]; f = _font(name); cmap = f.getBestCmap(); hm = f["hmtx"]; kp = _kerns(name)
    sc = size / f["head"].unitsPerEm
    gl = [cmap.get(ord(c), cmap[ord("?")]) for c in s]
    w = sum(hm[g][0] * sc + tracking for g in gl) - tracking
    w += sum(kp.get((a, b), 0) * sc for a, b in zip(gl, gl[1:]))
    return w

def text(style, s, x, y, size, fill, anchor="start", tracking=0, opacity=1):
    name = FONT_FILES[style]; f = _font(name); cmap = f.getBestCmap(); hm = f["hmtx"]; kp = _kerns(name)
    gs = f.getGlyphSet(); sc = size / f["head"].unitsPerEm
    if anchor != "start":
        w = text_width(style, s, size, tracking)
        x -= w / 2 if anchor == "middle" else w
    gl = [cmap.get(ord(c), cmap[ord("?")]) for c in s]
    pen = SVGPathPen(gs); cx = 0
    for i, g in enumerate(gl):
        gs[g].draw(TransformPen(pen, (sc, 0, 0, -sc, x + cx, y)))
        cx += hm[g][0] * sc + tracking
        if i + 1 < len(gl):
            cx += kp.get((g, gl[i + 1]), 0) * sc
    op = f' opacity="{opacity}"' if opacity != 1 else ""
    return f'<path d="{pen.getCommands()}" fill="{fill}"{op}/>'


# ---------- files ----------
def embed(path, x, y, w=None, h=None):
    """Inline another SVG file (e.g. the kit wordmark) at x,y scaled to width w or height h."""
    src = open(os.path.join(ROOT, path)).read()
    vb = re.search(r'viewBox="([^"]+)"', src).group(1)
    _, _, vw, vh = map(float, vb.split())
    if w is None:
        w = h * vw / vh
    if h is None:
        h = w * vh / vw
    inner = re.sub(r"^<svg[^>]*>|</svg>\s*$", "", src.strip())
    return f'<svg x="{x}" y="{y}" width="{w}" height="{h}" viewBox="{vb}">{inner}</svg>'

def svg(w, h, body, defs=""):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}">'
            f'<defs>{defs}</defs>{body}</svg>')

def write(rel, content):
    p = os.path.join(ROOT, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w") as fh:
        fh.write(content)
    return p
