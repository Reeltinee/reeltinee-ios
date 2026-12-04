#!/usr/bin/env python3
"""Build the apps' asset catalogs (Support/iOS and Support/tvOS) from Branding/.

Writes:
  assets/tvos/topshelf-{standard,wide}.svg   Top Shelf art: the back layer's drive-in at dusk,
                                             widened, with the wordmark on the left
  Support/iOS/Assets.xcassets                AppIcon (Mid-Century) and AppIconSunset (alternate),
                                             every iPhone and iPad size, the small variant at 87 px and
                                             below; icon previews for Settings
  Support/tvOS/Assets.xcassets               App Icon & Top Shelf Image (layered icon from
                                             assets/tvos/mid-century, Top Shelf images)
  both catalogs                              Wordmark, WordmarkSunset, MarqueeR

Needs rsvg-convert and fontTools (brand.py imports it). Run from anywhere:
    python3 Branding/tools/build_app_assets.py
"""
import json, os, re, shutil, subprocess, sys
from pathlib import Path

from fontTools.pens.recordingPen import RecordingPen
from fontTools.svgLib.path import parse_path
sys.path.insert(0, os.path.dirname(__file__))
from brand import MCM, ROOT, embed, logo_path, svg, write
from marquee import R_PATH, SMALL_MAX_PX, bulb_centres, bulb_style

REPO = os.path.dirname(ROOT)
IOS = os.path.join(REPO, "Support", "iOS", "Assets.xcassets")
TV = os.path.join(REPO, "Support", "tvOS", "Assets.xcassets")
INFO = {"author": "xcode", "version": 1}


def render(src, out, w, h=None):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    args = ["rsvg-convert", "-w", str(w)] + (["-h", str(h)] if h else []) + [src, "-o", out]
    subprocess.run(args, check=True)


def flatten(path, color):
    """App icons and the tvOS back layer must be opaque."""
    subprocess.run(["magick", path, "-background", color, "-alpha", "remove", "-alpha", "off", path], check=True)


def contents(folder, data):
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "Contents.json"), "w") as fh:
        json.dump({**data, "info": INFO}, fh, indent=2)
        fh.write("\n")


def fresh(folder):
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder)


# ---------- Top Shelf ----------
def top_shelf(w, h=720):
    """The back layer's scene laid out across a wide banner, the wordmark on the left third."""
    t = MCM
    defs = ('<linearGradient id="tssky" x1="0" y1="0" x2="0" y2="1">'
            f'<stop offset="0" stop-color="{t["bg"]}"/><stop offset=".5" stop-color="{t["primary"]}"/>'
            '<stop offset=".8" stop-color="#E9774A"/><stop offset=".9" stop-color="#F6B347"/></linearGradient>'
            f'<linearGradient id="tsscrim" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="{t["bg"]}" stop-opacity=".85"/>'
            f'<stop offset=".42" stop-color="{t["bg"]}" stop-opacity=".55"/><stop offset=".62" stop-color="{t["bg"]}" stop-opacity="0"/></linearGradient>')
    b = f'<rect width="{w}" height="{h}" fill="url(#tssky)"/>'
    b += f'<circle cx="{w * .8:.0f}" cy="{h * .83:.0f}" r="{h * .25:.0f}" fill="{t["gold"]}"/>'
    sx, sw, sh = w * .56, h * .46, h * .28
    b += f'<rect x="{sx:.0f}" y="{h * .44:.0f}" width="{sw:.0f}" height="{sh:.0f}" rx="8" fill="{t["cream"]}" opacity=".85"/>'
    b += f'<rect x="{sx + sw / 2 - 10:.0f}" y="{h * .44 + sh:.0f}" width="20" height="{h * .16:.0f}" fill="{t["deep"]}"/>'
    tl, step = f"M0 {h * .81:.1f}", 80
    for i in range(int(w / step) + 2):
        x = i * step
        tl += f" Q{x + 20} {h * (.75 if i % 2 else .78):.1f} {x + 40} {h * .8:.1f} Q{x + 60} {h * .77:.1f} {x + 80} {h * .8:.1f}"
    b += f'<path d="{tl} L{w} {h} L0 {h} Z" fill="{t["deep"]}"/>'
    b += f'<rect y="{h * .93:.0f}" width="{w}" height="{h * .07 + 1:.0f}" fill="{t["bg"]}"/>'
    for cx in (.08, .3, .5, .7, .92):
        x, y = w * cx, h * .935
        b += f'<path d="M{x - 60:.0f} {y:.0f} q6 -21 27 -24 l15 -15 h39 l18 15 q21 3 21 24 z" fill="{t["bg"]}"/>'
    b += f'<rect width="{w}" height="{h}" fill="url(#tsscrim)"/>'
    b += embed(logo_path("wordmark-dark", 240 * 754 / 245), 150, h * .5 - 120, h=240)
    return svg(w, h, b, defs)


