#!/bin/sh
# Download the open-licence fonts the build uses into $REELTINEE_FONTS (default /var/tmp/brandfonts).
# Fonts are not committed. Licences: Barlow Condensed, DM Sans, Lobster Two are all SIL OFL 1.1.
set -e
D="${REELTINEE_FONTS:-/var/tmp/brandfonts}"; mkdir -p "$D"; cd "$D"
G=https://raw.githubusercontent.com/google/fonts/main/ofl
for p in barlowcondensed/BarlowCondensed-Bold.ttf barlowcondensed/BarlowCondensed-SemiBold.ttf \
         barlowcondensed/BarlowCondensed-Medium.ttf lobstertwo/LobsterTwo-Bold.ttf \
         lobstertwo/LobsterTwo-Regular.ttf 'dmsans/DMSans%5Bopsz,wght%5D.ttf' barlowcondensed/OFL.txt; do
  curl -sfL -o "$(basename "$p" | sed 's/%5B.*%5D//')" "$G/$p"
done
python3 - <<'PY'
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer
for w, n in [(400, "Regular"), (500, "Medium"), (700, "Bold")]:
    instancer.instantiateVariableFont(TTFont("DMSans.ttf"), {"wght": w, "opsz": 14}).save(f"DMSans-{n}.ttf")
PY
echo "fonts in $D"
