"""Build the fonts the apps bundle (Support/Shared/Fonts) from tools/fetch-fonts.sh's downloads.

Barlow Condensed (display) ships as Google's static files. DM Sans (interface) is a variable
font upstream; it is cut into static Regular/Medium/Bold instances at the 14 pt optical size,
each with its own PostScript name and the family "DM Sans", so UIFont(name:) finds every one.
Each family's OFL.txt goes next to its fonts. Run with fontTools:
    tools/fetch-fonts.sh && python3 tools/app_fonts.py
"""
import os, shutil
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.environ.get("REELTINEE_FONTS", "/var/tmp/brandfonts")
OUT = os.path.join(ROOT, "Support", "Shared", "Fonts")


def name_dm_sans(font, style):
    names = font["name"]
    for rec in list(names.names):
        if rec.nameID in (1, 2, 3, 4, 6, 16, 17, 21, 22, 25):
            names.removeNames(nameID=rec.nameID)
    ribbi = style in ("Regular", "Bold")
    family = "DM Sans" if ribbi else f"DM Sans {style}"
    sub = style if ribbi else "Regular"
    for nid, value in [(1, family), (2, sub), (3, f"DMSans-{style};app"), (4, f"DM Sans {style}"),
                       (6, f"DMSans-{style}"), (16, "DM Sans"), (17, style)]:
        names.setName(value, nid, 3, 1, 0x409)
    if "STAT" in font:
        del font["STAT"]


def main():
    os.makedirs(OUT, exist_ok=True)
    for w in ("Medium", "SemiBold", "Bold"):
        shutil.copy(os.path.join(SRC, f"BarlowCondensed-{w}.ttf"), OUT)
    shutil.copy(os.path.join(SRC, "BarlowCondensed-OFL.txt"), os.path.join(OUT, "BarlowCondensed-OFL.txt"))
    for weight, style in [(400, "Regular"), (500, "Medium"), (700, "Bold")]:
        f = instancer.instantiateVariableFont(TTFont(os.path.join(SRC, "DMSans.ttf")), {"wght": weight, "opsz": 14})
        name_dm_sans(f, style)
        f["OS/2"].usWeightClass = weight
        f.save(os.path.join(OUT, f"DMSans-{style}.ttf"))
    shutil.copy(os.path.join(SRC, "DMSans-OFL.txt"), os.path.join(OUT, "DMSans-OFL.txt"))
    print("fonts in", OUT)


if __name__ == "__main__":
    main()