# ---------- catalogs ----------
IPHONE = [("20x20", "2x", 40), ("20x20", "3x", 60), ("29x29", "2x", 58), ("29x29", "3x", 87),
          ("40x40", "2x", 80), ("40x40", "3x", 120), ("60x60", "2x", 120), ("60x60", "3x", 180)]
IPAD = [("20x20", "1x", 20), ("20x20", "2x", 40), ("29x29", "1x", 29), ("29x29", "2x", 58),
        ("40x40", "1x", 40), ("40x40", "2x", 80), ("76x76", "1x", 76), ("76x76", "2x", 152),
        ("83.5x83.5", "2x", 167)]


def ios_icon(name, theme):
    folder = os.path.join(IOS, f"{name}.appiconset")
    fresh(folder)
    full = os.path.join(ROOT, "assets", "icons", f"ios-{theme}.svg")
    small = os.path.join(ROOT, "assets", "icons", f"ios-{theme}-small.svg")
    images, done = [], set()
    for idiom, size, scale, px in [("iphone", *e) for e in IPHONE] + [("ipad", *e) for e in IPAD]:
        src = small if px <= SMALL_MAX_PX else full
        fn = f"{name}-{px}.png"
        if fn not in done:
            render(src, os.path.join(folder, fn), px)
            flatten(os.path.join(folder, fn), MCM["bg"])
            done.add(fn)
        images.append({"filename": fn, "idiom": idiom, "scale": scale, "size": size})
    render(full, os.path.join(folder, f"{name}-1024.png"), 1024)
    flatten(os.path.join(folder, f"{name}-1024.png"), MCM["bg"])
    images.append({"filename": f"{name}-1024.png", "idiom": "ios-marketing", "scale": "1x", "size": "1024x1024"})
    contents(folder, {"images": images})


def imageset(catalog, name, src, width_pt, scales):
    folder = os.path.join(catalog, f"{name}.imageset")
    fresh(folder)
    images = []
    for s in scales:
        fn = f"{name}@{s}x.png" if s > 1 else f"{name}.png"
        width = int(width_pt * s)
        render(src(width) if callable(src) else src, os.path.join(folder, fn), width)
        images.append({"filename": fn, "idiom": "universal", "scale": f"{s}x"})
    contents(folder, {"images": images})


