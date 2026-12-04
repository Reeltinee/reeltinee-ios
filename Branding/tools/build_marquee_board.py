"""Before/after board at actual output sizes, using the pre-polish bulb layouts."""
from pathlib import Path
import re

from brand import ROOT, embed, logo_path, svg, text


def svg_body(path):
    return re.search(r'<svg[^>]*>(.*)</svg>', (Path(ROOT) / path).read_text(), re.S)[1]


def old_icon(path, small):
    # The prior full icons used the kit bulb positions. The small icon's
    # prior positions were only in the corrected icon generator.
    reference = ("tools/reference/marquee-r-small-before.svg" if small
                 else "kit/logos/marquee-r.svg")
    circles = "".join(re.findall(r'<circle [^>]+/>', svg_body(reference)))

    def replace(match):
        rim = re.search(r'stroke="([^"]+)"', match[1])[1]
        return match[1] + circles.replace("#F7E9DB", rim)

    return re.sub(r'(<path d="M52 20 [^>]+/>)(?:<circle [^>]+/>)+',
                  replace, svg_body(path))


def marquee_board():
    width = 2160
    bg = "#102B2D"
    cream = "#F7E9DB"
    body = text("display", "MARQUEE R · BULB SPACING", 36, 60, 44, cream)
    columns = (36, 1100)
    for x, heading in zip(columns, ("BEFORE", "AFTER")):
        body += text("label", heading, x, 112, 28, cream, tracking=2)

    for index, small in enumerate((False, True)):
        y = 155 + index * 350
        name = "marquee-r-small" if small else "marquee-r"
        original = "tools/reference" if small else "kit/logos"
        filename = f"{name}-before.svg" if small else f"{name}.svg"
        body += text("label", "SMALL DENSITY" if small else "FULL DENSITY", 36, y, 26, cream)
        body += embed(f"{original}/{filename}", columns[0], y + 12, w=300)
        body += embed(f"assets/logos/{name}.svg", columns[1], y + 12, w=300)

    defs = ""
    y = 875
    rows = (
        ("MID-CENTURY", "ios-mid-century", False),
        ("SUNSET", "ios-sunset", False),
        ("MID-CENTURY · SMALL VARIANT", "ios-mid-century-small", True),
        ("SUNSET · SMALL VARIANT", "ios-sunset-small", True),
        ("WORDMARK · WIDTH IN PIXELS", None, False),
    )
    for index, (heading, icon, small) in enumerate(rows):
        body += text("display", heading, 36, y, 32, cream)
        viewbox = "0 0 1024 1024" if icon else "0 0 754 245"
        large_height = 1024 if icon else round(1024 * 245 / 754)
        for side, x in enumerate(columns):
            if icon:
                path = f"assets/icons/{icon}.svg"
                artwork = svg_body(path) if side else old_icon(path, small)
                variants = [(artwork, "all")]
            elif side:
                variants = [(svg_body(logo_path("wordmark-dark", px)), key)
                            for px, key in ((1024, "large"), (180, "small"))]
            else:
                variants = [(svg_body("kit/logos/wordmark-dark.svg"), "all")]

            for artwork, key in variants:
                ident = f"art-{index}-{side}-{key}"
                artwork = artwork.replace('id="sky"', f'id="{ident}-sky"')
                artwork = artwork.replace("url(#sky)", f"url(#{ident}-sky)")
                defs += f'<symbol id="{ident}" viewBox="{viewbox}">{artwork}</symbol>'

            preview_x = x
            for px in (1024, 180, 60, 40, 20):
                key = "all" if icon or not side else ("large" if px == 1024 else "small")
                ident = f"art-{index}-{side}-{key}"
                top = y + 45 if px == 1024 else y + 95 + large_height
                height = px if icon else px * 245 / 754
                left = x if px == 1024 else preview_x
                body += text("ui", str(px), left, top - 6, 14, cream)
                body += (f'<use href="#{ident}" xlink:href="#{ident}" x="{left}" y="{top}" '
                         f'width="{px}" height="{height}"/>')
                if px != 1024:
                    preview_x += px + 32
        y += large_height + (320 if icon else 220)
    background = f'<rect width="{width}" height="{y}" fill="{bg}"/>'
    return svg(width, y, background + body, defs).replace(
        "<svg ", '<svg xmlns:xlink="http://www.w3.org/1999/xlink" ', 1)