def tv_brand_assets():
    brand = os.path.join(TV, "App Icon & Top Shelf Image.brandassets")
    fresh(brand)
    layers = os.path.join(ROOT, "assets", "tvos", "mid-century")
    for stack, sizes in [("App Icon", [(1, 400, 240), (2, 800, 480)]),
                         ("App Icon - App Store", [(1, 1280, 768)])]:
        sfolder = os.path.join(brand, f"{stack}.imagestack")
        names = ["Front", "Middle", "Back"]
        contents(sfolder, {"layers": [{"filename": f"{n}.imagestacklayer"} for n in names]})
        for n in names:
            lfolder = os.path.join(sfolder, f"{n}.imagestacklayer")
            contents(lfolder, {})
            ifolder = os.path.join(lfolder, "Content.imageset")
            images = []
            for scale, w, h in sizes:
                fn = f"{n}{'@2x' if scale == 2 else ''}.png"
                render(os.path.join(layers, f"{n.lower()}.svg"), os.path.join(ifolder, fn), w, h)
                if n == "Back":
                    flatten(os.path.join(ifolder, fn), MCM["bg"])
                images.append({"filename": fn, "idiom": "tv", "scale": f"{scale}x"})
            contents(ifolder, {"images": images})
    for name, svgname, w in [("Top Shelf Image", "topshelf-standard", 1920), ("Top Shelf Image Wide", "topshelf-wide", 2320)]:
        ifolder = os.path.join(brand, f"{name}.imageset")
        src = os.path.join(ROOT, "assets", "tvos", f"{svgname}.svg")
        images = []
        for scale in (1, 2):
            fn = f"{svgname}{'@2x' if scale == 2 else ''}.png"
            render(src, os.path.join(ifolder, fn), w * scale, 720 * scale)
            flatten(os.path.join(ifolder, fn), MCM["bg"])
            images.append({"filename": fn, "idiom": "tv", "scale": f"{scale}x"})
        contents(ifolder, {"images": images})
    contents(brand, {"assets": [
        {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
        {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
        {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
        {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
    ]})


def launch_layers():
    """The launch animation's logo layers (Branding/LAUNCH.md): each wordmark's script ("eeltinee")
    and swoosh, cut out of the corrected wordmark on its own 754x245 canvas, so they sit exactly where the
    lockup has them. The marquee R is drawn by the app from the generated geometry (marquee.py)."""
    out = {}
    for theme, name in [("mid-century", "wordmark-dark"), ("sunset", "wordmark-sunset")]:
        src = Path(ROOT, logo_path(name, 754)).read_text()
        script = re.search(r'<g fill="[^"]+" transform="translate\(213 179\)[^>]*>.*?</g>', src, re.S).group(0)
        swoosh = re.search(r'<path d="M213 218[^>]*/>', src).group(0)
        for layer, body in [("script", script), ("swoosh", swoosh)]:
            out[(theme, layer)] = write(f"assets/launch/{layer}-{theme}.svg", svg(754, 245, body))
    return out


def launch_colour(catalog):
    """The launch screen: Mid-Century's background (the default theme)."""
    r, g, b = (MCM["bg"][i:i + 2] for i in (1, 3, 5))
    contents(os.path.join(catalog, "LaunchInk.colorset"), {"colors": [{"color": {
        "color-space": "srgb", "components": {"alpha": "1.000", "red": f"0x{r}", "green": f"0x{g}", "blue": f"0x{b}"}},
        "idiom": "universal"}]})


def logo_source(name):
    return lambda width: os.path.join(ROOT, logo_path(name, width))


def write_launch_geometry():
    pen = RecordingPen()
    parse_path(R_PATH, pen)
    commands = []
    for command, points in pen.value:
        args = [f"p({x:g}, {y:g})" for x, y in points]
        if command == "curveTo":
            commands.append(f"path.addCurve(to: {args[2]}, control1: {args[0]}, control2: {args[1]})")
        elif command == "closePath":
            commands.append("path.closeSubpath()")
        else:
            method = {"moveTo": "move", "lineTo": "addLine"}[command]
            commands.append(f"path.{method}(to: {args[0]})")

    lines = [
        "// Generated by Branding/tools/build_app_assets.py from marquee.py.",
        "import SwiftUI",
        "",
        "enum MarqueeGeometry {",
        f"    static let smallMaxPixels: CGFloat = {SMALL_MAX_PX}",
        "",
        "    struct Density {",
        "        let radius: CGFloat",
        "        let rimWidth: CGFloat",
        "        let bulbs: [CGPoint]",
        "    }",
    ]
    for small in (False, True):
        name = "small" if small else "full"
        radius, rim = bulb_style(small)
        lines += ["", f"    static let {name} = Density(radius: {radius:g}, rimWidth: {rim:g}, bulbs: ["]
        lines += [f"        CGPoint(x: {x:g}, y: {y:g})," for x, y in bulb_centres(small)]
        lines.append("    ])")
    lines += [
        "",
        "    static func outline(in rect: CGRect) -> Path {",
        "        let k = min(rect.width, rect.height) / 240",
        "        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {",
        "            CGPoint(x: rect.minX + x * k, y: rect.minY + y * k)",
        "        }",
        "        var path = Path()",
        *(f"        {command}" for command in commands),
        "        return path",
        "    }",
        "}",
    ]
    Path(REPO, "Shared", "MarqueeGeometry.generated.swift").write_text("\n".join(lines) + "\n")


def main():
    write("assets/tvos/topshelf-standard.svg", top_shelf(1920))
    write("assets/tvos/topshelf-wide.svg", top_shelf(2320))
    for f in ("topshelf-standard", "topshelf-wide"):
        render(os.path.join(ROOT, "assets", "tvos", f"{f}.svg"), os.path.join(ROOT, "assets", "tvos", f"{f}.png"),
               1920 if f.endswith("standard") else 2320)

    ios_icon("AppIcon", "mid-century")
    ios_icon("AppIconSunset", "sunset")
    for name, theme in [("IconPreviewMidCentury", "mid-century"), ("IconPreviewSunset", "sunset")]:
        imageset(IOS, name, os.path.join(ROOT, "assets", "icons", f"ios-{theme}.svg"), 64, (2, 3))
    tv_brand_assets()
    layers = launch_layers()
    write_launch_geometry()

    # The wordmark is 754x245; drawn at 28 pt high at least on iPhone, 56 pt on Apple TV.
    for catalog, scales, wm, r in [(IOS, (1, 2, 3), 180, 64), (TV, (1, 2), 360, 128)]:
        for name, source, width in [("Wordmark", "wordmark-dark", wm),
                                    ("WordmarkSunset", "wordmark-sunset", wm),
                                    ("MarqueeR", "marquee-r", r)]:
            imageset(catalog, name, logo_source(source), width, scales)
        for theme, suffix in [("mid-century", ""), ("sunset", "Sunset")]:
            imageset(catalog, f"LaunchScript{suffix}", layers[(theme, "script")], wm * 2, scales)
            imageset(catalog, f"LaunchSwoosh{suffix}", layers[(theme, "swoosh")], wm * 2, scales)
        launch_colour(catalog)
        shutil.rmtree(os.path.join(catalog, "KliegLamp.imageset"), ignore_errors=True)
    print("catalogs written")


if __name__ == "__main__":
    main()
